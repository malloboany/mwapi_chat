import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'keys.dart';
import 'localization.dart';
import 'mwapi.dart';

typedef ModelTarget = ({String keyId, String model});

Future<ModelTarget?> chooseTextModel(
  BuildContext context,
  Keyring keys,
  http.Client client, {
  ModelTarget? current,
}) => showDialog<ModelTarget>(
  context: context,
  builder: (_) => _ModelTargetDialog(keys, client, current),
);

class _ModelTargetDialog extends StatefulWidget {
  const _ModelTargetDialog(this.keys, this.client, this.current);

  final Keyring keys;
  final http.Client client;
  final ModelTarget? current;

  @override
  State<_ModelTargetDialog> createState() => _ModelTargetDialogState();
}

class _ModelTargetDialogState extends State<_ModelTargetDialog> {
  late ApiKey key =
      widget.keys.byId(widget.current?.keyId) ?? widget.keys.active!;
  late final model = TextEditingController(
    text: widget.current?.model ?? _defaultModel,
  );
  late Future<List<String>> models = _loadModels();

  String get _defaultModel => isImageModel(key.model) ? '' : key.model;

  Future<List<String>> _loadModels() async => (await Mwapi(
    widget.client,
    key.secret,
    gateway: key.gateway,
  ).models()).where((id) => !isImageModel(id)).toList();

  void submit() {
    final value = model.text.trim();
    if (value.isEmpty || isImageModel(value)) return;
    Navigator.pop(context, (keyId: key.id, model: value));
  }

  @override
  void dispose() {
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('اختيار النموذج')),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.keys.keys.length > 1)
            DropdownButtonFormField<String>(
              initialValue: key.id,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('المفتاح والبوابة'),
              ),
              items: [
                for (final option in widget.keys.keys)
                  DropdownMenuItem(
                    value: option.id,
                    child: Text(
                      '${option.name} · ${option.gateway.name}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) {
                final selected = widget.keys.byId(id);
                if (selected == null || selected.id == key.id) return;
                setState(() {
                  key = selected;
                  model.text = _defaultModel;
                  models = _loadModels();
                });
              },
            ),
          FutureBuilder<List<String>>(
            future: models,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final ids = snapshot.data;
              if (ids == null || ids.isEmpty) return const SizedBox.shrink();
              return DropdownButton<String>(
                isExpanded: true,
                hint: Text(context.tr('النماذج المتاحة')),
                items: [
                  for (final id in ids)
                    DropdownMenuItem(
                      value: id,
                      child: Text(id, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (id) {
                  if (id != null) model.text = id;
                },
              );
            },
          ),
          TextField(
            controller: model,
            maxLength: 200,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: context.tr('معرّف النموذج')),
            onSubmitted: (_) => submit(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('إلغاء')),
      ),
      ValueListenableBuilder(
        valueListenable: model,
        builder: (context, value, _) => FilledButton(
          onPressed:
              value.text.trim().isEmpty || isImageModel(value.text.trim())
              ? null
              : submit,
          child: Text(context.tr('اختيار')),
        ),
      ),
    ],
  );
}
