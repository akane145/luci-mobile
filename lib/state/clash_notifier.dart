import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:luci_mobile/models/clash_models.dart';
import 'package:luci_mobile/models/router.dart';
import 'package:luci_mobile/models/service_status.dart';
import 'package:luci_mobile/services/clash_api_service.dart';
import 'package:luci_mobile/services/clash_uci_service.dart';
import 'package:luci_mobile/services/secure_storage_service.dart';
import 'package:luci_mobile/state/app_state_provider.dart';
import 'package:luci_mobile/state/router_session.dart';
import 'package:luci_mobile/utils/logger.dart';

final _clashStorageProvider = Provider<SecureStorageService>(
  (ref) => SecureStorageService(),
);

/// Connection settings for the currently selected router's Clashoo / Mihomo.
final clashSettingsProvider = FutureProvider<ClashConnectionSettings?>((
  ref,
) async {
  final session = ref.watch(sessionProvider);
  if (session == null) return null;
  final router = ref.watch(
    appStateProvider.select((state) => state.selectedRouter),
  );
  final storage = ref.watch(_clashStorageProvider);
  final secret = await storage.getClashSecret(session.routerId);
  return ClashConnectionSettings(
    routerId: session.routerId,
    host: session.ipAddress,
    port: router?.clashPort ?? Router.defaultClashPort,
    secret: secret,
    serviceName: router?.clashServiceName ?? Router.defaultClashServiceName,
  );
}, retry: (_, _) => null);

/// Mihomo REST API client bound to the active router's Clash settings.
final clashApiServiceProvider = Provider<ClashApiService?>((ref) {
  final settings = ref.watch(clashSettingsProvider).value;
  if (settings == null) return null;
  final service = ClashApiService(
    hostWithPort: settings.host,
    port: settings.port,
    secret: settings.secret,
  );
  ref.onDispose(service.close);
  return service;
});

/// OpenWrt ubus (`rc` + `uci`) helper for Clashoo.
final clashUciServiceProvider = Provider<ClashUciService?>((ref) {
  final api = ref.watch(apiServiceProvider);
  if (api == null) return null;
  return ClashUciService(api);
});

/// Combined Clashoo service status, Mihomo state, policy groups, and `lan_acl`.
final clashOverviewProvider =
    AsyncNotifierProvider<ClashOverviewNotifier, ClashOverview?>(
      ClashOverviewNotifier.new,
      retry: (_, _) => null,
    );

class ClashOverviewNotifier extends AsyncNotifier<ClashOverview?> {
  @override
  Future<ClashOverview?> build() async {
    final session = ref.watch(sessionProvider);
    final settings = await ref.watch(clashSettingsProvider.future);
    final uci = ref.watch(clashUciServiceProvider);
    if (session == null || settings == null || uci == null) return null;

    final api = ClashApiService(
      hostWithPort: settings.host,
      port: settings.port,
      secret: settings.secret,
    );
    ref.onDispose(api.close);

    return _load(session: session, settings: settings, uci: uci, api: api);
  }

