import 'package:luci_mobile/models/clash_models.dart';
import 'package:luci_mobile/models/service_status.dart';
import 'package:luci_mobile/services/api_service.dart';
import 'package:luci_mobile/services/interfaces/api_service_interface.dart';
import 'package:luci_mobile/state/router_session.dart';
import 'package:luci_mobile/utils/logger.dart';
import 'package:luci_mobile/utils/uci_values.dart';

/// Manages Clashoo's OpenWrt init.d service (`rc`) and UCI `lan_acl` rules.
class ClashUciService {
  const ClashUciService(this._api);

  final IApiService _api;

  /// Queries `rc.list` and returns the status for [serviceName], or null when
  /// the service does not exist or `rc.list` is unavailable.
  Future<ServiceStatus?> fetchServiceStatus(
    RouterSession session,
    String serviceName,
  ) async {
    try {
      final services = await _api.rcList(
        session.ipAddress,
        session.sysauth,
        session.useHttps,
      );
      return services[serviceName];
    } catch (e) {
      Logger.debug('Could not read rc.list for $serviceName: $e');
      return null;
    }
  }

  /// Invokes `rc.init` (`start`, `stop`, `restart`, `reload`) for [serviceName].
  Future<bool> controlService(
    RouterSession session,
    String serviceName,
    String action,
  ) {
    return _api.rcInit(
      session.ipAddress,
      session.sysauth,
      session.useHttps,
      name: serviceName,
      action: action,
    );
  }

  /// Reads all `config lan_acl` sections from `/etc/config/<config>`.
  ///
  /// Gracefully returns an empty list when the router has no `clashoo` UCI
  /// config or lacks read permission.
  Future<List<ClashLanAclRule>> fetchLanAclRules(
    RouterSession session, {
    String config = 'clashoo',
  }) async {
    try {
      final values = await uciConfigValues(_api, session, config);
      return parseLanAclRules(values);
    } on RpcException catch (e) {
      if (!e.isNotFound && !e.isUnavailable && !e.isAccessDenied) {
        Logger.info('Could not read $config lan_acl rules: $e');
      }
      return const [];
    } catch (e) {
      Logger.info('Could not read $config lan_acl rules: $e');
      return const [];
    }
  }

  /// Pure parser for `uci.get <config>` values containing `.type == 'lan_acl'`.
  static List<ClashLanAclRule> parseLanAclRules(Map<String, dynamic> values) {
    final rules = <ClashLanAclRule>[];
    for (final entry in uciSections(values, 'lan_acl')) {
      final data = entry.value;
      final section = entry.key;
      final name = uciText(data['name']) ?? section;
      final enabled = uciBool(data['enabled'], orElse: true);
      final proxy = uciBool(data['proxy']);
      final dns = uciBool(data['dns']);
      final ips = uciList(data['ip']);
      rules.add(
        ClashLanAclRule(
          section: section,
          name: name,
          enabled: enabled,
          proxy: proxy,
          dns: dns,
          ips: ips,
        ),
      );
    }
    return rules;
  }

  /// Updates `proxy` and/or `enabled` on a `lan_acl` section, commits UCI, and
  /// reloads the service.
  ///
  /// Returns `true` if the change was committed and the reload succeeded, or
  /// `false` if the reload returned false or threw after commit.
  Future<bool> updateLanAclRule(
    RouterSession session, {
    required String section,
    String config = 'clashoo',
    bool? proxy,
    bool? enabled,
  }) async {
    final values = <String, Object>{
      if (proxy != null) 'proxy': proxy ? '1' : '0',
      if (enabled != null) 'enabled': enabled ? '1' : '0',
    };
    if (values.isEmpty) return true;

    await _api.uciSet(
      session.ipAddress,
      session.sysauth,
      session.useHttps,
      config: config,
      section: section,
      values: values,
    );
    await _api.uciCommit(
      session.ipAddress,
      session.sysauth,
      session.useHttps,
      config: config,
    );
    try {
      final reloaded = await _api.rcInit(
        session.ipAddress,
        session.sysauth,
        session.useHttps,
        name: config,
        action: 'reload',
      );
      if (!reloaded) {
        Logger.warning(
          'Committed $config.$section but rc.init reload returned false',
        );
      }
      return reloaded;
    } catch (e) {
      Logger.warning('Committed $config.$section but reload failed: $e');
      return false;
    }
  }
}
