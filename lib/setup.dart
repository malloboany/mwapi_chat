import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

class KeyForm extends StatefulWidget {
  const KeyForm(this.save, {super.key, this.changing = false});
  final Future<void> Function(String) save;
  final bool changing;
  @override
  State<KeyForm> createState() => _KeyFormState();
}

class _KeyFormState extends State<KeyForm> {
  final controller = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final value = controller.text.trim();
    if (value.isEmpty || RegExp(r'\s').hasMatch(value)) {
      setState(() => error = 'ألصق مفتاح API صالحاً.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(value);
      if (widget.changing && mounted) Navigator.pop(context);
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
    appBar: widget.changing ? AppBar() : null,
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CircleAvatar(
                  radius: 28,
                  child: Icon(Icons.forum_outlined),
                ),
                const SizedBox(height: 24),
                Text(
                  widget.changing ? 'تغيير مفتاح API' : 'محادثات MWAPI',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'ألصق مفتاح MWAPI. يُحفظ المفتاح في مخزن الجهاز الآمن للمرة القادمة.',
                ),
                const SizedBox(height: 24),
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
