import 'dart:async';

import 'package:flutter/widgets.dart' hide Router;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:luci_mobile/design/luci_design_system.dart';
import 'package:luci_mobile/l10n/luci_localizations.dart';
import 'package:luci_mobile/models/router.dart';
import 'package:luci_mobile/state/app_state_provider.dart';
import 'package:luci_mobile/state/router_session.dart';
import 'package:luci_mobile/utils/router_web_helper.dart';
import 'package:luci_mobile/widgets/luci_loading_states.dart';
import 'package:luci_mobile/widgets/platform_ui/platform_ui.dart';
import 'package:luci_mobile/widgets/platform_ui/vocabulary.dart';

/// Supported embedded web destinations for the active router.
enum RouterWebTarget { luci, zashboard }

/// Embedded WebView for the full OpenWrt LuCI admin UI (with automatic
/// `sysauth` cookie injection) and Mihomo Zashboard quick switching.
class RouterWebScreen extends ConsumerStatefulWidget {
  const RouterWebScreen({super.key, this.initialTarget = RouterWebTarget.luci});

  final RouterWebTarget initialTarget;

  @override
  ConsumerState<RouterWebScreen> createState() => _RouterWebScreenState();
}

class _RouterWebScreenState extends ConsumerState<RouterWebScreen> {
  late RouterWebTarget _target;
  WebViewController? _controller;
  int? _initializedSessionToken;
  double _progress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  String? _currentUrl;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _target = widget.initialTarget;
  }

  Uri _uriForTarget(
    RouterSession session,
    int clashPort,
    RouterWebTarget target,
  ) {
    return switch (target) {
      RouterWebTarget.luci => RouterWebHelper.buildLuciAdminUri(
        session.ipAddress,
        useHttps: session.useHttps,
      ),
      RouterWebTarget.zashboard => RouterWebHelper.buildZashboardUri(
        session.ipAddress,
        clashPort: clashPort,
      ),
    };
  }

  Future<void> _initOrReloadSession(
    RouterSession session,
    int clashPort,
  ) async {
    var controller = _controller;
    if (controller == null) {
      controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _progress = progress / 100.0);
          },
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() {
              _currentUrl = url;
              _progress = 0.1;
              _loadError = null;
            });
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() {
              _currentUrl = url;
              _progress = 1.0;
            });
            unawaited(_refreshNavigationState());
          },
          onWebResourceError: (error) {
            if (!mounted) return;
            if (error.isForMainFrame == false) return;
            setState(() {
              _progress = 1.0;
              _loadError = error.description;
            });
          },
        ),
      );
      if (!mounted) return;
      setState(() => _controller = controller);
    }
    await _loadTarget(
      controller: controller,
      session: session,
      clashPort: clashPort,
      target: _target,
    );
  }

  Future<void> _loadTarget({
    required WebViewController controller,
    required RouterSession session,
    required int clashPort,
    required RouterWebTarget target,
  }) async {
    if (mounted) {
      setState(() {
        _loadError = null;
        _progress = 0.05;
      });
    }
    if (target == RouterWebTarget.luci) {
      final cookies = RouterWebHelper.buildLuciAuthCookies(
        session.ipAddress,
        session.sysauth,
        useHttps: session.useHttps,
      );
      final cookieManager = WebViewCookieManager();
      for (final cookie in cookies) {
        await cookieManager.setCookie(cookie);
      }
    }
    final uri = _uriForTarget(session, clashPort, target);
    if (!mounted) return;
    setState(() => _currentUrl = uri.toString());
    await controller.loadRequest(uri);
    await _refreshNavigationState();
  }

  Future<void> _refreshNavigationState() async {
    final controller = _controller;
    if (controller == null) return;
    final results = await Future.wait<bool>([
      controller.canGoBack(),
      controller.canGoForward(),
    ]);
    if (!mounted) return;
    setState(() {
      _canGoBack = results[0];
      _canGoForward = results[1];
    });
  }

  Future<void> _switchTarget(
    RouterWebTarget next,
    RouterSession session,
    int clashPort,
  ) async {
    if (next == _target) return;
    setState(() => _target = next);
    final controller = _controller;
    if (controller == null) {
      await _initOrReloadSession(session, clashPort);
      return;
    }
    await _loadTarget(
      controller: controller,
      session: session,
      clashPort: clashPort,
      target: next,
    );
  }

  Future<void> _goBack() async {
    final controller = _controller;
    if (controller == null) return;
    if (await controller.canGoBack()) {
      await controller.goBack();
      await _refreshNavigationState();
    }
  }

  Future<void> _goForward() async {
    final controller = _controller;
    if (controller == null) return;
    if (await controller.canGoForward()) {
      await controller.goForward();
      await _refreshNavigationState();
    }
  }

  Future<void> _reload(RouterSession session, int clashPort) async {
    final controller = _controller;
    if (controller == null) {
      await _initOrReloadSession(session, clashPort);
      return;
    }
    if (_loadError != null) {
      await _loadTarget(
        controller: controller,
        session: session,
        clashPort: clashPort,
        target: _target,
      );
      return;
    }
    await controller.reload();
  }

  Future<void> _handleSystemBack() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      await _refreshNavigationState();
      return;
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openExternal(RouterSession session, int clashPort) async {
    final l10n = context.l10n;
    final raw =
        _currentUrl ?? _uriForTarget(session, clashPort, _target).toString();
    final uri = Uri.tryParse(raw);
    final launched =
        uri != null &&
        await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      AdaptiveSnackBar.show(
        context,
        message: l10n.routerWebOpenExternalFailed,
        type: AdaptiveSnackBarType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final session = ref.watch(sessionProvider);
    final clashPort = ref.watch(
      appStateProvider.select(
        (state) => state.selectedRouter?.clashPort ?? Router.defaultClashPort,
      ),
    );

    if (session != null && _initializedSessionToken != session.token) {
      _initializedSessionToken = session.token;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_initOrReloadSession(session, clashPort));
      });
    }

    final scheme = Theme.of(context).colorScheme;
    final title = _target == RouterWebTarget.luci
        ? l10n.routerWebLuciTitle
        : l10n.routerWebZashboardTitle;

    return PopScope<void>(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleSystemBack());
      },
      child: AdaptiveScaffold(
        appBar: AdaptiveAppBar(
          title: title,
          actions: [
            AdaptiveAppBarAction(
              iosSymbol: 'arrow.clockwise',
              icon: Icons.refresh,
              semanticLabel: l10n.routerWebReload,
              onPressed: session == null
                  ? null
                  : () => unawaited(_reload(session, clashPort)),
            ),
            AdaptiveAppBarAction(
              iosSymbol: 'arrow.up.right.square',
              icon: Icons.open_in_new,
              semanticLabel: l10n.routerWebOpenExternal,
              onPressed: session == null
                  ? null
                  : () => unawaited(_openExternal(session, clashPort)),
            ),
          ],
        ),
        body: session == null
            ? LuciMessageState(
                icon: Icons.wifi_off_outlined,
                message: l10n.routerWebNoSession,
                scrollable: false,
              )
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: LuciSpacing.md,
                      vertical: LuciSpacing.xs,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: AdaptiveValueSegmentedControl<RouterWebTarget>(
                        value: _target,
                        segments: [
                          AdaptiveSegment<RouterWebTarget>(
                            value: RouterWebTarget.luci,
                            label: Text(l10n.routerWebTargetLuci),
                          ),
                          AdaptiveSegment<RouterWebTarget>(
                            value: RouterWebTarget.zashboard,
                            label: Text(l10n.routerWebTargetZashboard),
                          ),
                        ],
                        onChanged: (next) => unawaited(
                          _switchTarget(next, session, clashPort),
                        ),
                      ),
                    ),
                  ),
                  if (_progress < 1.0)
                    AdaptiveProgressIndicator.linear(
                      value: _progress > 0 ? _progress : null,
                      minHeight: 2,
                    ),
                  Expanded(
                    child: _loadError != null
                        ? LuciMessageState(
                            icon: Icons.error_outline,
                            title: l10n.routerWebLoadErrorTitle,
                            message: _loadError!,
                            action: l10n.retry,
                            scrollable: false,
                            onAction: () =>
                                unawaited(_reload(session, clashPort)),
                          )
                        : _controller == null
                        ? const Center(child: AdaptiveProgressIndicator())
                        : WebViewWidget(controller: _controller!),
                  ),
                  SafeArea(
                    top: false,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        border: Border(
                          top: BorderSide(color: scheme.outlineVariant),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: LuciSpacing.md,
                          vertical: LuciSpacing.xs,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            AdaptiveButton.sfSymbol(
                              onPressed: _canGoBack
                                  ? () => unawaited(_goBack())
                                  : null,
                              sfSymbol: const SFSymbol('chevron.left'),
                              materialIcon: Icons.arrow_back,
                              style: AdaptiveButtonStyle.plain,
                              size: AdaptiveButtonSize.small,
                              semanticLabel: l10n.routerWebBack,
                            ),
                            AdaptiveButton.sfSymbol(
                              onPressed: _canGoForward
                                  ? () => unawaited(_goForward())
                                  : null,
                              sfSymbol: const SFSymbol('chevron.right'),
                              materialIcon: Icons.arrow_forward,
                              style: AdaptiveButtonStyle.plain,
                              size: AdaptiveButtonSize.small,
                              semanticLabel: l10n.routerWebForward,
                            ),
                            AdaptiveButton.sfSymbol(
                              onPressed: () =>
                                  unawaited(_reload(session, clashPort)),
                              sfSymbol: const SFSymbol('arrow.clockwise'),
                              materialIcon: Icons.refresh,
                              style: AdaptiveButtonStyle.plain,
                              size: AdaptiveButtonSize.small,
                              semanticLabel: l10n.routerWebReload,
                            ),
                            AdaptiveButton.sfSymbol(
                              onPressed: () =>
                                  unawaited(_openExternal(session, clashPort)),
                              sfSymbol: const SFSymbol('arrow.up.right.square'),
                              materialIcon: Icons.open_in_new,
                              style: AdaptiveButtonStyle.plain,
                              size: AdaptiveButtonSize.small,
                              semanticLabel: l10n.routerWebOpenExternal,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
