import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'account.dart';
import 'brand.dart';
import 'chat.dart';
import 'drawing.dart';
import 'files.dart';
import 'history.dart';
import 'keys.dart';
import 'markdown.dart';
import 'mwapi.dart';
import 'setup.dart';

class Conversation extends StatefulWidget {
  const Conversation({
    super.key,
    required this.keys,
    required this.saveKeys,
    required this.client,
    required this.history,
    this.pickFile = pickAttachment,
  });

  /// The saved keys. The chat uses the active one.
  final Keyring keys;

  /// Saves a changed keyring. The app then rebuilds this screen with it.
  final Future<void> Function(Keyring) saveKeys;
  final http.Client client;
  final Future<History> history;

  /// Opens the system file picker. Tests replace it.
  final Future<Attachment?> Function() pickFile;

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
  Attachment? attachment;
  Turn? unsavedReply;
  late Mwapi api = Mwapi(widget.client, key.secret);
  late String model = key.model;
  String? error;
  String? modelError;
  bool loading = true, working = false, storageFailed = false;

  bool get locked => working || loading;
  bool get awaitingReply => turns.isNotEmpty && turns.last.role == 'user';
  bool get imaging => isImageModel(model);
  Keyring get ring => widget.keys;
  ApiKey get key => ring.active!;

  @override
  void initState() {
    super.initState();
    restore();
    loadModels();
  }

  @override
  void didUpdateWidget(Conversation old) {
    super.didUpdateWidget(old);
    final before = old.keys.active;
    if (before?.id == key.id && before?.secret == key.secret) return;
    api = Mwapi(widget.client, key.secret);
    models = [];
    modelError = null;
    model = key.model;
    loadModels();
  }

  /// Saves a keyring change that the user does not wait for.
  void quietly(Keyring next) =>
      unawaited(widget.saveKeys(next).catchError((Object _) {}));

  /// Uses the key and model a saved chat used last. Chats from before
  /// named keys were made with the key that became the first one.
  Future<void> follow(Thread thread) async {
    final id = ring.byId(thread.keyId)?.id ?? ring.keys.first.id;
    final next = ring.select(id).setModel(id, thread.model);
    if (id == key.id) return quietly(next);
    try {
      await widget.saveKeys(next);
    } catch (_) {
      // The chat stays on the current key.
    }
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
      if (thread != null) await follow(thread);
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
    final source = api;
    try {
      final ids = await source.models();
      // The user may have switched keys while the list was loading.
      if (mounted && api == source) {
        final chosen = model.isEmpty;
        setState(() {
          models = ids;
          modelError = null;
          if (chosen) {
            model =
                ids.where((id) => id.contains('sonnet')).firstOrNull ??
                ids.where((id) => id.contains('claude')).firstOrNull ??
                ids.where((id) => !isImageModel(id)).firstOrNull ??
                ids.firstOrNull ??
                '';
          }
        });
        if (chosen && model.isNotEmpty) quietly(ring.setModel(key.id, model));
      }
      return ids;
    } on ChatError catch (e) {
      if (mounted && api == source) setState(() => modelError = e.message);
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
    if (mounted && selected != null) {
      setState(() => model = selected);
      quietly(ring.setModel(key.id, selected));
    }
  }

  Future<void> openKeys() async {
    if (locked || unsavedReply != null) return;
    final add = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _Keys(ring: ring, save: widget.saveKeys),
    );
    if (add == true && mounted) await addKey();
  }

