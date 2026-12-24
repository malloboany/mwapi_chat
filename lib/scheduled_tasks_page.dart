import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'keys.dart';
import 'localization.dart';
import 'markdown.dart';
import 'model_target.dart';
import 'scheduled_tasks.dart';
import 'remote_reports.dart';
import 'library_page.dart';
import 'workspace_library.dart';

class ScheduledTasksPage extends StatefulWidget {
  const ScheduledTasksPage({
    super.key,
    required this.store,
    required this.runner,
    required this.keys,
    required this.client,
  });

  final ScheduledTaskStore store;
  final ScheduledRunner runner;
  final Keyring keys;
  final http.Client client;

  @override
  State<ScheduledTasksPage> createState() => _ScheduledTasksPageState();
}

class _ScheduledTasksPageState extends State<ScheduledTasksPage> {
  late Future<List<ScheduledTask>> tasks = widget.store.list();
  bool busy = false;

  @override
  void initState() {
    super.initState();
    widget.runner.addListener(refresh);
  }

  @override
  void dispose() {
    widget.runner.removeListener(refresh);
    super.dispose();
  }

  void refresh() {
    if (mounted) setState(() => tasks = widget.store.list());
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr(text))));
    }
  }

  Future<void> change(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (error) {
      message(
        error is ChatError ? error.message : 'تعذّر تحديث المهام المجدولة.',
      );
    } finally {
      if (mounted) {
        setState(() => busy = false);
        refresh();
      }
    }
  }

  Future<void> edit(ScheduledTask? task) async {
    final edited = await showDialog<ScheduledTask>(
      context: context,
      builder: (_) => _TaskEditor(task, widget.keys, widget.client),
    );
    if (edited == null || !mounted) return;
    await change(() async {
      final id = await widget.store.save(edited);
      final saved = (await widget.store.list()).firstWhere(
        (item) => item.id == id,
      );
      await scheduleNotifications(saved);
    });
  }

  Future<void> scheduleNotifications(ScheduledTask task) async {
    if (!mounted) return;
    final body = context.tr('حان موعد مهمة مجدولة. افتح التطبيق لمتابعتها.');
    try {
      await TaskNotifications.schedule(task, 'MWAPI Chat', body);
    } catch (_) {
      message('تعذّر ضبط تذكير النظام للمهمة.');
    }
  }

  Future<void> enableNotifications() => change(() async {
    if (!await TaskNotifications.request()) {
      message('اسمح بالإشعارات من إعدادات النظام.');
      return;
    }
    for (final task in await widget.store.list()) {
      await scheduleNotifications(task);
    }
  });

  Future<void> remove(ScheduledTask task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('حذف «${task.title}»؟')),
        content: Text(dialog.tr('سيُحذف التقرير المحفوظ لهذه المهمة.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.tr('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.tr('حذف')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await change(() async {
      await widget.store.remove(task.id!);
      await TaskNotifications.cancel(task.id!);
    });
  }

  Future<void> showResult(ScheduledTask task) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(task.title),
      scrollable: true,
      content: SizedBox(
        width: 620,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            if (task.lastRun case final run?) Text(formatTime(dialog, run)),
            if (task.error case final error?) Text(dialog.tr(error)),
            if (task.report case final report?)
              MarkdownView(report, artifacts: false),
          ],
        ),
      ),
      actions: [
        if (task.report case final report?)
          TextButton.icon(
            onPressed: () => saveFavorite(
              dialog,
              WorkspaceLibrary(widget.store.db),
              title: task.title,
              body: report,
            ),
            icon: const Icon(Icons.bookmark_add_outlined),
            label: Text(dialog.tr('حفظ في المفضلة')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(dialog.tr('إغلاق')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final locked = busy || widget.runner.running != null;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المهام المجدولة'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  context.tr(
                    'يشغّل التطبيق التقارير عند فتحه أو بقائه نشطاً. يعرض النظام التذكيرات عند السماح بالإشعارات.',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.cloud_outlined),
                      label: Text(context.tr('تقارير الخادم')),
                      onPressed: locked
                          ? null
                          : () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => RemoteReportsPage(
                                  client: widget.client,
                                  library: WorkspaceLibrary(widget.store.db),
                                ),
                              ),
                            ),
                    ),
                    FilledButton.icon(
                      onPressed: locked ? null : () => edit(null),
                      icon: const Icon(Icons.add),
                      label: Text(context.tr('مهمة جديدة')),
                    ),
                    OutlinedButton.icon(
                      onPressed: locked ? null : enableNotifications,
                      icon: const Icon(Icons.notifications_outlined),
                      label: Text(context.tr('تفعيل تذكيرات النظام')),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FutureBuilder(
                  future: tasks,
                  builder: (context, snapshot) {
                    final list = snapshot.data;
                    if (snapshot.hasError) {
                      return Text(context.tr('تعذّر تحميل المهام المجدولة.'));
                    }
                    if (list == null) return const LinearProgressIndicator();
                    if (list.isEmpty) {
                      return Text(context.tr('لا توجد مهام مجدولة.'));
                    }
                    return Column(
                      children: [
                        for (final task in list)
                          ListTile(
                            leading: Icon(
                              task.target == null
                                  ? Icons.alarm
                                  : Icons.summarize_outlined,
                            ),
                            title: Text(task.title),
                            subtitle: Text(
                              [
                                context.tr(task.repeat.label),
                                task.enabled
                                    ? formatTime(context, task.next)
                                    : context.tr('غير مفعّل'),
                                if (widget.runner.running == task.id)
                                  context.tr('جارٍ تشغيل المهمة…'),
                              ].join(' · '),
                            ),
                            onTap: task.lastRun != null
                                ? () => showResult(task)
                                : null,
                            trailing: PopupMenuButton<String>(
                              enabled: !locked,
                              onSelected: (action) {
                                switch (action) {
                                  case 'run':
                                    change(
                                      () =>
                                          widget.runner.check(runNow: task.id),
                                    );
                                  case 'edit':
                                    edit(task);
                                  case 'delete':
                                    remove(task);
                                }
                              },
                              itemBuilder: (context) => [
                                if (task.target != null)
                                  PopupMenuItem(
                                    value: 'run',
                                    child: Text(context.tr('تشغيل الآن')),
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
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String formatTime(BuildContext context, DateTime value) {
  final locale = MaterialLocalizations.of(context);
  return '${locale.formatShortDate(value)} · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(value))}';
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor(this.original, this.keys, this.client);
  final ScheduledTask? original;
  final Keyring keys;
  final http.Client client;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  late final title = TextEditingController(text: widget.original?.title);
  late final prompt = TextEditingController(text: widget.original?.prompt);
  late ModelTarget? target = widget.original?.target;
  late TaskRepeat repeat = widget.original?.repeat ?? TaskRepeat.daily;
  late bool enabled = widget.original?.enabled ?? true;
  late DateTime next =
      widget.original?.next ?? DateTime.now().add(const Duration(hours: 1));
  late bool report = widget.original?.target != null;
  String? error;

  @override
  void dispose() {
    title.dispose();
    prompt.dispose();
    super.dispose();
  }

  Future<void> pickTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: next.isBefore(now) ? now : next,
      firstDate: DateUtils.dateOnly(now),
      lastDate: DateTime(now.year + 5, 12, 31),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(next),
    );
    if (time == null || !mounted) return;
    setState(
      () => next = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  void save() {
    if (title.text.trim().isEmpty ||
        (report && (prompt.text.trim().isEmpty || target == null))) {
      setState(
        () => error = 'أكمل اسم المهمة والبرومبت والنموذج عند إعداد تقرير.',
      );
      return;
    }
    if (enabled && !next.isAfter(DateTime.now())) {
      setState(() => error = 'اختر موعداً في المستقبل أو أوقف المهمة.');
      return;
    }
    Navigator.pop(
      context,
      ScheduledTask(
        id: widget.original?.id,
        revision: widget.original?.revision ?? 0,
        title: title.text.trim(),
        prompt: report ? prompt.text.trim() : '',
        target: report ? target : null,
        next: next,
        repeat: repeat,
        enabled: enabled,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      context.tr(widget.original == null ? 'مهمة جديدة' : 'تعديل المهمة'),
    ),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          TextField(
            controller: title,
            maxLength: 80,
            decoration: InputDecoration(labelText: context.tr('اسم المهمة')),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('توليد تقرير بنموذج')),
            value: report,
            onChanged: (value) => setState(() => report = value),
          ),
          if (report) ...[
            TextField(
              controller: prompt,
              minLines: 2,
              maxLines: 5,
              maxLength: 12000,
              decoration: InputDecoration(
                labelText: context.tr('برومبت التقرير'),
              ),
            ),
            OutlinedButton(
              onPressed: () async {
                final selected = await chooseTextModel(
                  context,
                  widget.keys,
                  widget.client,
                  current: target,
                );
                if (mounted && selected != null) {
                  setState(() => target = selected);
                }
              },
              child: Text(target?.model ?? context.tr('اختيار النموذج')),
            ),
            Text(
              context.tr('يُرسل البرومبت إلى البوابة المختارة في كل تشغيل.'),
            ),
          ],
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_outlined),
            title: Text(context.tr('الموعد الأول')),
            subtitle: Text(formatTime(context, next)),
            onTap: pickTime,
          ),
          DropdownButtonFormField<TaskRepeat>(
            initialValue: repeat,
            decoration: InputDecoration(labelText: context.tr('التكرار')),
            items: [
              for (final value in TaskRepeat.values)
                DropdownMenuItem(
                  value: value,
                  child: Text(context.tr(value.label)),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => repeat = value);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('مفعّلة')),
            value: enabled,
            onChanged: (value) => setState(() {
              enabled = value;
              if (enabled && next.isBefore(DateTime.now())) {
                next = DateTime.now().add(const Duration(hours: 1));
              }
            }),
          ),
          if (error case final text?)
            Text(
              context.tr(text),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('إلغاء')),
      ),
      FilledButton(onPressed: save, child: Text(context.tr('حفظ'))),
    ],
  );
}
