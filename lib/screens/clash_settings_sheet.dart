import 'package:flutter/widgets.dart' hide Router;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:luci_mobile/design/luci_design_system.dart';
import 'package:luci_mobile/l10n/luci_localizations.dart';
import 'package:luci_mobile/models/router.dart';
import 'package:luci_mobile/state/app_state_provider.dart';
import 'package:luci_mobile/state/clash_notifier.dart';
import 'package:luci_mobile/widgets/platform_ui/platform_ui.dart';
import 'package:luci_mobile/widgets/platform_ui/vocabulary.dart';

/// Opens a sheet/dialog to configure per-router Clashoo & WOL parameters.
Future<void> showClashSettingsSheet(BuildContext context) {
  return showAdaptiveFormSheet<void>(
    context: context,
    material: const AdaptiveFormMaterialPresentation.bottomSheet(),
    builder: (_) => const _ClashSettingsForm(),
  );
}

class _ClashSettingsForm extends ConsumerStatefulWidget {
  const _ClashSettingsForm();

  @override
  ConsumerState<_ClashSettingsForm> createState() => _ClashSettingsFormState();
}

class _ClashSettingsFormState extends ConsumerState<_ClashSettingsForm> {
  late final TextEditingController _portController;
  late final TextEditingController _secretController;
  late final TextEditingController _serviceController;
  late final TextEditingController _wolIfaceController;
  bool _saving = false;
  bool _secretLoaded = false;
  bool _secretEdited = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final router = ref.read(appStateProvider).selectedRouter;
    final settingsAsync = ref.read(clashSettingsProvider);
    final settings = settingsAsync.value;
    _secretLoaded = settingsAsync.hasValue;
    _portController = TextEditingController(
      text: '${settings?.port ?? router?.clashPort ?? Router.defaultClashPort}',
    );
    _secretController = TextEditingController(text: settings?.secret ?? '');
    _serviceController = TextEditingController(
      text:
          settings?.serviceName ??
          router?.clashServiceName ??
          Router.defaultClashServiceName,
    );
    _wolIfaceController = TextEditingController(
      text: router?.wolInterface ?? Router.defaultWolInterface,
    );
  }

  @override
  void dispose() {
    _portController.dispose();
    _secretController.dispose();
    _serviceController.dispose();
    _wolIfaceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final port = int.tryParse(_portController.text.trim());
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = l10n.clashInvalidPort);
      return;
    }
    final serviceName = _serviceController.text.trim().isEmpty
        ? Router.defaultClashServiceName
        : _serviceController.text.trim();
    final wolIface = _wolIfaceController.text.trim().isEmpty
        ? Router.defaultWolInterface
        : _wolIfaceController.text.trim();

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(clashOverviewProvider.notifier)
          .saveSettings(
            port: port,
            secret: _secretEdited ? _secretController.text.trim() : null,
            updateSecret: _secretEdited,
            serviceName: serviceName,
            wolInterface: wolIface,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      AdaptiveSnackBar.show(
        context,
        message: l10n.clashSettingsSaved,
        type: AdaptiveSnackBarType.success,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final settingsAsync = ref.watch(clashSettingsProvider);
    if (!_secretLoaded && settingsAsync.hasValue) {
      _secretLoaded = true;
      if (!_secretEdited) {
        _secretController.text = settingsAsync.value?.secret ?? '';
      }
    }
    final canSave = !_saving && (settingsAsync.hasValue || _secretEdited);
    return AdaptiveFormSheet(
      title: l10n.clashSettingsTitle,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.save,
      onConfirm: canSave ? _save : null,
      busy: _saving,
      child: AdaptiveFormSection(
        error: _error,
        children: [
          AdaptiveTextField(
            controller: _portController,
            keyboardType: TextInputType.number,
            placeholder: '${Router.defaultClashPort}',
            decoration: InputDecoration(
              labelText: l10n.clashPortLabel,
              hintText: '${Router.defaultClashPort}',
            ),
          ),
          AdaptiveTextField(
            controller: _secretController,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => _secretEdited = true,
            placeholder: l10n.clashSecretHint,
            decoration: InputDecoration(
              labelText: l10n.clashSecretLabel,
              hintText: l10n.clashSecretHint,
            ),
          ),
          AdaptiveTextField(
            controller: _serviceController,
            autocorrect: false,
            enableSuggestions: false,
            placeholder: Router.defaultClashServiceName,
            decoration: InputDecoration(
              labelText: l10n.clashServiceNameLabel,
              hintText: Router.defaultClashServiceName,
            ),
          ),
          AdaptiveTextField(
            controller: _wolIfaceController,
            autocorrect: false,
            enableSuggestions: false,
            placeholder: Router.defaultWolInterface,
            decoration: InputDecoration(
              labelText: l10n.wolInterfaceLabel,
              hintText: Router.defaultWolInterface,
            ),
          ),
          if (_error != null && !PlatformUiCapabilities.isIOS)
            Padding(
              padding: const EdgeInsets.only(top: LuciSpacing.xs),
              child: Text(
                _error!,
                style: LuciTextStyles.cardSubtitle(
                  context,
                ).copyWith(color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}
