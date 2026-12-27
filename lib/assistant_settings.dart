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
      if (mounted) message(appSource.couldNotSaveSettings);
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
          title: Text(
            context.tr(
              old == null ? appSource.newAssistant : appSource.editAssistant,
            ),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  maxLength: 100,
                  onChanged: (v) => name = v,
                  decoration: InputDecoration(
                    labelText: context.l10n.assistantName,
                  ),
                ),
                TextFormField(
                  initialValue: instructions,
                  maxLength: 12000,
                  minLines: 4,
                  maxLines: 8,
                  onChanged: (v) => instructions = v,
                  decoration: InputDecoration(
                    labelText: context.l10n.assistantInstructions,
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: model,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.preferredModel,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(context.l10n.currentModel),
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
              child: Text(context.l10n.cancel),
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
              child: Text(context.l10n.save),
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
          dialog.tr(
            old == null ? appSource.newMcpServer : appSource.editMcpServer,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                maxLength: 100,
                onChanged: (v) => name = v,
                decoration: InputDecoration(labelText: dialog.l10n.serverName),
              ),
              TextFormField(
                initialValue: url,
                keyboardType: TextInputType.url,
                onChanged: (v) => url = v,
                decoration: InputDecoration(
                  labelText: context.l10n.httpsMcpUrl,
                ),
              ),
              TextFormField(
                initialValue: token,
                obscureText: true,
                onChanged: (v) => token = v,
                decoration: InputDecoration(
                  labelText: dialog.l10n.bearerTokenOptional,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.l10n.cancel),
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
                    content: Text(dialog.l10n.enterAValidNameAndHttpsUrl),
                  ),
                );
                return;
              }
              Navigator.pop(dialog, item);
            },
            child: Text(dialog.l10n.save),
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
            title: Text(dialog.l10n.availableMcpTools),
            content: SingleChildScrollView(
              child: Text(
                tools.isEmpty
                    ? dialog.l10n.noToolsAvailable
                    : tools.map((tool) => tool['name']).join('\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(dialog.l10n.close),
              ),
            ],
          ),
        );
      }
    } catch (_) {
      if (mounted) message(appSource.couldNotConnectToMcpServer);
    } finally {
      await session.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> delete(String name, AssistantConfig next) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.delete),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.delete),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await save(next);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.assistantsRoutingAndMcp)),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (busy) const LinearProgressIndicator(),
          SwitchListTile(
            title: Text(context.l10n.smartModelRouting),
            subtitle: Text(context.l10n.selectASuitableModelAndRetryService),
            value: config.smartRouting,
            onChanged: busy
                ? null
                : (value) => save(config.copyWith(smartRouting: value)),
          ),
          const Divider(),
          ListTile(
            title: Text(context.l10n.customAssistants),
            trailing: IconButton(
              tooltip: context.l10n.newAssistant,
              onPressed: busy ? null : () => assistant(),
              icon: const Icon(Icons.add),
            ),
          ),
          for (final item in config.assistants)
            ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text(item.name),
              subtitle: Text(
                item.model.isEmpty ? context.l10n.currentModel : item.model,
              ),
              onTap: busy ? null : () => assistant(item),
              trailing: IconButton(
                tooltip: context.l10n.delete,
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
            title: Text(context.l10n.mcpServers),
            trailing: IconButton(
              tooltip: context.l10n.newMcpServer,
              onPressed: busy ? null : () => server(),
              icon: const Icon(Icons.add),
            ),
          ),
          Text(context.l10n.youApproveEachToolCallBeforeIt),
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
                    child: Text(context.l10n.testConnection),
                  ),
                  PopupMenuItem(value: 'edit', child: Text(context.l10n.edit)),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(context.l10n.delete),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
