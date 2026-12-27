import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'localization.dart';
import 'brand.dart';
import 'chat.dart';
import 'gateway.dart';
import 'mwapi.dart';
import 'settings.dart' show AppLanguagePicker;

/// Asks for a key and a name for it. Used on first launch, where the app
/// needs one key to continue, and to add more keys later.
class KeyForm extends StatefulWidget {
  const KeyForm(
    this.save, {
    super.key,
    this.adding = false,
    this.suggestedName,
  });

  /// Saves the name and key. A [ChatError] is shown under the key field.
  final Future<void> Function(String name, String key, Gateway gateway) save;
  final bool adding;
  final String? suggestedName;
  @override
  State<KeyForm> createState() => _KeyFormState();
}

class _KeyFormState extends State<KeyForm> {
  final controller = TextEditingController();
  final address = TextEditingController();
  int providerIndex = 0;
  Gateway? get selected => providerIndex < Gateway.presets.length
      ? Gateway.presets[providerIndex]
      : null;
  GatewayProtocol protocol = GatewayProtocol.sub2api;
  String? addressError;
  final name = TextEditingController();
  String? defaultName;
  bool busy = false;
  String? error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final suggestion = widget.suggestedName;
    final localized = suggestion == null
        ? context.l10n.firstKey
        : context.tr(suggestion);
    if (localized != defaultName &&
        (defaultName == null || name.text == defaultName)) {
      name.text = localized;
    }
    defaultName = localized;
  }

  @override
  void dispose() {
    controller.dispose();
    address.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final chosen = selected ?? Gateway.custom('', address.text, protocol);
    if (chosen == null) {
      setState(() => addressError = appSource.enterAValidHttpsBaseUrlWithout);
      return;
    }
    final value = controller.text.trim();
    if (value.isEmpty || RegExp(r'\s').hasMatch(value)) {
      setState(() => error = appSource.pasteAValidApiKey);
      return;
    }
    // Keys are printable ASCII. A letter typed by mistake, such as an
    // Arabic one from the keyboard, would only fail later.
    if (!isValidKey(value)) {
      setState(() => error = appSource.theKeyContainsInvalidApiKeyCharacters);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(name.text.trim(), value, chosen);
      if (widget.adding && mounted) Navigator.pop(context);
    } on ChatError catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = appSource.couldNotSaveTheKeyInSecure);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.adding ? AppBar() : null,
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const BrandLogo(size: 64),
                const SizedBox(height: 24),
                Text(
                  widget.adding ? context.l10n.addKey : context.l10n.appTitle,
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.chooseTheServiceAndPasteItsKey,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                if (!widget.adding) const AppLanguagePicker(),
                DropdownButtonFormField<int>(
                  initialValue: providerIndex,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.apiGateway,
                  ),
                  items: [
                    for (var index = 0; index < Gateway.presets.length; index++)
                      DropdownMenuItem(
                        value: index,
                        child: Text(
                          context.tr(
                            index == 0
                                ? appSource.mwapiDefault
                                : Gateway.presets[index].name,
                          ),
                        ),
                      ),
                    DropdownMenuItem<int>(
                      value: Gateway.presets.length,
                      child: Text(context.l10n.customGatewaySub2api),
                    ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() {
                          if (value == null) return;
                          if (providerIndex != value) controller.clear();
                          providerIndex = value;
                          addressError = null;
                          error = null;
                        }),
                ),
                const SizedBox(height: 12),
                if (selected == null) ...[
                  TextField(
                    controller: address,
                    enabled: !busy,
                    textDirection: TextDirection.ltr,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: context.l10n.baseUrl,
                      hintText: 'https://gateway.example.com/v1',
                      helperText: context.l10n.enterTheBaseApiUrlFromThe,
                      errorText: addressError == null
                          ? null
                          : context.tr(addressError!),
                    ),
                    onChanged: (_) => setState(() {
                      addressError = null;
                      controller.clear();
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<GatewayProtocol>(
                    initialValue: protocol,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: context.l10n.chatProtocol,
                    ),
                    items: [
                      for (final value in GatewayProtocol.values)
                        DropdownMenuItem(
                          value: value,
                          child: Text(context.tr(value.label)),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => protocol = value);
                            }
                          },
                  ),
                ] else
                  Text(
                    selected!.baseUrl,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (selected == Gateway.mwapi)
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => launchUrl(
                            Uri.parse('https://api.mwapi.dev/home'),
                            mode: LaunchMode.externalApplication,
                          ),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(context.l10n.mwapiGatewayGetAKey),
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: name,
                  enabled: !busy,
                  maxLength: 30,
                  decoration: InputDecoration(labelText: context.l10n.keyName),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: controller,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enabled: !busy,
                  textDirection: TextDirection.ltr,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    labelText: context.l10n.apiKeyLabel,
                    errorText: error == null ? null : context.tr(error!),
                    suffixIcon: IconButton(
                      tooltip: context.l10n.paste,
                      icon: const Icon(Icons.content_paste_outlined),
                      onPressed: busy
                          ? null
                          : () async {
                              final data = await Clipboard.getData(
                                Clipboard.kTextPlain,
                              );
                              if (mounted && data?.text != null) {
                                controller.text = data!.text!.trim();
                              }
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy ? null : submit,
                    child: Text(
                      context.tr(
                        busy ? appSource.saving : appSource.saveAndContinue,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