  Future<void> addKey() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => KeyForm(
        (name, secret) async {
          // Read the keyring now: it may have changed since the form opened.
          if (ring.bySecret(secret) case final same?) {
            throw ChatError('هذا المفتاح مضاف باسم «${same.name}».');
          }
          await widget.saveKeys(ring.add(name, secret));
        },
        adding: true,
        suggestedName: ring.nextName,
      ),
    ),
  );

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
        attachment = null;
        error = null;
        draft.clear();
      });
      if (thread != null) await follow(thread);
      scrollDown();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّرت قراءة المحادثة.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Asks whether to attach a picture from the gallery or any file.
  Future<void> attach() async {
    final file = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('صورة من المعرض'),
                onTap: () => Navigator.pop(context, false),
              ),
              ListTile(
                leading: const Icon(Icons.attach_file_rounded),
                title: const Text('ملف'),
                subtitle: const Text('PDF أو Word أو ملف نصي أو صورة'),
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (file == null || !mounted) return;
    setState(() => working = true);
    try {
      final picked = file ? await widget.pickFile() : await pickPhoto();
      if (picked != null && mounted) {
        setState(() {
          attachment = picked;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : file
              ? 'تعذّر فتح الملف من الجهاز.'
              : 'تعذّر فتح الصورة من الجهاز.',
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<Attachment?> pickPhoto() async {
    final file = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 88,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    if (await file.length() > maxImageBytes) {
      throw const ChatError('اختر صورة حجمها 5 ميغابايت أو أقل.');
    }
    return Attachment.fromBytes(await file.readAsBytes());
  }

  Future<void> append(Turn turn) async {
    final thread = await (await widget.history).append(
      current,
      model,
      key.id,
      turn,
    );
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
    if (!awaitingReply && draft.text.trim().isEmpty && attachment == null) {
      return;
    }
    if (model.isEmpty) {
      await selectModel();
      if (!mounted || model.isEmpty) return;
    }
    if (imaging && !awaitingReply && attachment != null) {
      setState(() => error = 'نماذج الصور تأخذ وصفاً نصياً فقط. أزل المرفق.');
      return;
    }
    setState(() {
      working = true;
      error = null;
    });
    try {
      if (!awaitingReply) {
        await append(Turn('user', draft.text.trim(), attachment: attachment));
        if (!mounted) return;
        setState(() {
          draft.clear();
          attachment = null;
        });
      }
      final reply =
          unsavedReply ??
          (imaging
              ? await api.image(model, turns.last.text)
              : await api.reply(model, turns));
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = locked || unsavedReply != null;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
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
              MaterialPageRoute(builder: (_) => UsagePage(api, name: key.name)),
            ),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(50),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                spacing: 8,
                children: [
                  _Pill(
                    icon: Icons.key_rounded,
                    label: key.name,
                    accent: true,
                    onPressed: busy ? null : openKeys,
                  ),
                  _Pill(
                    icon: imaging
                        ? Icons.image_outlined
                        : Icons.auto_awesome_outlined,
                    label: model.isEmpty ? 'اختيار النموذج' : model,
                    onPressed: busy ? null : selectModel,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      drawer: Drawer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: const BoxDecoration(gradient: Brand.night),
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.paddingOf(context).top + 22,
                20,
                22,
              ),
              child: Row(
                spacing: 14,
                children: [
                  const BrandLogo(size: 46),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MWAPI',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'المحادثات',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: busy ? null : () => openThread(null),
                icon: const Icon(Icons.add_rounded),
                label: const Text('محادثة جديدة'),
              ),
            ),
            Expanded(
              child: threads.isEmpty
                  ? Center(
                      child: Text(
                        'لا توجد محادثات محفوظة بعد.',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      children: [
                        for (final thread in threads)
                          ListTile(
                            dense: true,
                            selected: current?.id == thread.id,
                            leading: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 19,
                            ),
                            title: Text(
                              thread.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: busy ? null : () => openThread(thread),
                          ),
                      ],
                    ),
            ),
            const Divider(height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.key_rounded),
                      title: const Text('المفاتيح'),
                      subtitle: Text(key.name),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: busy
                          ? null
                          : () {
                              Navigator.pop(context);
                              openKeys();
                            },
                    ),
                    const Center(child: Credit()),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              children: [
                if (model.isEmpty && modelError != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Text(
                      'تعذّر جلب النماذج. $modelError',
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                Expanded(
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : turns.isEmpty
                      ? _Welcome(imaging: imaging)
                      : ListView.builder(
                          controller: scroller,
                          padding: const EdgeInsets.fromLTRB(14, 16, 14, 8),
                          itemCount: turns.length,
                          itemBuilder: (_, i) => _Bubble(turns[i]),
                        ),
                ),
                if (working)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: const LinearProgressIndicator(minHeight: 3),
                    ),
                  ),
                if (error != null)
                  Container(
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.errorContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      spacing: 10,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: colors.onErrorContainer,
                        ),
                        Expanded(
                          child: Text(
                            error!,
                            style: TextStyle(color: colors.onErrorContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (!storageFailed && awaitingReply)
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: FilledButton.tonalIcon(
                      onPressed: locked ? null : send,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(
                        working
                            ? (imaging ? 'جارٍ توليد الصورة…' : 'بانتظار الرد…')
                            : unsavedReply != null
                            ? 'إعادة حفظ الرد'
                            : 'إعادة طلب الرد',
                      ),
                    ),
                  ),
                if (!awaitingReply && !storageFailed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: colors.outlineVariant),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .06),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (attachment case final file?)
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: Stack(
                                children: [
                                  if (file.isImage)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(14),
                                      child: Image.memory(
                                        file.bytes,
                                        width: 76,
                                        height: 68,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  else
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        end: 34,
                                      ),
                                      child: FileChip(file),
                                    ),
                                  PositionedDirectional(
                                    top: file.isImage ? 2 : 4,
                                    end: file.isImage ? 2 : 0,
                                    child: IconButton.filledTonal(
                                      tooltip: 'إزالة المرفق',
                                      visualDensity: VisualDensity.compact,
                                      iconSize: 16,
                                      onPressed: locked
                                          ? null
                                          : () => setState(
                                              () => attachment = null,
                                            ),
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              IconButton(
                                tooltip: 'إرفاق',
                                onPressed: locked || imaging ? null : attach,
                                icon: const Icon(Icons.attach_file_rounded),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: draft,
                                  enabled: !locked,
                                  minLines: 1,
                                  maxLines: 5,
                                  decoration: InputDecoration(
                                    hintText: imaging
                                        ? 'صف الصورة…'
                                        : 'اكتب رسالتك…',
                                    filled: false,
                                    isDense: true,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    disabledBorder: InputBorder.none,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 12,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              _Send(onPressed: locked ? null : send),
                            ],
                          ),
                        ],
                      ),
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

/// A rounded button above the chat for the key or the model.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.accent = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: accent
            ? colors.primary.withValues(alpha: .12)
            : colors.surfaceContainerHigh,
        foregroundColor: accent ? colors.primary : colors.onSurface,
        shape: const StadiumBorder(),
        minimumSize: const Size(0, 36),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 8, 0),
        textStyle: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icon(icon, size: 17),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 190),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.expand_more_rounded, size: 18),
        ],
      ),
    );
  }
}

/// The send button, in the logo's gradient.
class _Send extends StatelessWidget {
  const _Send({required this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: onPressed == null ? .45 : 1,
    duration: const Duration(milliseconds: 150),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: Brand.gradient,
        shape: BoxShape.circle,
      ),
      child: IconButton(
        tooltip: 'إرسال',
        onPressed: onPressed,
        color: Brand.navy,
        disabledColor: Brand.navy,
        icon: const Icon(Icons.arrow_upward_rounded),
      ),
    ),
  );
}

/// What a new chat shows before the first message.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.imaging});
  final bool imaging;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandLogo(size: 76),
            const SizedBox(height: 22),
            Text(
              imaging ? 'شو الصورة اللي بدك ياها؟' : 'شو حابب تسأل؟',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              imaging
                  ? 'اكتب وصف الصورة، وبيرجعلك النموذج صورة.'
                  : 'اكتب رسالة أو أرفق صورة.',
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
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
    final colors = theme.colorScheme;
    const round = Radius.circular(20), tail = Radius.circular(6);
    final muted = user ? Colors.white70 : colors.onSurfaceVariant;
    return Align(
      alignment: user
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        constraints: BoxConstraints(maxWidth: user ? 560 : 680),
        decoration: BoxDecoration(
          gradient: user ? Brand.message : null,
          color: user ? null : colors.surfaceContainerLowest,
          border: user ? null : Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadiusDirectional.only(
            topStart: round,
            topEnd: round,
            bottomStart: user ? tail : round,
            bottomEnd: user ? round : tail,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!user)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    const BrandLogo(size: 20),
                    Text(
                      'المساعد',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            if (turn.attachment case final file? when user && !file.isImage)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FileChip(file, onColor: true),
              ),
            if (turn.attachment case final photo? when user && photo.isImage)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    photo.bytes,
                    height: 170,
                    cacheWidth: 720,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            // A generated image: large, with save and share.
            if (turn.attachment case final photo? when !user) ...[
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      photo.bytes,
                      cacheWidth: 1280,
                      fit: BoxFit.contain,
                      semanticLabel: 'صورة مولّدة',
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
              ),
              ImageActions(() async => photo.bytes),
            ],
            if (turn.text.isNotEmpty)
              user
                  ? SelectableText(
                      turn.text,
                      style: const TextStyle(color: Colors.white, height: 1.45),
                    )
                  : MarkdownView(turn.text),
            if (!user || turn.input != null || turn.output != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: turn.input != null || turn.output != null
                          ? Text(
                              'رموز الإدخال ${turn.input ?? "—"}  ·  الإخراج ${turn.output ?? "—"}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: muted,
                              ),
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
                leading: isImageModel(id)
                    ? const Icon(Icons.image_outlined)
                    : null,
                title: Text(id),
                subtitle: isImageModel(id) ? const Text('توليد صور') : null,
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

/// Lists the saved keys: choose one, rename it, remove it, or add a key.
/// Pops true when the user wants to add a key.
class _Keys extends StatefulWidget {
  const _Keys({required this.ring, required this.save});
  final Keyring ring;
  final Future<void> Function(Keyring) save;
  @override
  State<_Keys> createState() => _KeysState();
}

class _KeysState extends State<_Keys> {
  late Keyring ring = widget.ring;
  bool busy = false;

  Future<void> change(Keyring next, {bool close = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.save(next);
      if (!mounted) return;
      if (close) {
        Navigator.pop(context);
      } else {
        setState(() => ring = next);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('تعذّر حفظ المفاتيح على الجهاز.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> rename(ApiKey key) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _Rename(key.name),
    );
    if (name != null && name.trim().isNotEmpty) {
      await change(ring.rename(key.id, name));
    }
  }

  Future<void> remove(ApiKey key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('حذف «${key.name}»؟'),
        content: const Text(
          'يُحذف المفتاح من هذا الجهاز فقط، ويبقى صالحاً في حسابك على MWAPI.',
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
    if (confirmed == true) await change(ring.remove(key.id));
  }

  @override
  Widget build(BuildContext context) {
    final last = ring.keys.length == 1;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'المفاتيح',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final key in ring.keys)
                    ListTile(
                      selected: key.id == ring.active?.id,
                      leading: Icon(
                        key.id == ring.active?.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(key.name),
                      subtitle: isValidKey(key.secret)
                          ? Text(
                              [
                                key.hint,
                                if (key.model.isNotEmpty) key.model,
                              ].join('  ·  '),
                              textDirection: TextDirection.ltr,
                              textAlign: TextAlign.end,
                            )
                          : Text(
                              'في المفتاح أحرف غير صالحة. احذفه وأضفه من جديد.',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                      onTap: busy
                          ? null
                          : () => change(ring.select(key.id), close: true),
                      trailing: PopupMenuButton<String>(
                        tooltip: 'خيارات المفتاح',
                        enabled: !busy,
                        onSelected: (action) =>
                            action == 'rename' ? rename(key) : remove(key),
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'rename',
                            child: Text('تسمية'),
                          ),
                          PopupMenuItem(
                            value: 'remove',
                            enabled: !last,
                            child: Text(
                              last ? 'حذف (يلزم مفتاح واحد على الأقل)' : 'حذف',
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.tonalIcon(
                onPressed: busy ? null : () => Navigator.pop(context, true),
                icon: const Icon(Icons.add),
                label: const Text('إضافة مفتاح'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a key's new name. It owns its text field's controller, which
/// lives until the dialog has finished closing.
class _Rename extends StatefulWidget {
  const _Rename(this.name);
  final String name;
  @override
  State<_Rename> createState() => _RenameState();
}

class _RenameState extends State<_Rename> {
  late final input = TextEditingController(text: widget.name);

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('تسمية المفتاح'),
    content: TextField(
      controller: input,
      autofocus: true,
      maxLength: 30,
      decoration: const InputDecoration(labelText: 'الاسم'),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text),
        child: const Text('حفظ'),
      ),
    ],
  );
}

/// A file in a message or waiting to be sent: its kind, name and size.
class FileChip extends StatelessWidget {
  const FileChip(this.file, {super.key, this.onColor = false});
  final Attachment file;

  /// Drawn on the teal of the user's message.
  final bool onColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = onColor ? Colors.white : colors.onSurface;
    final muted = onColor ? Colors.white70 : colors.onSurfaceVariant;
    return Container(
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 14, 8),
      decoration: BoxDecoration(
        color: onColor
            ? Colors.white.withValues(alpha: .14)
            : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: file.isPdf
                  ? const Color(0xffdc2626)
                  : kindLabel(file) == 'Word'
                  ? const Color(0xff2563eb)
                  : Brand.teal700,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              file.isPdf
                  ? Icons.picture_as_pdf_rounded
                  : file.isImage
                  ? Icons.image_rounded
                  : Icons.description_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  file.name ?? 'ملف',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${kindLabel(file)} · ${sizeLabel(file.bytes.length)}',
                  style: theme.textTheme.labelSmall?.copyWith(color: muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
