import 'package:material_ui/material_ui.dart';

import 'localization.dart';
import 'chat.dart';
import 'files.dart';
import 'history.dart';
import 'workspace.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage(this.store, {super.key});
  final History store;

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  List<MemoryEntry> entries = [];
  bool enabled = true, loading = true, saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    try {
      final memories = await widget.store.memories();
      final active = await widget.store.memoryEnabled();
      if (mounted) {
        setState(() {
          entries = memories;
          enabled = active;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error = appSource.couldNotReadMemory;
          loading = false;
        });
      }
    }
  }

  Future<void> mutate(Future<void> Function() operation) async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await operation();
      await refresh();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : appSource.couldNotUpdateMemory,
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> edit([MemoryEntry? entry]) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _MemoryEditor(entry?.text ?? ''),
    );
    if (text == null || !mounted) return;
    await mutate(() async {
      if (entry == null) {
        await widget.store.remember(text);
      } else {
        await widget.store.editMemory(entry.id, text);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.memory)),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: loading || saving ? null : () => edit(),
      icon: const Icon(Icons.add_rounded),
      label: Text(context.l10n.addMemory),
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              SwitchListTile(
                value: enabled,
                title: Text(context.l10n.useMemory),
                subtitle: Text(
                  context.l10n.theAssistantRemembersSavedPreferencesAndFacts,
                ),
                onChanged: saving
                    ? null
                    : (value) =>
                          mutate(() => widget.store.setMemoryEnabled(value)),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    context.tr(error!),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const Divider(),
              if (entries.isEmpty)
                Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(context.l10n.noSavedMemoriesAskTheAssistantTo),
                ),
              for (final entry in entries)
                Card(
                  child: ListTile(
                    title: Text(entry.text),
                    subtitle: Text(context.l10n.savedMemory),
                    onTap: saving ? null : () => edit(entry),
                    trailing: IconButton(
                      tooltip: context.l10n.forgetMemory,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: saving
                          ? null
                          : () => mutate(() async {
                              await widget.store.forget(entry.id);
                            }),
                    ),
                  ),
                ),
            ],
          ),
  );
}

class _MemoryEditor extends StatefulWidget {
  const _MemoryEditor(this.text);
  final String text;
  @override
  State<_MemoryEditor> createState() => _MemoryEditorState();
}

class _MemoryEditorState extends State<_MemoryEditor> {
  late final input = TextEditingController(text: widget.text);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      context.tr(
        widget.text.isEmpty ? appSource.addMemory : appSource.editMemory,
      ),
    ),
    content: TextField(
      controller: input,
      maxLength: 600,
      minLines: 2,
      maxLines: 5,
      autofocus: true,
      decoration: InputDecoration(
        hintText: context.l10n.forExampleIPreferExamplesInEnglish,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () {
          if (input.text.trim().isNotEmpty) Navigator.pop(context, input.text);
        },
        child: Text(context.l10n.save),
      ),
    ],
  );
}

class ProjectPage extends StatefulWidget {
  const ProjectPage({
    super.key,
    required this.store,
    this.project,
    required this.pickFile,
  });
  final History store;
  final ChatProject? project;
  final Future<Attachment?> Function() pickFile;
  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  late ChatProject? project = widget.project;
  late final title = TextEditingController(text: project?.name ?? '');
  late final instructions = TextEditingController(
    text: project?.instructions ?? '',
  );
  List<ProjectFile> files = [];
  bool working = false;
  String? error;

  @override
  void initState() {
    super.initState();
    refreshFiles();
  }

  @override
  void dispose() {
    title.dispose();
    instructions.dispose();
    super.dispose();
  }

  Future<void> refreshFiles() async {
    if (project == null) return;
    try {
      final result = await widget.store.projectFiles(project!.id);
      if (mounted) setState(() => files = result);
    } catch (_) {
      if (mounted) setState(() => error = appSource.couldNotReadProjectFiles);
    }
  }

  Future<void> act(Future<void> Function() operation) async {
    if (working) return;
    setState(() {
      working = true;
      error = null;
    });
    try {
      await operation();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : appSource.couldNotUpdateTheProject,
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> save() => act(() async {
    final saved = await widget.store.saveProject(
      project?.id,
      title.text,
      instructions.text,
    );
    if (!mounted) return;
    setState(() => project = saved);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.projectSaved)));
  });

  Future<void> addFile() => act(() async {
    final file = await widget.pickFile();
    if (file == null || project == null) return;
    await widget.store.addProjectFile(project!.id, file);
    await refreshFiles();
  });

  Future<void> delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.deleteProject),
        content: Text(context.l10n.projectInstructionsAndSharedFilesWillBe),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || project == null) return;
    await act(() async {
      await widget.store.deleteProject(project!.id);
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !working,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          context.tr(
            project == null ? appSource.newProject : appSource.projectSettings,
          ),
        ),
        actions: [
          if (project != null)
            IconButton(
              tooltip: context.l10n.deleteProject2,
              icon: const Icon(Icons.delete_outline),
              onPressed: working ? null : delete,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: title,
            maxLength: 80,
            decoration: InputDecoration(labelText: context.l10n.projectName),
            enabled: !working,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: instructions,
            maxLength: 6000,
            minLines: 4,
            maxLines: 10,
            decoration: InputDecoration(
              labelText: context.l10n.sharedInstructions,
              hintText: context.l10n.answerStyleProjectBackgroundOrWorkingRules,
            ),
            enabled: !working,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: working ? null : save,
            icon: const Icon(Icons.save_outlined),
            label: Text(context.l10n.saveProject),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                context.tr(error!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (working) const LinearProgressIndicator(),
          if (project != null) ...[
            const SizedBox(height: 24),
            Text(
              context.l10n.sharedFiles,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(context.l10n.theseFilesAreAvailableToProjectChats),
            const SizedBox(height: 8),
            for (final file in files)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(file.attachment.name ?? context.l10n.file),
                subtitle: Text(
                  sizeLabel(
                    file.attachment.bytes.length,
                    strings: context.l10n,
                  ),
                ),
                trailing: IconButton(
                  tooltip: context.l10n.removeFileFromProject,
                  onPressed: working
                      ? null
                      : () => act(() async {
                          await widget.store.removeProjectFile(file.id);
                          await refreshFiles();
                        }),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
              ),
            OutlinedButton.icon(
              onPressed: working ? null : addFile,
              icon: const Icon(Icons.attach_file),
              label: Text(context.l10n.addSharedFile),
            ),
          ],
        ],
      ),
    ),
  );
}
