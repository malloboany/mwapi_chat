import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'library_page.dart';
import 'localization.dart';
import 'markdown.dart';
import 'scheduled_tasks.dart';
import 'telemetry.dart';
import 'workspace_library.dart';

class ReportService {
  const ReportService(this.client, this.address, this.token);
  final http.Client client;
  final Uri address;
  final String token;
  static const vault = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  static const configKey = 'mwapi.report_worker';

  static Uri? parseAddress(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        value.trim().contains(RegExp(r'[\s\\]'))) {
      return null;
    }
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
  }

  static Future<ReportService?> load(http.Client client) async {
    final stored = await vault.read(key: configKey);
    if (stored == null) return null;
    final data = jsonDecode(stored) as Json;
    final address = parseAddress(data['address'] as String);
    if (address == null) return null;
    return ReportService(client, address, data['token'] as String);
  }

  Future<void> save() => vault.write(
    key: configKey,
    value: jsonEncode({'address': address.toString(), 'token': token}),
  );

  Future<Json> request(String method, String path, [Json? body]) async {
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 20), abort.complete);
    try {
      final request =
          http.AbortableRequest(
              method,
              address.replace(path: '${address.path}$path'),
              abortTrigger: abort.future,
            )
            ..followRedirects = false
            ..headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.bodyBytes = utf8.encode(jsonEncode(body));
      }
      final response = await client.send(request);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        if (response.statusCode == 409) {
          throw const ChatError('تغيّرت المهمة أو بلغ الخادم الحد الأقصى.');
        }
        throw const ChatError(
          'تعذّر الاتصال بخدمة التقارير. تحقّق من الرابط والرمز.',
        );
      }
      var length = 0;
      final data = StringBuffer();
      final stream = response.stream.map((chunk) {
        length += chunk.length;
        if (length > 2 * 1024 * 1024) {
          throw const ChatError('ردّ خدمة التقارير كبير جداً.');
        }
        return chunk;
      });
      await for (final chunk in utf8.decoder.bind(stream)) {
        data.write(chunk);
      }
      return jsonDecode(data.toString()) as Json;
    } finally {
      timer.cancel();
    }
  }
}

class RemoteReportsPage extends StatefulWidget {
  const RemoteReportsPage({
    super.key,
    required this.client,
    required this.library,
  });
  final http.Client client;
  final WorkspaceLibrary library;

  @override
  State<RemoteReportsPage> createState() => _RemoteReportsPageState();
}

class _RemoteReportsPageState extends State<RemoteReportsPage> {
  ReportService? service;
  List<String> models = [];
  List<Json> jobs = [];
  bool busy = true, push = false;
  String? failure;

  @override
  void initState() {
    super.initState();
    initialize();
  }

