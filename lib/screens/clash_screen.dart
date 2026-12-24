import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:luci_mobile/design/luci_design_system.dart';
import 'package:luci_mobile/l10n/failure_text.dart';
import 'package:luci_mobile/l10n/luci_localizations.dart';
import 'package:luci_mobile/models/clash_models.dart';
import 'package:luci_mobile/models/router_capabilities.dart';
import 'package:luci_mobile/screens/clash_settings_sheet.dart';
import 'package:luci_mobile/screens/router_web_screen.dart';
import 'package:luci_mobile/state/clash_notifier.dart';
import 'package:luci_mobile/state/feature_providers.dart';
import 'package:luci_mobile/utils/format_bytes.dart';
import 'package:luci_mobile/widgets/luci_loading_states.dart';
import 'package:luci_mobile/widgets/platform_ui/platform_ui.dart';
import 'package:luci_mobile/widgets/platform_ui/vocabulary.dart';

/// Clashoo / Mihomo control screen: service lifecycle, proxy mode, live
/// traffic, policy group switching, delay testing, and UCI `lan_acl` rules.
class ClashScreen extends ConsumerStatefulWidget {
  const ClashScreen({super.key});

  @override
  ConsumerState<ClashScreen> createState() => _ClashScreenState();
}

class _ClashScreenState extends ConsumerState<ClashScreen> {
  bool _serviceBusy = false;
  bool _modeBusy = false;
  final Set<String> _testingGroups = <String>{};
  final Set<String> _expandedGroups = <String>{};
  final Set<String> _busyAclSections = <String>{};

