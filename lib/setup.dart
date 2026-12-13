import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'chat.dart';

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
  final Future<void> Function(String name, String key) save;
  final bool adding;
  final String suggestedName;
  @override
  State<KeyForm> createState() => _KeyFormState();
}

class _KeyFormState extends State<KeyForm> {
  final controller = TextEditingController();
  late final name = TextEditingController(text: widget.suggestedName);
  bool busy = false;
  String? error;
  @override
  void dispose() {
    controller.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final value = controller.text.trim();
    if (value.isEmpty || RegExp(r'\s').hasMatch(value)) {
      setState(() => error = 'ألصق مفتاح API صالحاً.');
      return;
    }
    // Keys are printable ASCII. A letter typed by mistake, such as an
    // Arabic one from the keyboard, would only fail later.
    if (!RegExp(r'^[\x21-\x7e]+$').hasMatch(value)) {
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
      await widget.save(name.text.trim(), value);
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
                  widget.adding ? 'إضافة مفتاح' : 'محادثات MWAPI',
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  'ألصق مفتاح MWAPI وسمّه باسم تعرفه، مثل «Claude» أو «صور». يُحفظ المفتاح في مخزن الجهاز الآمن.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: name,
                  enabled: !busy,
                  maxLength: 30,
                  decoration: const InputDecoration(labelText: 'اسم المفتاح'),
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
                    errorText: error,
                    suffixIcon: IconButton(
                      tooltip: 'لصق',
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
                    child: Text(busy ? 'جارٍ الحفظ…' : 'حفظ ومتابعة'),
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