  Future<void> initialize() async {
    try {
      service = await ReportService.load(widget.client);
    } catch (_) {
      failure = 'تعذّر قراءة اتصال خدمة التقارير.';
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (service != null) await reload();
  }

  Future<void> action(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) {
        setState(
          () => failure = error is ChatError
              ? error.message
              : 'تعذّر تحديث خدمة التقارير.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> fetch(ReportService endpoint, {bool save = false}) async {
    final metadata = await endpoint.request('GET', '/models');
    final records = await endpoint.request('GET', '/jobs');
    if (save) await endpoint.save();
    if (!mounted) return;
    setState(() {
      service = endpoint;
      models = (metadata['models'] as List).cast<String>();
      jobs = (records['jobs'] as List).cast<Json>();
      push = metadata['push'] == true;
    });
  }

  Future<void> reload() => action(() async {
    if (service case final endpoint?) await fetch(endpoint);
  });

  Future<void> connect() async {
    final selected = await showDialog<ReportService>(
      context: context,
      builder: (_) => _ConnectionEditor(widget.client, service),
    );
    if (!mounted || selected == null) return;
    await action(() => fetch(selected, save: true));
  }

  Future<void> edit(Json? task) async {
    final endpoint = service;
    if (endpoint == null || models.isEmpty) return;
    final edited = await showDialog<Json>(
      context: context,
      builder: (_) => _RemoteEditor(task, models, push),
    );
    if (!mounted || edited == null) return;
    await action(() async {
      if (edited.remove('push') == true) {
        final token = await Telemetry.call<String>('token');
        if (token == null ||
            token.isEmpty ||
            await Telemetry.call<bool>('notificationPermission') != true) {
          throw const ChatError('تعذّر تفعيل إشعارات Firebase لهذا الجهاز.');
        }
        edited['push_token'] = token;
      }
      final id = task?['id'] as String? ?? WorkspaceLibrary.newId();
      await endpoint.request('PUT', '/jobs/$id', edited);
      await fetch(endpoint);
    });
  }

  Future<void> remove(Json task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('حذف «${task['title']}»؟')),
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
    if (!mounted || confirmed != true) return;
    await action(() async {
      final endpoint = service!;
      await endpoint.request('DELETE', '/jobs/${task['id']}');
      await fetch(endpoint);
    });
  }

  Future<void> result(Json task) => action(() async {
    final data = await service!.request('GET', '/jobs/${task['id']}');
    final report = data['report'] as String?;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(task['title'] as String),
        scrollable: true,
        content: SizedBox(
          width: 620,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(dialog.tr(statusLabel(task['status']))),
              if (report != null) MarkdownView(report, artifacts: false),
            ],
          ),
        ),
        actions: [
          if (report != null)
            TextButton.icon(
              onPressed: () => saveFavorite(
                dialog,
                widget.library,
                title: task['title'] as String,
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
  });

  String statusLabel(Object? value) => switch (value) {
    'ready' => 'أصبح التقرير المجدول جاهزاً.',
    'running' => 'جارٍ تشغيل المهمة…',
    'failed' => 'تعذّر إعداد التقرير المجدول.',
    'interrupted' => 'لم يكتمل آخر تشغيل للمهمة.',
    _ => 'لم تُشغّل المهمة بعد.',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.tr('تقارير الخادم')),
      actions: [
        IconButton(
          tooltip: context.tr('تحديث'),
          icon: const Icon(Icons.refresh),
          onPressed: busy || service == null ? null : reload,
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                context.tr(
                  'يشغّل خادمك التقارير أثناء إغلاق التطبيق. تُحفظ البرومبتات والنتائج على الخادم.',
                ),
              ),
              if (service case final endpoint?)
                Text(
                  endpoint.address.toString(),
                  textDirection: TextDirection.ltr,
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: busy ? null : connect,
                    child: Text(context.tr('إعداد خدمة التقارير')),
                  ),
                  FilledButton(
                    onPressed: busy || models.isEmpty ? null : () => edit(null),
                    child: Text(context.tr('تقرير مجدول جديد')),
                  ),
                ],
              ),
              if (busy) const LinearProgressIndicator(),
              if (failure case final problem?) Text(context.tr(problem)),
              for (final task in jobs)
                ListTile(
                  leading: const Icon(Icons.summarize_outlined),
                  title: Text(task['title'] as String),
                  subtitle: Text(
                    [
                      task['model'],
                      task['enabled'] == 1
                          ? DateTime.fromMillisecondsSinceEpoch(
                              (task['next'] as int) * 1000,
                            ).toLocal().toString().substring(0, 16)
                          : context.tr('غير مفعّل'),
                      context.tr(statusLabel(task['status'])),
                    ].join(' · '),
                  ),
                  onTap: busy ? null : () => result(task),
                  trailing: PopupMenuButton<String>(
                    enabled: !busy,
                    onSelected: (value) =>
                        value == 'edit' ? edit(task) : remove(task),
                    itemBuilder: (context) => [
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
      ),
    ),
  );
}

class _ConnectionEditor extends StatefulWidget {
  const _ConnectionEditor(this.client, this.initial);
  final http.Client client;
  final ReportService? initial;
  @override
  State<_ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEditorState extends State<_ConnectionEditor> {
  late final address = TextEditingController(
    text: widget.initial?.address.toString(),
  );
  late final token = TextEditingController(text: widget.initial?.token);
  bool invalid = false;

  @override
  void dispose() {
    address.dispose();
    token.dispose();
    super.dispose();
  }

  void save() {
    final uri = ReportService.parseAddress(address.text);
    final secret = token.text.trim();
    if (uri == null || !RegExp(r'^[\x21-\x7e]{32,512}$').hasMatch(secret)) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, ReportService(widget.client, uri, secret));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('إعداد خدمة التقارير')),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: address,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: context.tr('رابط خدمة التقارير عبر HTTPS'),
            ),
          ),
          TextField(
            controller: token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: context.tr('رمز خدمة التقارير'),
            ),
          ),
          if (invalid) Text(context.tr('أدخل رابط HTTPS ورمز اتصال صالحاً.')),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('إلغاء')),
      ),
      FilledButton(onPressed: save, child: Text(context.tr('اتصال'))),
    ],
  );
}

