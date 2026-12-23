import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'assistant_models.dart';
import 'localization.dart';
import 'mcp.dart';

class AssistantSettingsPage extends StatefulWidget {
  const AssistantSettingsPage({
    super.key,
    required this.config,
    required this.save,
    required this.client,
    required this.models,
  });
  final AssistantConfig config;
  final Future<void> Function(AssistantConfig) save;
  final http.Client client;
  final List<String> models;
  @override
  State<AssistantSettingsPage> createState() => _AssistantSettingsPageState();
}

class _AssistantSettingsPageState extends State<AssistantSettingsPage> {
  late AssistantConfig config = widget.config;
  bool busy = false;
  void message(String text) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr(text))));
  Future<void> save(AssistantConfig next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.save(next);
      if (mounted) setState(() => config = next);
    } catch (_) {
      if (mounted) message('تعذّر حفظ الإعدادات.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  Future<void> assistant([AssistantProfile? old]) async {
    var name = old?.name ?? '',
        instructions = old?.instructions ?? '',
        model = old?.model ?? '';
    var mcp = old?.mcp ?? true;
    final result = await showDialog<AssistantProfile>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: Text(context.tr(old == null ? 'مساعد جديد' : 'تعديل المساعد')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  maxLength: 100,
                  onChanged: (v) => name = v,
                  decoration: InputDecoration(
                    labelText: context.tr('اسم المساعد'),
                  ),
                ),
                TextFormField(
                  initialValue: instructions,
                  maxLength: 12000,
                  minLines: 4,
                  maxLines: 8,
                  onChanged: (v) => instructions = v,
                  decoration: InputDecoration(
                    labelText: context.tr('تعليمات المساعد'),
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: model,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('النموذج المفضل'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(context.tr('النموذج الحالي')),
                    ),
                    for (final id in {
                      ...widget.models,
                      if (model.isNotEmpty) model,
                    }.where((id) => id.isNotEmpty))
                      DropdownMenuItem(
                        value: id,
                        child: Text(id, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => change(() => model = value ?? ''),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('MCP'),
                  value: mcp,
                  onChanged: (value) => change(() => mcp = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(context.tr('إلغاء')),
            ),
            FilledButton(
              onPressed: () {
                if (name.trim().isNotEmpty) {
                  Navigator.pop(
                    dialog,
                    AssistantProfile(
                      old?.id ?? newId(),
                      name.trim(),
                      instructions.trim(),
                      model,
                      mcp: mcp,
                    ),
                  );
                }
              },
              child: Text(context.tr('حفظ')),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      await save(
        config.copyWith(
          assistants: [
            ...config.assistants.where((item) => item.id != result.id),
            result,
          ],
        ),
      );
    }
  }

  Future<void> server([McpServer? old]) async {
    var name = old?.name ?? '', url = old?.url ?? '', token = old?.bearer ?? '';
    final result = await showDialog<McpServer>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          dialog.tr(old == null ? 'خادم MCP جديد' : 'تعديل خادم MCP'),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                maxLength: 100,
                onChanged: (v) => name = v,
                decoration: InputDecoration(labelText: dialog.tr('اسم الخادم')),
              ),
              TextFormField(
                initialValue: url,
                keyboardType: TextInputType.url,
                onChanged: (v) => url = v,
                decoration: const InputDecoration(labelText: 'HTTPS MCP URL'),
              ),
              TextFormField(
                initialValue: token,
                obscureText: true,
                onChanged: (v) => token = v,
                decoration: InputDecoration(
                  labelText: dialog.tr('Bearer token (اختياري)'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.tr('إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              final item = McpServer(
                old?.id ?? newId(),
                name.trim(),
                url.trim(),
                token.trim(),
                enabled: old?.enabled ?? true,
              );
              if (item.name.isEmpty ||
                  item.endpoint == null ||
                  token.contains(RegExp(r'[\r\n]'))) {
                ScaffoldMessenger.of(dialog).showSnackBar(
                  SnackBar(
                    content: Text(dialog.tr('أدخل اسماً ورابط HTTPS صالحاً.')),
                  ),
                );
                return;
              }
              Navigator.pop(dialog, item);
            },
            child: Text(dialog.tr('حفظ')),
          ),
        ],
      ),
    );
    if (result != null && mounted) {
      await save(
        config.copyWith(
          servers: [
            ...config.servers.where((item) => item.id != result.id),
            result,
          ],
        ),
      );
    }
  }

  Future<void> testServer(McpServer server) async {
    if (busy) return;
    setState(() => busy = true);
    final session = McpSession(widget.client, server);
    try {
      final tools = await session.discover();
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(dialog.tr('أدوات MCP المتاحة')),
            content: SingleChildScrollView(
              child: Text(
                tools.isEmpty
                    ? dialog.tr('لا توجد أدوات.')
                    : tools.map((tool) => tool['name']).join('\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(dialog.tr('إغلاق')),
              ),
            ],
          ),
        );
      }
    } catch (_) {
      if (mounted) message('تعذّر الاتصال بخادم MCP.');
    } finally {
      await session.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> delete(String name, AssistantConfig next) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('حذف')),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.tr('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.tr('حذف')),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await save(next);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('المساعدون والتوجيه وMCP'))),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (busy) const LinearProgressIndicator(),
          SwitchListTile(
            title: Text(context.tr('التوجيه الذكي للنماذج')),
            subtitle: Text(
              context.tr(
                'اختيار نموذج مناسب وإعادة المحاولة عند تعذّر الخدمة ضمن المفتاح الحالي.',
              ),
            ),
            value: config.smartRouting,
            onChanged: busy
                ? null
                : (value) => save(config.copyWith(smartRouting: value)),
          ),
          const Divider(),
          ListTile(
            title: Text(context.tr('المساعدون المخصصون')),
            trailing: IconButton(
              tooltip: context.tr('مساعد جديد'),
              onPressed: busy ? null : () => assistant(),
              icon: const Icon(Icons.add),
            ),
          ),
          for (final item in config.assistants)
            ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text(item.name),
              subtitle: Text(
                item.model.isEmpty ? context.tr('النموذج الحالي') : item.model,
              ),
              onTap: busy ? null : () => assistant(item),
              trailing: IconButton(
                tooltip: context.tr('حذف'),
                onPressed: busy
                    ? null
                    : () => delete(
                        item.name,
                        config.copyWith(
                          assistants: config.assistants
                              .where((a) => a.id != item.id)
                              .toList(),
                        ),
                      ),
                icon: const Icon(Icons.delete_outline),
              ),
            ),
          const Divider(),
          ListTile(
            title: Text(context.tr('خوادم MCP')),
            trailing: IconButton(
              tooltip: context.tr('خادم MCP جديد'),
              onPressed: busy ? null : () => server(),
              icon: const Icon(Icons.add),
            ),
          ),
          Text(
            context.tr(
              'يتم طلب موافقتك قبل إرسال أي استدعاء أداة إلى خادم MCP.',
            ),
          ),
          for (final item in config.servers)
            ListTile(
              leading: Switch(
                value: item.enabled,
                onChanged: busy
                    ? null
                    : (value) => save(
                        config.copyWith(
                          servers: [
                            for (final s in config.servers)
                              s.id == item.id ? s.withEnabled(value) : s,
                          ],
                        ),
                      ),
              ),
              title: Text(item.name),
              subtitle: Text(item.endpoint?.host ?? '', maxLines: 1),
              onTap: busy ? null : () => server(item),
              trailing: PopupMenuButton<String>(
                enabled: !busy,
                onSelected: (action) {
                  if (action == 'test') testServer(item);
                  if (action == 'edit') server(item);
                  if (action == 'delete') {
                    delete(
                      item.name,
                      config.copyWith(
                        servers: config.servers
                            .where((s) => s.id != item.id)
                            .toList(),
                      ),
                    );
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'test',
                    child: Text(context.tr('اختبار الاتصال')),
                  ),
                  PopupMenuItem(
                    value: 'edit',
                    child: Text(context.tr('تعديل')),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(context.tr('حذف')),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