  Future<void> _controlService(String action) async {
    setState(() => _serviceBusy = true);
    final l10n = context.l10n;
    try {
      final ok = await ref
          .read(clashOverviewProvider.notifier)
          .controlService(action);
      if (!mounted) return;
      final name =
          ref.read(clashOverviewProvider).value?.settings.serviceName ??
          'clashoo';
      AdaptiveSnackBar.show(
        context,
        message: ok ? l10n.serviceActionDone(name) : l10n.clashServiceFailed,
        type: ok ? AdaptiveSnackBarType.success : AdaptiveSnackBarType.error,
      );
    } catch (e) {
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: apiErrorText(context, e),
        type: AdaptiveSnackBarType.error,
      );
    } finally {
      if (mounted) setState(() => _serviceBusy = false);
    }
  }

  Future<void> _setMode(String mode) async {
    setState(() => _modeBusy = true);
    try {
      await ref.read(clashOverviewProvider.notifier).setMode(mode);
    } catch (e) {
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: e.toString(),
        type: AdaptiveSnackBarType.error,
      );
    } finally {
      if (mounted) setState(() => _modeBusy = false);
    }
  }

  Future<void> _selectProxy(String group, String node) async {
    final l10n = context.l10n;
    try {
      await ref.read(clashOverviewProvider.notifier).selectProxy(group, node);
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: l10n.clashSelectedNode(node),
        type: AdaptiveSnackBarType.success,
      );
    } catch (e) {
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: e.toString(),
        type: AdaptiveSnackBarType.error,
      );
    }
  }

  Future<void> _testGroupDelay(String group) async {
    setState(() => _testingGroups.add(group));
    try {
      await ref.read(clashOverviewProvider.notifier).testGroupDelay(group);
    } catch (e) {
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: e.toString(),
        type: AdaptiveSnackBarType.error,
      );
    } finally {
      if (mounted) setState(() => _testingGroups.remove(group));
    }
  }

  Future<void> _updateLanAcl(
    ClashLanAclRule rule, {
    bool? proxy,
    bool? enabled,
  }) async {
    setState(() => _busyAclSections.add(rule.section));
    final l10n = context.l10n;
    try {
      final reloaded = await ref
          .read(clashOverviewProvider.notifier)
          .updateLanAclRule(rule, proxy: proxy, enabled: enabled);
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: reloaded
            ? l10n.clashLanAclUpdated
            : l10n.clashLanAclReloadFailed,
        type: reloaded
            ? AdaptiveSnackBarType.success
            : AdaptiveSnackBarType.warning,
      );
    } catch (e) {
      if (!mounted) return;
      AdaptiveSnackBar.show(
        context,
        message: apiErrorText(context, e),
        type: AdaptiveSnackBarType.error,
      );
    } finally {
      if (mounted) setState(() => _busyAclSections.remove(rule.section));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final overviewAsync = ref.watch(clashOverviewProvider);
    final serviceGate = ref.watch(
      featureProvider(RouterFeature.serviceControl),
    );
    final grouped = PlatformUiCapabilities.isIOS
        ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
        : null;

    return AdaptiveScaffold(
      backgroundColor: grouped,
      appBar: AdaptiveAppBar(
        title: l10n.clashTitle,
        actions: [
          AdaptiveAppBarAction(
            iosSymbol: 'globe',
            icon: Icons.public,
            semanticLabel: l10n.routerWebZashboardTitle,
            onPressed: () => unawaited(
              Navigator.of(context).push(
                PageRouteBuilder<void>(
                  pageBuilder: (_, _, _) => const RouterWebScreen(
                    initialTarget: RouterWebTarget.zashboard,
                  ),
                ),
              ),
            ),
          ),
          AdaptiveAppBarAction(
            iosSymbol: 'gearshape',
            icon: Icons.tune,
            semanticLabel: l10n.clashConfigure,
            onPressed: () => unawaited(showClashSettingsSheet(context)),
          ),
          AdaptiveAppBarAction(
            iosSymbol: 'arrow.clockwise',
            icon: Icons.refresh,
            semanticLabel: l10n.clashRefresh,
            onPressed: () =>
                unawaited(ref.read(clashOverviewProvider.notifier).refresh()),
          ),
        ],
      ),
      body: AdaptiveRefreshIndicator(
        onRefresh: () => ref.read(clashOverviewProvider.notifier).refresh(),
        child: overviewAsync.when(
          loading: () => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(LuciSpacing.md),
            children: const [
              LuciCardSkeleton(contentLines: 3),
              SizedBox(height: LuciSpacing.md),
              LuciCardSkeleton(contentLines: 4),
            ],
          ),
          error: (error, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              const SizedBox(height: LuciSpacing.xxl),
              LuciMessageState(
                message: apiErrorText(context, error),
                action: l10n.retry,
                scrollable: false,
                onAction: () => unawaited(
                  ref.read(clashOverviewProvider.notifier).refresh(),
                ),
              ),
            ],
          ),
          data: (overview) {
            if (overview == null) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  const SizedBox(height: LuciSpacing.xxl),
                  LuciMessageState(
                    message: l10n.clashApiUnreachable,
                    scrollable: false,
                  ),
                ],
              );
            }
            return _buildContent(
              context,
              overview: overview,
              canControlService: serviceGate.available,
            );
          },
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context, {
    required ClashOverview overview,
    required bool canControlService,
  }) {
    final l10n = context.l10n;
    final traffic =
        ref.watch(clashTrafficProvider).value ?? ClashTraffic.zero;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(LuciSpacing.md),
      children: [
        _buildServiceCard(
          context,
          overview: overview,
          canControlService: canControlService,
        ),
        const SizedBox(height: LuciSpacing.md),
        if (!overview.isApiReachable) ...[
          _buildUnreachableCard(context, overview),
        ] else ...[
          _buildModeAndTrafficCard(context, overview, traffic),
          const SizedBox(height: LuciSpacing.md),
          Text(
            l10n.clashProxiesSection,
            style: LuciTextStyles.sectionHeader(context),
          ),
          const SizedBox(height: LuciSpacing.sm),
          if (overview.groups.isEmpty)
            AdaptiveCard(
              padding: const EdgeInsets.all(LuciSpacing.md),
              child: Text(
                l10n.clashNoProxyGroups,
                style: LuciTextStyles.cardSubtitle(context),
              ),
            )
          else
            for (final group in overview.groups) ...[
              _buildProxyGroupCard(context, group),
              const SizedBox(height: LuciSpacing.sm),
            ],
        ],
        if (overview.lanAclRules.isNotEmpty) ...[
          const SizedBox(height: LuciSpacing.md),
          Text(
            l10n.clashLanAclSection,
            style: LuciTextStyles.sectionHeader(context),
          ),
          const SizedBox(height: LuciSpacing.sm),
          _buildLanAclCard(context, overview.lanAclRules),
        ],
        const SizedBox(height: LuciSpacing.lg),
      ],
    );
  }

  Widget _buildServiceCard(
    BuildContext context, {
    required ClashOverview overview,
    required bool canControlService,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final running =
        overview.serviceStatus?.running ?? overview.isApiReachable;
    final subtitleParts = <String>[
      running ? l10n.serviceRunning : l10n.serviceStopped,
      ':${overview.settings.port}',
      if (overview.version != null) overview.version!.version,
    ];

    return AdaptiveCard(
      padding: const EdgeInsets.all(LuciSpacing.md),
      borderRadius: LuciCardStyles.standardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LuciStatusIndicators.statusDot(context, running, size: 12),
              const SizedBox(width: LuciSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      overview.settings.serviceName,
                      style: LuciTextStyles.cardTitle(context),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleParts.join(' · '),
                      style: LuciTextStyles.cardSubtitle(context),
                    ),
                  ],
                ),
              ),
              if (_serviceBusy)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: AdaptiveProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (canControlService) ...[
            const SizedBox(height: LuciSpacing.md),
            Wrap(
              spacing: LuciSpacing.sm,
              runSpacing: LuciSpacing.sm,
              children: [
                if (!running)
                  AdaptiveButton(
                    label: l10n.serviceStart,
                    materialIcon: Icons.play_arrow,
                    sfSymbol: const SFSymbol('play.fill'),
                    size: AdaptiveButtonSize.small,
                    style: AdaptiveButtonStyle.filled,
                    onPressed: _serviceBusy
                        ? null
                        : () => unawaited(_controlService('start')),
                  ),
                AdaptiveButton(
                  label: l10n.serviceRestart,
                  materialIcon: Icons.refresh,
                  sfSymbol: const SFSymbol('arrow.clockwise'),
                  size: AdaptiveButtonSize.small,
                  style: AdaptiveButtonStyle.tinted,
                  onPressed: _serviceBusy
                      ? null
                      : () => unawaited(_controlService('restart')),
                ),
                if (running)
                  AdaptiveButton(
                    label: l10n.serviceStop,
                    materialIcon: Icons.stop,
                    sfSymbol: const SFSymbol('stop.fill'),
                    size: AdaptiveButtonSize.small,
                    style: AdaptiveButtonStyle.bordered,
                    color: scheme.error,
                    onPressed: _serviceBusy
                        ? null
                        : () => unawaited(_controlService('stop')),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUnreachableCard(BuildContext context, ClashOverview overview) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final headline = overview.isUnauthorized
        ? l10n.clashApiUnauthorized
        : l10n.clashApiUnreachable;
    return AdaptiveCard(
      padding: const EdgeInsets.all(LuciSpacing.md),
      borderRadius: LuciCardStyles.standardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_off_outlined, color: scheme.error),
              const SizedBox(width: LuciSpacing.sm),
              Expanded(
                child: Text(headline, style: LuciTextStyles.cardTitle(context)),
              ),
            ],
          ),
          if (overview.apiError != null) ...[
            const SizedBox(height: LuciSpacing.xs),
            Text(
              overview.apiError!,
              style: LuciTextStyles.cardSubtitle(context),
            ),
          ],
          const SizedBox(height: LuciSpacing.md),
          AdaptiveButton(
            label: l10n.clashConfigure,
            materialIcon: Icons.tune,
            sfSymbol: const SFSymbol('gearshape'),
            size: AdaptiveButtonSize.small,
            style: AdaptiveButtonStyle.tinted,
            onPressed: () => unawaited(showClashSettingsSheet(context)),
          ),
        ],
      ),
    );
  }

  Widget _buildModeAndTrafficCard(
    BuildContext context,
    ClashOverview overview,
    ClashTraffic traffic,
  ) {
    final l10n = context.l10n;
    final mode = overview.config?.mode ?? 'rule';
    final conn = overview.connections ?? ClashConnectionSummary.empty;

    return AdaptiveCard(
      padding: const EdgeInsets.all(LuciSpacing.md),
      borderRadius: LuciCardStyles.standardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.clashModeSection,
            style: LuciTextStyles.cardTitle(context),
          ),
          const SizedBox(height: LuciSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: AdaptiveValueSegmentedControl<String>(
              value: mode,
              onChanged: _modeBusy
                  ? null
                  : (next) => unawaited(_setMode(next)),
              segments: [
                AdaptiveSegment(
                  value: 'rule',
                  label: Text(l10n.clashModeRule),
                ),
                AdaptiveSegment(
                  value: 'global',
                  label: Text(l10n.clashModeGlobal),
                ),
                AdaptiveSegment(
                  value: 'direct',
                  label: Text(l10n.clashModeDirect),
                ),
              ],
            ),
          ),
          const SizedBox(height: LuciSpacing.md),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: l10n.clashUpload,
                  value: '${formatBytes(traffic.up)}/s',
                  icon: Icons.arrow_upward_rounded,
                ),
              ),
              Expanded(
                child: _MetricTile(
                  label: l10n.clashDownload,
                  value: '${formatBytes(traffic.down)}/s',
                  icon: Icons.arrow_downward_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: LuciSpacing.sm),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: l10n.clashConnections,
                  value: '${conn.count}',
                  icon: Icons.hub_outlined,
                ),
              ),
              Expanded(
                child: _MetricTile(
                  label: l10n.clashMemory,
                  value: formatBytes(conn.memory),
                  icon: Icons.memory_outlined,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProxyGroupCard(BuildContext context, ClashProxyGroup group) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final expanded = _expandedGroups.contains(group.name);
    final testing = _testingGroups.contains(group.name);
    final nowDelay = group.delayOf(group.now);

    return AdaptiveCard(
      padding: const EdgeInsets.all(LuciSpacing.md),
      borderRadius: LuciCardStyles.standardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedGroups.remove(group.name);
                } else {
                  _expandedGroups.add(group.name);
                }
              });
            },
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.name,
                        style: LuciTextStyles.cardTitle(context),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${group.type} · ${group.now}'
                        '${nowDelay != null ? ' · ${nowDelay}ms' : ''}',
                        style: LuciTextStyles.cardSubtitle(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                AdaptiveButton(
                  label: testing ? l10n.clashTestingDelay : l10n.clashTestDelay,
                  size: AdaptiveButtonSize.small,
                  style: AdaptiveButtonStyle.tinted,
                  onPressed: testing
                      ? null
                      : () => unawaited(_testGroupDelay(group.name)),
                ),
                const SizedBox(width: LuciSpacing.xs),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: LuciSpacing.sm),
            Wrap(
              spacing: LuciSpacing.sm,
              runSpacing: LuciSpacing.xs,
              children: [
                for (final node in group.all)
                  _buildProxyNodeChip(context, group, node),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProxyNodeChip(
    BuildContext context,
    ClashProxyGroup group,
    String node,
  ) {
    final selected = group.now == node;
    final delay = group.delayOf(node);
    final delaySuffix = delay != null ? ' (${delay}ms)' : '';
    final labelText = '$node$delaySuffix';

    return AdaptiveChip.choice(
      label: Text(labelText, overflow: TextOverflow.ellipsis),
      selected: selected,
      enabled: group.isSelectable,
      onSelected: group.isSelectable
          ? (_) => unawaited(_selectProxy(group.name, node))
          : null,
    );
  }

  Widget _buildLanAclCard(BuildContext context, List<ClashLanAclRule> rules) {
    final scheme = Theme.of(context).colorScheme;
    return AdaptiveCard(
      padding: const EdgeInsets.all(LuciSpacing.md),
      borderRadius: LuciCardStyles.standardRadius,
      child: Column(
        children: [
          for (final (index, rule) in rules.indexed) ...[
            if (index > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: LuciSpacing.sm),
                child: Container(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
            _buildLanAclRow(context, rule),
          ],
        ],
      ),
    );
  }

  Widget _buildLanAclRow(BuildContext context, ClashLanAclRule rule) {
    final l10n = context.l10n;
    final busy = _busyAclSections.contains(rule.section);
    final ipSummary = rule.isDefault
        ? l10n.clashLanAclDefaultRule
        : rule.ips.join(', ');

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(rule.name, style: LuciTextStyles.detailValue(context)),
              const SizedBox(height: 2),
              Text(
                ipSummary,
                style: LuciTextStyles.cardSubtitle(context),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: LuciSpacing.sm),
        AdaptiveChip.action(
          label: Text(
            rule.proxy ? l10n.clashLanAclProxy : l10n.clashLanAclDirect,
          ),
          enabled: !busy,
          onPressed: busy
              ? null
              : () => unawaited(_updateLanAcl(rule, proxy: !rule.proxy)),
        ),
        const SizedBox(width: LuciSpacing.xs),
        if (busy)
          const SizedBox(
            width: 20,
            height: 20,
            child: AdaptiveProgressIndicator(strokeWidth: 2),
          )
        else
          AdaptiveSwitch(
            value: rule.enabled,
            semanticLabel: rule.name,
            onChanged: (next) =>
                unawaited(_updateLanAcl(rule, enabled: next)),
          ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: scheme.primary),
        const SizedBox(width: LuciSpacing.xs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: LuciTextStyles.cardSubtitle(context)),
              Text(
                value,
                style: LuciTextStyles.detailValue(context),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