class _RemoteEditor extends StatefulWidget {
  const _RemoteEditor(this.task, this.models, this.pushAllowed);
  final Json? task;
  final List<String> models;
  final bool pushAllowed;
  @override
  State<_RemoteEditor> createState() => _RemoteEditorState();
}

class _RemoteEditorState extends State<_RemoteEditor> {
  late final title = TextEditingController(
    text: widget.task?['title'] as String?,
  );
  late final prompt = TextEditingController(
    text: widget.task?['prompt'] as String?,
  );
  late String model = widget.models.contains(widget.task?['model'])
      ? widget.task!['model'] as String
      : widget.models.first;
  late TaskRepeat repeat = TaskRepeat.values.byName(
    widget.task?['repeat'] as String? ?? 'daily',
  );
  late bool enabled = widget.task == null || widget.task!['enabled'] == 1;
  late bool push = widget.pushAllowed && widget.task?['push'] == 1;
  late DateTime next = widget.task == null
      ? DateTime.now().add(const Duration(hours: 1))
      : DateTime.fromMillisecondsSinceEpoch(
          (widget.task!['next'] as int) * 1000,
        );
  String? error;

  @override
  void dispose() {
    title.dispose();
    prompt.dispose();
    super.dispose();
  }

  Future<void> schedule() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: next.isBefore(now) ? now : next,
      firstDate: DateUtils.dateOnly(now),
      lastDate: now.add(const Duration(days: 1800)),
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
    if (title.text.trim().isEmpty || prompt.text.trim().isEmpty) {
      setState(
        () => error = 'أكمل اسم المهمة والبرومبت والنموذج عند إعداد تقرير.',
      );
      return;
    }
    if (enabled && !next.isAfter(DateTime.now())) {
      setState(() => error = 'اختر موعداً في المستقبل أو أوقف المهمة.');
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'title': title.text.trim(),
      'prompt': prompt.text.trim(),
      'model': model,
      'enabled': enabled,
      'next': next.millisecondsSinceEpoch ~/ 1000,
      'repeat': repeat.name,
      'push': push,
      'revision': widget.task?['revision'] ?? 0,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      context.tr(widget.task == null ? 'تقرير مجدول جديد' : 'تعديل المهمة'),
    ),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: title,
            maxLength: 80,
            decoration: InputDecoration(labelText: context.tr('اسم المهمة')),
          ),
          TextField(
            controller: prompt,
            maxLength: 12000,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: context.tr('برومبت التقرير'),
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: model,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.tr('اختيار النموذج'),
            ),
            items: [
              for (final id in widget.models)
                DropdownMenuItem(
                  value: id,
                  child: Text(id, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => setState(() => model = value!),
          ),
          ListTile(
            leading: const Icon(Icons.event_outlined),
            title: Text(context.tr('الموعد الأول')),
            subtitle: Text(next.toLocal().toString().substring(0, 16)),
            onTap: schedule,
          ),
          DropdownButtonFormField<TaskRepeat>(
            initialValue: repeat,
            decoration: InputDecoration(labelText: context.tr('التكرار')),
            items: [
              for (final interval in TaskRepeat.values)
                DropdownMenuItem(
                  value: interval,
                  child: Text(context.tr(interval.label)),
                ),
            ],
            onChanged: (value) => setState(() => repeat = value!),
          ),
          SwitchListTile(
            value: enabled,
            title: Text(context.tr('مفعّلة')),
            onChanged: (value) => setState(() => enabled = value),
          ),
          if (widget.pushAllowed)
            SwitchListTile(
              value: push,
              title: Text(context.tr('إشعار عند اكتمال التقرير')),
              subtitle: Text(
                context.tr('يُرسل رمز الإشعار إلى خدمة التقارير لهذا الجهاز.'),
              ),
              onChanged: (value) => setState(() => push = value),
            ),
          if (error case final problem?) Text(context.tr(problem)),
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