  Future<ClashOverview> _load({
    required RouterSession session,
    required ClashConnectionSettings settings,
    required ClashUciService uci,
    required ClashApiService api,
  }) async {
    final ubusResults = await Future.wait([
      uci.fetchServiceStatus(session, settings.serviceName),
      uci.fetchLanAclRules(session, config: settings.serviceName),
    ]);
    final serviceStatus = ubusResults[0] as ServiceStatus?;
    final lanAclRules = ubusResults[1] as List<ClashLanAclRule>;

    try {
      final apiResults = await Future.wait([
        api.fetchVersion(),
        api.fetchConfig(),
        api.fetchProxies(),
        api.fetchConnections(),
      ]);
      return ClashOverview(
        settings: settings,
        serviceStatus: serviceStatus,
        version: apiResults[0] as ClashVersion,
        config: apiResults[1] as ClashConfig,
        groups: apiResults[2] as List<ClashProxyGroup>,
        connections: apiResults[3] as ClashConnectionSummary,
        lanAclRules: lanAclRules,
      );
    } on ClashApiException catch (e) {
      return ClashOverview(
        settings: settings,
        serviceStatus: serviceStatus,
        lanAclRules: lanAclRules,
        apiError: e.message,
        isUnauthorized: e.isUnauthorized,
      );
    } catch (e) {
      return ClashOverview(
        settings: settings,
        serviceStatus: serviceStatus,
        lanAclRules: lanAclRules,
        apiError: e.toString(),
      );
    }
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  Future<void> setMode(String mode) async {
    final api = ref.read(clashApiServiceProvider);
    if (api == null || state.value == null) return;
    await api.setMode(mode);
    final latest = state.value;
    if (latest?.config != null) {
      state = AsyncData(
        latest!.copyWith(config: latest.config!.copyWith(mode: mode)),
      );
    }
  }

  Future<void> selectProxy(String group, String proxy) async {
    final api = ref.read(clashApiServiceProvider);
    if (api == null || state.value == null) return;
    await api.selectProxy(group, proxy);
    final latest = state.value;
    if (latest == null) return;
    final updatedGroups = [
      for (final g in latest.groups)
        if (g.name == group) g.copyWith(now: proxy) else g,
    ];
    state = AsyncData(latest.copyWith(groups: updatedGroups));
  }

  Future<void> testGroupDelay(String group) async {
    final api = ref.read(clashApiServiceProvider);
    if (api == null || state.value == null) return;
    final tested = await api.testGroupDelay(group);
    final latest = state.value;
    if (latest == null) return;
    final updatedGroups = [
      for (final g in latest.groups)
        if (g.name == group)
          g.copyWith(
            delays: {
              for (final member in g.all) member: tested[member],
            },
          )
        else
          g,
    ];
    state = AsyncData(latest.copyWith(groups: updatedGroups));
  }

  /// Returns `true` if `rc.init` succeeded.
  Future<bool> controlService(String action) async {
    final session = ref.read(sessionProvider);
    final uci = ref.read(clashUciServiceProvider);
    final serviceName = state.value?.settings.serviceName;
    if (session == null || uci == null || serviceName == null) return false;
    final ok = await uci.controlService(session, serviceName, action);
    if (!ok) return false;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await refresh();
    return true;
  }

  /// Returns `true` if UCI commit and `clashoo` reload both succeeded.
  Future<bool> updateLanAclRule(
    ClashLanAclRule rule, {
    bool? proxy,
    bool? enabled,
  }) async {
    final session = ref.read(sessionProvider);
    final uci = ref.read(clashUciServiceProvider);
    final serviceName = state.value?.settings.serviceName;
    if (session == null || uci == null || serviceName == null) return false;
    final reloaded = await uci.updateLanAclRule(
      session,
      config: serviceName,
      section: rule.section,
      proxy: proxy,
      enabled: enabled,
    );
    final latest = state.value;
    if (latest != null) {
      final updated = [
        for (final r in latest.lanAclRules)
          if (r.section == rule.section)
            r.copyWith(proxy: proxy, enabled: enabled)
          else
            r,
      ];
      state = AsyncData(latest.copyWith(lanAclRules: updated));
    }
    return reloaded;
  }

  Future<void> saveSettings({
    required int port,
    required String? secret,
    required bool updateSecret,
    required String serviceName,
    required String wolInterface,
  }) async {
    final appState = ref.read(appStateProvider);
    final router = appState.selectedRouter;
    final session = ref.read(sessionProvider);
    if (session == null) return;
    if (updateSecret) {
      final storage = ref.read(_clashStorageProvider);
      await storage.saveClashSecret(session.routerId, secret);
    }
    if (router != null) {
      await appState.updateRouter(
        router.copyWith(
          clashPort: port,
          clashServiceName: serviceName,
          wolInterface: wolInterface,
        ),
      );
    }
    ref.invalidate(clashSettingsProvider);
    ref.invalidateSelf();
  }
}

/// Live upload/download rate stream from Mihomo `/traffic`.
///
/// Reconnects with bounded exponential backoff on transient disconnects and
/// cancels the underlying HTTP stream as soon as [ClashScreen] is disposed.
final clashTrafficProvider = StreamProvider.autoDispose<ClashTraffic>((ref) {
  final api = ref.watch(clashApiServiceProvider);
  final overview = ref.watch(clashOverviewProvider).value;
  if (api == null || overview == null || !overview.isApiReachable) {
    return Stream.value(ClashTraffic.zero);
  }
  var disposed = false;
  CancelToken? activeToken;
  ref.onDispose(() {
    disposed = true;
    if (activeToken != null && !activeToken!.isCancelled) {
      activeToken!.cancel('screen disposed');
    }
  });

  Stream<ClashTraffic> connectWithBackoff() async* {
    var backoffSeconds = 1;
    while (!disposed) {
      final token = CancelToken();
      activeToken = token;
      try {
        await for (final sample in api.trafficStream(cancelToken: token)) {
          if (disposed) return;
          backoffSeconds = 1;
          yield sample;
        }
      } catch (e) {
        if (disposed || token.isCancelled) return;
        Logger.debug('Clash /traffic stream disconnected: $e');
      }
      if (disposed) return;
      await Future<void>.delayed(Duration(seconds: backoffSeconds));
      backoffSeconds = (backoffSeconds * 2).clamp(1, 10);
    }
  }

  return connectWithBackoff();
});
