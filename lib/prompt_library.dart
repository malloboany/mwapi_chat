import 'package:material_ui/material_ui.dart';

import 'advanced_models.dart';
import 'history.dart';
import 'localization.dart';

class PromptLibraryPage extends StatefulWidget {
  const PromptLibraryPage(this.history, {super.key, this.canInsert = false});
  final History history;
  final bool canInsert;

  @override
  State<PromptLibraryPage> createState() => _PromptLibraryPageState();
}

class _PromptLibraryPageState extends State<PromptLibraryPage> {
  List<PromptTemplate> templates = [];
  String query = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final next = await widget.history.prompts();
      if (mounted) {
        setState(() {
          templates = next;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => loading = false);
        failed();
      }
    }
  }

  void failed() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(context.tr('تعذّر حفظ أو تحميل القوالب.'))),
  );

  Future<void> edit([PromptTemplate? template]) async {
    var title = template?.title ?? '';
    var body = template?.body ?? '';
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr(template == null ? 'قالب جديد' : 'تعديل القالب')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: title,
                onChanged: (value) => title = value,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: dialog.tr('عنوان القالب'),
                ),
              ),
              TextFormField(
                initialValue: body,
                onChanged: (value) => body = value,
                minLines: 4,
                maxLines: 10,
                maxLength: 20000,
                decoration: InputDecoration(labelText: dialog.tr('نص القالب')),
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
              if (title.trim().isNotEmpty && body.trim().isNotEmpty) {
                Navigator.pop(dialog, true);
              }
            },
            child: Text(dialog.tr('حفظ')),
          ),
        ],
      ),
    );
    if (result != true || !mounted) return;
    try {
      await widget.history.savePrompt(template?.id, title, body);
      await reload();
    } catch (_) {
      if (mounted) failed();
    }
  }

  Future<void> remove(PromptTemplate template) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('حذف القالب؟')),
        content: Text(template.title),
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
    if (yes != true || !mounted) return;
    try {
      await widget.history.deletePrompt(template.id);
      await reload();
    } catch (_) {
      if (mounted) failed();
    }
  }

  Future<void> insert(PromptTemplate template) async {
    final pattern = RegExp(r'\{\{([^{}]+)\}\}');
    final names = pattern
        .allMatches(template.body)
        .map((match) => match[1]!.trim())
        .where((name) => name.isNotEmpty)
        .toSet();
    if (names.isEmpty) {
      Navigator.pop(context, template.body);
      return;
    }
    final fields = {for (final name in names) name: ''};
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('تعبئة متغيرات القالب')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final field in fields.entries)
                TextFormField(
                  initialValue: field.value,
                  onChanged: (value) => fields[field.key] = value,
                  decoration: InputDecoration(labelText: field.key),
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
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.tr('إدراج')),
          ),
        ],
      ),
    );
    final body = template.body.replaceAllMapped(
      pattern,
      (match) => fields[match[1]!.trim()] ?? match[0]!,
    );
    if (result == true && mounted) Navigator.pop(context, body);
  }

  @override
  Widget build(BuildContext context) {
    final visible = templates
        .where(
          (item) => '${item.title}\n${item.body}'.toLowerCase().contains(
            query.toLowerCase(),
          ),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('مكتبة البرومبتات')),
        actions: [
          IconButton(
            tooltip: context.tr('قالب جديد'),
            onPressed: () => edit(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: context.tr('بحث في القوالب'),
                ),
              ),
            ),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : visible.isEmpty
                  ? Center(child: Text(context.tr('لا توجد قوالب.')))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final template = visible[index];
                        return ListTile(
                          title: Text(template.title),
                          subtitle: Text(
                            template.body,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: widget.canInsert
                              ? () => insert(template)
                              : () => edit(template),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) {
                              if (action == 'delete') {
                                remove(template);
                              } else if (action == 'insert') {
                                insert(template);
                              } else {
                                edit(template);
                              }
                            },
                            itemBuilder: (_) => [
                              if (widget.canInsert)
                                PopupMenuItem(
                                  value: 'insert',
                                  child: Text(context.tr('إدراج')),
                                ),
                              PopupMenuItem(
                                value: 'edit',
                                child: Text(context.tr('تعديل القالب')),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(context.tr('حذف')),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
