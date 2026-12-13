import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import 'account.dart';
import 'chat.dart';
import 'history.dart';
import 'markdown.dart';
import 'mwapi.dart';

class Conversation extends StatefulWidget {
  const Conversation({
    super.key,
    required this.api,
    required this.history,
    required this.changeKey,
  });
  final Mwapi api;
  final Future<History> history;
  final VoidCallback changeKey;

  @override
  State<Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<Conversation> {
  final draft = TextEditingController();
  final scroller = ScrollController();
  final picker = ImagePicker();
  List<Thread> threads = [];
  List<Turn> turns = [];
  List<String> models = [];
  Thread? current;
  Attachment? image;
  Turn? unsavedReply;
  String model = '';
  String? error;
  String? modelError;
  bool loading = true, working = false, storageFailed = false;

  bool get locked => working || loading;
  bool get awaitingReply => turns.isNotEmpty && turns.last.role == 'user';

  @override
  void initState() {
    super.initState();
    restore();
    loadModels();
  }

  @override
  void dispose() {
    draft.dispose();
    scroller.dispose();
    super.dispose();
  }

  Future<void> restore() async {
    try {
      final store = await widget.history;
      final items = await store.threads();
      final thread = items.firstOrNull;
      final messages = thread == null ? <Turn>[] : await store.turns(thread.id);
      if (!mounted) return;
      setState(() {
        threads = items;
        current = thread;
        turns = messages;
        if (thread != null) model = thread.model;
        loading = false;
      });
      scrollDown();
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          storageFailed = true;
          error = 'تعذّر فتح سجل المحادثات على الجهاز.';
        });
      }
    }
  }

  Future<List<String>> loadModels() async {
    try {
      final ids = await widget.api.models();
      if (mounted) {
        setState(() {
          models = ids;
          modelError = null;
          if (model.isEmpty) {
            model =
                ids.where((id) => id.contains('sonnet')).firstOrNull ??
                ids.where((id) => id.contains('claude')).firstOrNull ??
                ids.firstOrNull ??
                '';
          }
        });
      }
      return ids;
    } on ChatError catch (e) {
      if (mounted) setState(() => modelError = e.message);
      return [];
    }
  }

  void scrollDown() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && scroller.hasClients) {
      scroller.jumpTo(scroller.position.maxScrollExtent);
    }
  });

  Future<void> selectModel() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (_) =>
          _Models(current: model, models: models, refresh: loadModels),
    );
    if (mounted && selected != null) setState(() => model = selected);
  }

  Future<void> openThread(Thread? thread) async {
    Navigator.pop(context);
    if (locked || unsavedReply != null) return;
    setState(() => loading = true);
    try {
      final items = thread == null
          ? <Turn>[]
          : await (await widget.history).turns(thread.id);
      if (!mounted) return;
      setState(() {
        current = thread;
        turns = items;
        if (thread != null) model = thread.model;
        image = null;
        error = null;
        draft.clear();
      });
      scrollDown();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّرت قراءة المحادثة.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> attach() async {
    setState(() => working = true);
    try {
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
        requestFullMetadata: false,
      );
      if (file == null) return;
      if (await file.length() > 5 * 1024 * 1024) {
        throw const ChatError('اختر صورة حجمها 5 ميغابايت أو أقل.');
      }
      final photo = Attachment.fromBytes(await file.readAsBytes());
      if (mounted) {
        setState(() {
          image = photo;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : 'تعذّر فتح الصورة من الجهاز.',
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> append(Turn turn) async {
    final thread = await (await widget.history).append(current, model, turn);
    if (!mounted) return;
    setState(() {
      turns = [...turns, turn];
      current = thread;
      threads = [thread, ...threads.where((other) => other.id != thread.id)];
    });
    scrollDown();
  }

  Future<void> send() async {
    if (locked || storageFailed) return;
    if (!awaitingReply && draft.text.trim().isEmpty && image == null) return;
    if (model.isEmpty) {
      await selectModel();
      if (!mounted || model.isEmpty) return;
    }
    setState(() {
      working = true;
      error = null;
    });
    try {
      if (!awaitingReply) {
        await append(Turn('user', draft.text.trim(), image: image));
        if (!mounted) return;
        setState(() {
          draft.clear();
          image = null;
        });
      }
      final reply = unsavedReply ?? await widget.api.reply(model, turns);
      if (!mounted) return;
      unsavedReply = reply;
      await append(reply);
      unsavedReply = null;
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : 'تعذّر إكمال العملية. حاول مجدداً.',
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          current?.title ?? 'محادثة جديدة',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'الرصيد والاستخدام',
            icon: const Icon(Icons.account_balance_wallet_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => UsagePage(widget.api)),
            ),
          ),
        ],
      ),
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'المحادثات',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FilledButton.icon(
                  onPressed: locked || unsavedReply != null
                      ? null
                      : () => openThread(null),
                  icon: const Icon(Icons.add),
                  label: const Text('محادثة جديدة'),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  children: [
                    for (final thread in threads)
                      ListTile(
                        selected: current?.id == thread.id,
                        leading: const Icon(
                          Icons.chat_bubble_outline,
                          size: 19,
                        ),
                        title: Text(
                          thread.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: locked || unsavedReply != null
                            ? null
                            : () => openThread(thread),
                      ),
                  ],
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.key),
                title: const Text('تغيير مفتاح API'),
                onTap: locked || unsavedReply != null
                    ? null
                    : () {
                        Navigator.pop(context);
                        widget.changeKey();
                      },
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TextButton.icon(
                      icon: const Icon(Icons.tune, size: 18),
                      label: Text(model.isEmpty ? 'اختيار النموذج' : model),
                      onPressed: locked || unsavedReply != null
                          ? null
                          : selectModel,
                    ),
                  ),
                ),
                if (model.isEmpty && modelError != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Text('تعذّر جلب النماذج. $modelError'),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : turns.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.forum_outlined,
                                size: 44,
                                color: colors.primary,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'شو حابب تسأل؟',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                              ),
                              const SizedBox(height: 6),
                              const Text('اكتب رسالة أو أرفق صورة.'),
                            ],
                          ),
                        )
                      : ListView.builder(
                          controller: scroller,
                          padding: const EdgeInsets.all(16),
                          itemCount: turns.length,
                          itemBuilder: (_, i) => _Bubble(turns[i]),
                        ),
                ),
                if (working) const LinearProgressIndicator(),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(error!, style: TextStyle(color: colors.error)),
                  ),
                if (!storageFailed && awaitingReply)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: FilledButton.tonalIcon(
                      onPressed: locked ? null : send,
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        working
                            ? 'بانتظار الرد…'
                            : unsavedReply != null
                            ? 'إعادة حفظ الرد'
                            : 'إعادة طلب الرد',
                      ),
                    ),
                  ),
                if (image != null)
                  Row(
                    children: [
                      const SizedBox(width: 16),
                      Image.memory(
                        image!.bytes,
                        width: 70,
                        height: 62,
                        fit: BoxFit.cover,
                      ),
                      IconButton(
                        tooltip: 'إزالة الصورة',
                        onPressed: locked
                            ? null
                            : () => setState(() => image = null),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                if (!awaitingReply && !storageFailed)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        IconButton(
                          tooltip: 'إرفاق صورة',
                          onPressed: locked ? null : attach,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                        ),
                        Expanded(
                          child: TextField(
                            controller: draft,
                            enabled: !locked,
                            minLines: 1,
                            maxLines: 5,
                            decoration: const InputDecoration(
                              hintText: 'اكتب رسالتك…',
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton.filled(
                          tooltip: 'إرسال',
                          onPressed: locked ? null : send,
                          icon: const Icon(Icons.arrow_upward),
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
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.turn);
  final Turn turn;
  @override
  Widget build(BuildContext context) {
    final user = turn.role == 'user';
    final theme = Theme.of(context);
    return Align(
      alignment: user
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        constraints: const BoxConstraints(maxWidth: 620),
        decoration: BoxDecoration(
          color: user
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              user ? 'أنت' : 'المساعد',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            if (turn.image case final photo?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Image.memory(
                  photo.bytes,
                  height: 170,
                  cacheWidth: 720,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                ),
              ),
            if (turn.text.isNotEmpty)
              user ? SelectableText(turn.text) : MarkdownView(turn.text),
            if (!user || turn.input != null || turn.output != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: turn.input != null || turn.output != null
                          ? Text(
                              'رموز الإدخال ${turn.input ?? "—"}  ·  الإخراج ${turn.output ?? "—"}',
                              style: theme.textTheme.labelSmall,
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (!user && turn.text.isNotEmpty)
                      CopyButton(turn.text, tooltip: 'نسخ الرد'),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Models extends StatefulWidget {
  const _Models({
    required this.current,
    required this.models,
    required this.refresh,
  });
  final String current;
  final List<String> models;
  final Future<List<String>> Function() refresh;
  @override
  State<_Models> createState() => _ModelsState();
}

class _ModelsState extends State<_Models> {
  late final input = TextEditingController(text: widget.current);
  late List<String> items = widget.models;
  bool busy = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('اختيار النموذج'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: input,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'معرّف النموذج'),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        final ids = await widget.refresh();
                        if (mounted) {
                          setState(() {
                            items = ids;
                            busy = false;
                          });
                        }
                      },
                icon: const Icon(Icons.refresh),
                label: Text(busy ? 'جارٍ التحميل…' : 'تحديث القائمة'),
              ),
            ),
            if (items.isEmpty)
              const Text('يمكنك كتابة معرّف النموذج المتاح لمفتاحك يدوياً.'),
            for (final id in items)
              ListTile(
                title: Text(id),
                onTap: () => Navigator.pop(context, id),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: () {
          if (input.text.trim().isNotEmpty) {
            Navigator.pop(context, input.text.trim());
          }
        },
        child: const Text('اختيار'),
      ),
    ],
  );
}
