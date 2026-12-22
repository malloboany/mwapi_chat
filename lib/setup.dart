import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'localization.dart';
import 'brand.dart';
import 'chat.dart';
import 'gateway.dart';
import 'mwapi.dart';

/// Asks for a key and a name for it. Used on first launch, where the app
/// needs one key to continue, and to add more keys later.
class KeyForm extends StatefulWidget {
  const KeyForm(
    this.save, {
    super.key,
    this.adding = false,
    this.suggestedName = 'مفتاح 1',
  });

  /// Saves the name and key. A [ChatError] is shown under the key field.
  final Future<void> Function(String name, String key, Gateway gateway) save;
  final bool adding;
  final String suggestedName;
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
  late final name = TextEditingController(
    text: context.tr(widget.suggestedName),
  );
  bool busy = false;
  String? error;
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
      setState(
        () => addressError =
            'أدخل عنوان HTTPS أساسياً صالحاً، دون مسار طلب كامل.',
      );
      return;
    }
    final value = controller.text.trim();
    if (value.isEmpty || RegExp(r'\s').hasMatch(value)) {
      setState(() => error = 'ألصق مفتاح API صالحاً.');
      return;
    }
    // Keys are printable ASCII. A letter typed by mistake, such as an
    // Arabic one from the keyboard, would only fail later.
    if (!isValidKey(value)) {
      setState(
        () => error = 'في المفتاح أحرف لا تكون في مفاتيح API. ألصقه من جديد.',
      );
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
        setState(() => error = 'تعذّر حفظ المفتاح في مخزن الجهاز الآمن.');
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
                  context.tr(widget.adding ? 'إضافة مفتاح' : 'محادثات MWAPI'),
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  context.tr(
                    'اختر الخدمة وألصق مفتاحها. يُحفظ المفتاح في مخزن الجهاز الآمن ويُستخدم فقط مع هذه البوابة.',
                  ),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                DropdownButtonFormField<int>(
                  initialValue: providerIndex,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('بوابة API'),
                  ),
                  items: [
                    for (var index = 0; index < Gateway.presets.length; index++)
                      DropdownMenuItem(
                        value: index,
                        child: Text(
                          context.tr(
                            index == 0
                                ? 'MWAPI (افتراضي)'
                                : Gateway.presets[index].name,
                          ),
                        ),
                      ),
                    DropdownMenuItem<int>(
                      value: Gateway.presets.length,
                      child: Text(context.tr('بوابة مخصصة / Sub2API')),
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
                      labelText: 'Base URL',
                      hintText: 'https://gateway.example.com/v1',
                      helperText: context.tr(
                        'اكتب عنوان API الأساسي بحسب توثيق الخدمة.',
                      ),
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
                      labelText: context.tr('بروتوكول المحادثة'),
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
                    label: Text(context.tr('بوابة MWAPI · الحصول على مفتاح')),
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: name,
                  enabled: !busy,
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: context.tr('اسم المفتاح'),
                  ),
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
                    labelText: 'API Key',
                    errorText: error == null ? null : context.tr(error!),
                    suffixIcon: IconButton(
                      tooltip: context.tr('لصق'),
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
                      context.tr(busy ? 'جارٍ الحفظ…' : 'حفظ ومتابعة'),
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
