import 'package:material_ui/material_ui.dart';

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
          error = 'تعذّر قراءة الذاكرة.';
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
          () => error = e is ChatError ? e.message : 'تعذّر تحديث الذاكرة.',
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
    appBar: AppBar(title: const Text('الذاكرة')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: loading || saving ? null : () => edit(),
      icon: const Icon(Icons.add_rounded),
      label: const Text('إضافة معلومة'),
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              SwitchListTile(
                value: enabled,
                title: const Text('استخدام الذاكرة'),
                subtitle: const Text(
                  'يتذكر المساعد التفضيلات والمعلومات المحفوظة عبر المحادثات. تُحفظ على الجهاز وتضاف إلى سياق الرد عند التفعيل.',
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
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const Divider(),
              if (entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'لا توجد معلومات محفوظة. قل للمساعد «تذكّر أنني…» أو أضف معلومة هنا.',
                  ),
                ),
              for (final entry in entries)
                Card(
                  child: ListTile(
                    title: Text(entry.text),
                    subtitle: const Text('معلومة محفوظة'),
                    onTap: saving ? null : () => edit(entry),
                    trailing: IconButton(
                      tooltip: 'نسيان المعلومة',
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
    title: Text(widget.text.isEmpty ? 'إضافة معلومة' : 'تعديل المعلومة'),
    content: TextField(
      controller: input,
      maxLength: 600,
      minLines: 2,
      maxLines: 5,
      autofocus: true,
      decoration: const InputDecoration(
        hintText: 'مثلاً: أفضّل الأمثلة باللغة العربية.',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: () {
          if (input.text.trim().isNotEmpty) Navigator.pop(context, input.text);
        },
        child: const Text('حفظ'),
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
      if (mounted) setState(() => error = 'تعذّر قراءة ملفات المشروع.');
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
          () => error = e is ChatError ? e.message : 'تعذّر تحديث المشروع.',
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
        .showSnackBar(const SnackBar(content: Text('تم حفظ المشروع.')));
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
        title: const Text('حذف المشروع؟'),
        content: const Text(
          'سيتم حذف تعليمات المشروع وملفاته المشتركة، وستعود المحادثات إلى القائمة العامة.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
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
        title: Text(project == null ? 'مشروع جديد' : 'إعدادات المشروع'),
        actions: [
          if (project != null)
            IconButton(
              tooltip: 'حذف المشروع',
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
            decoration: const InputDecoration(labelText: 'اسم المشروع'),
            enabled: !working,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: instructions,
            maxLength: 6000,
            minLines: 4,
            maxLines: 10,
            decoration: const InputDecoration(
              labelText: 'تعليمات مشتركة',
              hintText: 'طريقة الإجابة، خلفية المشروع أو قواعد العمل…',
            ),
            enabled: !working,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: working ? null : save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('حفظ المشروع'),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (working) const LinearProgressIndicator(),
          if (project != null) ...[
            const SizedBox(height: 24),
            Text(
              'الملفات المشتركة',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'تتاح هذه الملفات لمحادثات المشروع مع استرجاع المقاطع المناسبة وتحليل الجداول. الحد 8 ملفات / 15 ميغابايت.',
            ),
            const SizedBox(height: 8),
            for (final file in files)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(file.attachment.name ?? 'ملف'),
                subtitle: Text(sizeLabel(file.attachment.bytes.length)),
                trailing: IconButton(
                  tooltip: 'إزالة الملف من المشروع',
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
              label: const Text('إضافة ملف مشترك'),
            ),
          ],
        ],
      ),
    ),
  );
}
