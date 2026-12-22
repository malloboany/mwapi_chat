import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'localization.dart';
import 'account.dart';
import 'brand.dart';
import 'chat.dart';
import 'drawing.dart';
import 'files.dart';
import 'history.dart';
import 'gateway_settings.dart';
import 'keys.dart';
import 'markdown.dart';
import 'mwapi.dart';
import 'setup.dart';
import 'settings.dart';
import 'preferences.dart';
import 'web_tools.dart';
import 'workspace.dart';
import 'workspace_ui.dart';
import 'voice.dart';

class Conversation extends StatefulWidget {
  const Conversation({
    super.key,
    required this.keys,
    required this.saveKeys,
    required this.client,
    required this.history,
    this.pickFile = pickAttachment,
    this.braveKey,
    this.saveBraveKey,
    this.initialWebMode = WebMode.auto,
    this.saveWebMode,
  });

  /// The saved keys. The chat uses the active one.
  final Keyring keys;

  /// Saves a changed keyring. The app then rebuilds this screen with it.
  final Future<void> Function(Keyring) saveKeys;
  final http.Client client;
  final Future<History> history;
  final String? braveKey;
  final Future<void> Function(String?)? saveBraveKey;
  final WebMode initialWebMode;
  final Future<void> Function(WebMode)? saveWebMode;

  /// Opens the system file picker. Tests replace it.
  final Future<Attachment?> Function() pickFile;

  @override
  State<Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<Conversation>
    with WidgetsBindingObserver {
  final draft = TextEditingController();
  final scroller = ScrollController();
  final scaffoldKey = GlobalKey<ScaffoldState>();
  final picker = ImagePicker();
  VoiceService? voice;
  VoiceService get speech =>
      voice ??= VoiceService(onText: receiveSpeech, onError: speechError);
  bool listening = false, speaking = false, voiceMode = false;
  String get voiceLanguage => context.preferences.dictationLanguage;
  String voicePrefix = '';
  int playbackGeneration = 0;
  List<Thread> threads = [];
  List<ChatProject> projects = [];
  int? projectId;
  bool onHome = true, temporary = false;
  int conversationGeneration = 0;
  String? temporaryGatewayBase;
  bool memoryEnabled = true;
  ChatProject? get activeProject =>
      projects.where((project) => project.id == projectId).firstOrNull;
  List<Turn> turns = [];
  List<String> models = [];
  Thread? current;
  Attachment? attachment;
  Turn? unsavedReply;
  late Mwapi api = _api();
  Mwapi _api() => Mwapi(
    widget.client,
    key.secret,
    gateway: key.gateway,
    webTools: WebTools(braveKey: widget.braveKey),
  );
  late WebMode webMode = widget.initialWebMode;
  String streamedText = '';
  String? replyStatus;
  Completer<void>? replyAbort;

  String get webLabel => switch (webMode) {
    WebMode.auto => 'ويب تلقائي',
    WebMode.always => 'بحث دائم',
    WebMode.research => 'بحث متعمّق',
    WebMode.off => 'الويب متوقف',
  };
  late String model = key.model;
  String? _error;
  String? voiceSetupLanguage;
  String? get error => _error;
  set error(String? message) {
    _error = message;
    voiceSetupLanguage = null;
  }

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
    WidgetsBinding.instance.addObserver(this);
    restore();
    loadModels();
  }

  @override
  void didUpdateWidget(Conversation old) {
    super.didUpdateWidget(old);
    final before = old.keys.active;
    if (before?.id == key.id && before?.secret == key.secret) {
      if (old.braveKey != widget.braveKey) api = _api();
      return;
    }
    api = _api();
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
    WidgetsBinding.instance.removeObserver(this);
    voice?.dispose();
    stopReply();
    draft.dispose();
    scroller.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      endVoiceMode();
    }
  }

  String voiceError(Object error) =>
      error is PlatformException && error.message != null
      ? error.message!
      : 'خدمة الصوت غير متاحة على هذا الجهاز.';

  Future<void> showVoiceSetupHelp() =>
      showVoiceSettings(context, failedLanguage: voiceSetupLanguage);

  void receiveSpeech(String text, bool complete) {
    if (!mounted || !listening) return;
    if (text.isNotEmpty) {
      final value = [
        voicePrefix,
        text,
      ].where((part) => part.isNotEmpty).join(' ');
      draft.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
    if (complete) {
      setState(() => listening = false);
      if (voiceMode && text.trim().isNotEmpty && !locked && !awaitingReply) {
        unawaited(send());
      }
    }
  }

  void speechError(String message) {
    if (!mounted) return;
    setState(() {
      listening = false;
      error = message;
    });
  }

  Future<void> dictate() async {
    if (listening) {
      try {
        await speech.stopListening();
      } catch (e) {
        speechError(voiceError(e));
      }
      return;
    }
    if (locked || speaking || awaitingReply) return;
    voicePrefix = draft.text.trim();
    setState(() {
      listening = true;
      error = null;
    });
    try {
      if (!await speech.listen(voiceLanguage) && mounted) {
        setState(() => listening = false);
      }
    } catch (e) {
      speechError(voiceError(e));
    }
  }

  void endVoiceMode() {
    if (!mounted || (!voiceMode && !listening && !speaking)) return;
    playbackGeneration++;
    setState(() {
      voiceMode = false;
      listening = false;
      speaking = false;
    });
    if (voice case final service?) {
      unawaited(service.cancelListening());
      unawaited(service.stopSpeaking());
    }
  }

  Future<void> toggleVoiceMode() async {
    if (voiceMode) {
      endVoiceMode();
      return;
    }
    if (locked || awaitingReply || imaging) return;
    if (speaking) {
      playbackGeneration++;
      await speech.stopSpeaking();
      if (!mounted) return;
    }
    setState(() {
      voiceMode = true;
      speaking = false;
    });
    if (!listening) await dictate();
  }

  Future<void> playVoice(String text, {bool resume = false}) async {
    final generation = ++playbackGeneration;
    if (speaking) {
      await speech.stopSpeaking();
      if (mounted && generation == playbackGeneration) {
        setState(() => speaking = false);
      }
      return;
    }
    if (listening) {
      await speech.cancelListening();
      if (!mounted) return;
    }
    setState(() {
      speaking = true;
      listening = false;
      error = null;
    });
    bool finished = false;
    final prose = spokenText(text);
    final message = prose.isEmpty && resume
        ? context.tr('تم إعداد المحتوى.')
        : text;
    final readingLanguage = context.preferences.readingLanguage;
    final language = readingLanguage == 'auto'
        ? (RegExp(r'[\u0600-\u06ff]').hasMatch(prose.isEmpty ? message : prose)
              ? 'ar'
              : 'en-US')
        : readingLanguage;
    try {
      finished = await speech.speak(message, language);
    } catch (e) {
      if (mounted && generation == playbackGeneration) {
        setState(() {
          error = voiceError(e);
          if (e is PlatformException &&
              const {
                'language',
                'language_missing',
                'language_unsupported',
                'tts_unavailable',
              }.contains(e.code)) {
            voiceMode = false;
            voiceSetupLanguage = language;
          }
        });
      }
    } finally {
      if (mounted && generation == playbackGeneration) {
        setState(() => speaking = false);
      }
    }
    if (finished &&
        generation == playbackGeneration &&
        resume &&
        mounted &&
        voiceMode &&
        !locked &&
        !awaitingReply) {
      await dictate();
    }
  }

  Future<void> restore() async {
    try {
      final store = await widget.history;
      final items = await store.threads();
      final savedProjects = await store.projects();
      final savedMemoryEnabled = await store.memoryEnabled();
      if (!mounted) return;
      setState(() {
        threads = items;
        projects = savedProjects;
        memoryEnabled = savedMemoryEnabled;
        loading = false;
      });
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

  String preferredModel(List<String> ids) =>
      ids.where((id) => id.contains('sonnet')).firstOrNull ??
      ids.where((id) => id.contains('claude')).firstOrNull ??
      ids.where((id) => !isImageModel(id)).firstOrNull ??
      ids.firstOrNull ??
      '';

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
            model = preferredModel(ids);
          }
        });
        if (chosen && model.isNotEmpty && !temporary) {
          quietly(ring.setModel(key.id, model));
        }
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
      if (isImageModel(selected)) endVoiceMode();
      setState(() => model = selected);
      if (!temporary) quietly(ring.setModel(key.id, selected));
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
        (name, secret, gateway) async {
          // Read the keyring now: it may have changed since the form opened.
          if (ring.bySecret(secret, gateway: gateway) case final same?) {
            throw ChatError('هذا المفتاح مضاف باسم «${same.name}».');
          }
          await widget.saveKeys(ring.add(name, secret, gateway: gateway));
        },
        adding: true,
        suggestedName: ring.nextName,
      ),
    ),
  );

  Future<void> openGatewaySettings() async {
    if (locked || unsavedReply != null) return;
    final choice = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => GatewaySettingsPage(ring: ring)),
    );
    if (!mounted || choice == null) return;
    if (choice == GatewaySettingsPage.add) {
      await addKey();
    } else if (ring.byId(choice) != null) {
      try {
        await widget.saveKeys(ring.select(choice));
      } catch (_) {
        if (mounted) setState(() => error = 'تعذّر حفظ إعدادات البوابة.');
      }
    }
  }

  void closeDrawer() {
    if (scaffoldKey.currentState?.isDrawerOpen == true) {
      scaffoldKey.currentState?.closeDrawer();
    }
  }

  /// Clears all in-memory state before entering a new session. Temporary
  /// conversations are never assigned a database thread ID.
  void resetConversation({
    required bool home,
    bool privateChat = false,
    int? project,
  }) {
    conversationGeneration++;
    onHome = home;
    temporary = privateChat;
    temporaryGatewayBase = null;
    current = null;
    projectId = project;
    turns = [];
    attachment = null;
    unsavedReply = null;
    streamedText = '';
    replyStatus = null;
    replyAbort = null;
    voicePrefix = '';
    draft.clear();
    error = home && storageFailed
        ? 'تعذّر فتح سجل المحادثات على الجهاز.'
        : null;
    model = key.model.isNotEmpty ? key.model : preferredModel(models);
  }

  void showHome() {
    closeDrawer();
    if (locked || unsavedReply != null) return;
    endVoiceMode();
    setState(() => resetConversation(home: true));
  }

  void startChat({int? project, bool privateChat = false}) {
    closeDrawer();
    if (locked || unsavedReply != null || (storageFailed && !privateChat)) {
      return;
    }
    endVoiceMode();
    setState(
      () => resetConversation(
        home: false,
        privateChat: privateChat,
        project: project,
      ),
    );
  }

  Future<void> openThread(Thread thread) async {
    closeDrawer();
    if (locked || unsavedReply != null) return;
    endVoiceMode();
    setState(() => loading = true);
    try {
      final items = await (await widget.history).turns(thread.id);
      if (!mounted) return;
      setState(() {
        resetConversation(home: false, project: thread.projectId);
        current = thread;
        turns = items;
        model = thread.model;
      });
      await follow(thread);
      scrollDown();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّرت قراءة المحادثة.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Asks whether to attach a picture from the gallery or any file.
  Future<void> attach() async {
    final generation = conversationGeneration;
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
                title: Text(context.tr('صورة من المعرض')),
                onTap: () => Navigator.pop(context, false),
              ),
              ListTile(
                leading: const Icon(Icons.attach_file_rounded),
                title: Text(context.tr('ملف')),
                subtitle: Text(
                  context.tr('PDF أو Word أو Excel أو CSV أو نص أو صورة'),
                ),
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (file == null ||
        !mounted ||
        locked ||
        generation != conversationGeneration) {
      return;
    }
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
    if (temporary) return pickAttachment(imagesOnly: true);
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
    if (temporary) {
      if (!mounted) return;
      setState(() => turns = [...turns, turn]);
      scrollDown();
      return;
    }
    final thread = await (await widget.history).append(
      current,
      model,
      key.id,
      turn,
      projectId: projectId,
    );
    if (!mounted) return;
    setState(() {
      turns = [...turns, turn];
      current = thread;
      threads = [thread, ...threads.where((other) => other.id != thread.id)];
    });
    scrollDown();
  }

  Future<void> refreshWorkspace() async {
    final store = await widget.history;
    final updatedProjects = await store.projects();
    final updatedThreads = await store.threads();
    final updatedMemory = await store.memoryEnabled();
    if (!mounted) return;
    setState(() {
      projects = updatedProjects;
      threads = updatedThreads;
      memoryEnabled = updatedMemory;
      if (current != null) {
        final refreshed = updatedThreads
            .where((thread) => thread.id == current?.id)
            .firstOrNull;
        if (refreshed == null) {
          resetConversation(home: true);
        } else {
          current = refreshed;
          projectId = refreshed.projectId;
        }
      }
      if (!projects.any((project) => project.id == projectId)) projectId = null;
    });
  }

  Future<void> memorySettings() async {
    final store = await widget.history;
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => MemoryPage(store)),
    );
    await refreshWorkspace();
  }

  Future<bool> confirmDeletion({
    required String title,
    required String message,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr(title)),
          content: Text(context.tr(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('حذف')),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> deleteConversation(Thread thread) async {
    closeDrawer();
    if (locked ||
        !await confirmDeletion(
          title: 'حذف المحادثة؟',
          message:
              'سيتم حذف «${thread.title}» ومرفقاتها والردود المحفوظة نهائياً من السجل.',
        )) {
      return;
    }
    if (!mounted || locked) return;
    endVoiceMode();
    setState(() => loading = true);
    try {
      await (await widget.history).deleteThread(thread.id);
      if (!mounted) return;
      setState(() {
        threads = threads.where((item) => item.id != thread.id).toList();
        if (current?.id == thread.id) resetConversation(home: true);
      });
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّر حذف المحادثة. حاول مجدداً.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<bool> deleteAllConversations() async {
    if (locked ||
        !await confirmDeletion(
          title: 'حذف جميع المحادثات؟',
          message: 'سيتم حذف كل المحادثات العامة ومحادثات جميع المشاريع مع ردودها ومرفقاتها. تبقى المشاريع وملفاتها والذاكرة والمفاتيح محفوظة.',
        )) {
      return false;
    }
    if (!mounted || locked) return false;
    endVoiceMode();
    setState(() => loading = true);
    try {
      await (await widget.history).deleteAllThreads();
      if (!mounted) return false;
      setState(() {
        threads = [];
        resetConversation(home: true);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('تم حذف جميع المحادثات.'))),
      );
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('تعذّر حذف سجل المحادثات.'))),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> openUsage() async {
    if (!key.gateway.supportsUsage) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => UsagePage(api, name: key.name)),
    );
  }

  Future<void> openSettings() async {
    closeDrawer();
    if (locked) return;
    endVoiceMode();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          openMemory: memorySettings,
          openKeys: openKeys,
          openGateways: openGatewaySettings,
          openUsage: openUsage,
          supportsUsage: () => key.gateway.supportsUsage,
          deleteAll: deleteAllConversations,
        ),
      ),
    );
  }

  Future<void> editProject(ChatProject? project) async {
    closeDrawer();
    final store = await widget.history;
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ProjectPage(
          store: store,
          project: project,
          pickFile: widget.pickFile,
        ),
      ),
    );
    await refreshWorkspace();
  }

  Future<void> moveConversation() async {
    final thread = current;
    if (thread == null) return;
    final destination = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: Text(context.tr('المحادثات العامة')),
              onTap: () => Navigator.pop(context, -1),
            ),
            for (final project in projects)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(project.name),
                onTap: () => Navigator.pop(context, project.id),
              ),
          ],
        ),
      ),
    );
    if (destination == null || !mounted) return;
    final id = destination == -1 ? null : destination;
    try {
      await (await widget.history).moveThread(thread.id, id);
      if (mounted) setState(() => projectId = id);
      await refreshWorkspace();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّر نقل المحادثة.');
    }
  }

  Future<ChatContext> replyContext() async {
    if (temporary && activeProject == null) {
      return const ChatContext(artifacts: true, temporary: true);
    }
    final store = await widget.history;
    final active = activeProject;
    final enabled = !temporary && await store.memoryEnabled();
    return ChatContext(
      project: active,
      files: active == null
          ? const []
          : (await store.projectFiles(active.id))
                .map((file) => file.attachment)
                .toList(),
      memories: enabled ? await store.memories() : const [],
      remember: enabled ? store.remember : null,
      forget: enabled ? store.forget : null,
      artifacts: true,
      temporary: temporary,
    );
  }

  Future<void> webSettings() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (mode, title, subtitle) in [
                (
                  WebMode.auto,
                  'بحث تلقائي',
                  'يبحث عندما يحتاج معلومات حديثة. قد يرسل كلمات البحث إلى محرك البحث.',
                ),
                (
                  WebMode.always,
                  'بحث دائماً',
                  'اطلب البحث لكل رسالة، وقد تُرسل كلمات السؤال إلى محرك البحث.',
                ),
                (
                  WebMode.research,
                  'بحث متعمّق · Deep Research',
                  'يخطط لعدة محاور عامة، يبحث ويقرأ المصادر ثم يكتب تقريراً موثّقاً. يحتاج وقتاً وطلبين للنموذج على الأقل.',
                ),
                (
                  WebMode.off,
                  'إيقاف الويب',
                  'الإجابة دون استخدام أدوات البحث والتصفح.',
                ),
              ])
                ListTile(
                  leading: Icon(
                    webMode == mode
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  title: Text(context.tr(title)),
                  subtitle: Text(context.tr(subtitle)),
                  onTap: () => Navigator.pop(context, mode.name),
                ),
              if (widget.saveBraveKey != null)
                ListTile(
                  leading: const Icon(Icons.manage_search),
                  title: Text(context.tr('محرك البحث')),
                  subtitle: Text(
                    context.tr(
                      (widget.braveKey ?? '').isEmpty
                          ? 'تلقائي · DuckDuckGo وBing'
                          : 'Brave Search API',
                    ),
                  ),
                  onTap: () => Navigator.pop(context, 'provider'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'provider') {
      await configureSearch();
    } else {
      final mode = WebMode.values.byName(choice);
      try {
        await widget.saveWebMode?.call(mode);
        if (mounted) setState(() => webMode = mode);
      } catch (_) {
        if (mounted) setState(() => error = 'تعذّر حفظ إعداد البحث.');
      }
    }
  }

  Future<void> configureSearch() async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _SearchKeyDialog(widget.braveKey ?? ''),
    );
    if (!mounted || value == null) return;
    if (value.isNotEmpty && !isValidKey(value)) {
      setState(() => error = 'مفتاح البحث يحتوي على أحرف غير صالحة.');
      return;
    }
    try {
      await widget.saveBraveKey?.call(value.isEmpty ? null : value);
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّر حفظ مفتاح البحث.');
    }
  }

  void stopReply() {
    final abort = replyAbort;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  Future<bool> confirmGatewayChange() async {
    final thread = current;
    if (turns.isEmpty || (!temporary && thread == null)) return true;
    final previous = temporary
        ? temporaryGatewayBase
        : (thread!.keyId == null ? ring.keys.first : ring.byId(thread.keyId))
              ?.gateway
              .baseUrl;
    if ((temporary && previous == null) || previous == key.gateway.baseUrl) {
      return true;
    }
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(context.tr('متابعة المحادثة مع بوابة أخرى؟')),
            content: Text(
              context.tr(
                'سيُرسل سياق المحادثة الحالي إلى ${key.gateway.name} (${key.gateway.baseUrl}).',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(context.tr('إلغاء')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.tr('متابعة')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> send({bool streaming = true}) async {
    if (onHome || locked || (storageFailed && !temporary)) return;
    final generation = conversationGeneration;
    if (!awaitingReply && draft.text.trim().isEmpty && attachment == null) {
      return;
    }
    if (model.isEmpty) {
      await selectModel();
      if (!mounted || generation != conversationGeneration || model.isEmpty) {
        return;
      }
    }
    if (imaging && !awaitingReply && attachment != null) {
      setState(() => error = 'نماذج الصور تأخذ وصفاً نصياً فقط. أزل المرفق.');
      return;
    }
    if (unsavedReply == null && !await confirmGatewayChange()) return;
    if (!mounted || locked || generation != conversationGeneration || onHome) {
      return;
    }
    Turn? completedReply;
    setState(() {
      working = true;
      error = null;
      streamedText = '';
      replyStatus = null;
      if (temporary) temporaryGatewayBase = key.gateway.baseUrl;
    });
    try {
      if (speaking) {
        playbackGeneration++;
        await speech.stopSpeaking();
        if (!mounted) return;
        setState(() => speaking = false);
      }
      if (listening) {
        await speech.cancelListening();
        if (!mounted) return;
        setState(() => listening = false);
      }
      if (!awaitingReply) {
        await append(Turn('user', draft.text.trim(), attachment: attachment));
        if (!mounted) return;
        setState(() {
          draft.clear();
          attachment = null;
        });
      }
      final Turn reply;
      if (unsavedReply != null) {
        reply = unsavedReply!;
      } else if (imaging) {
        reply = await api.image(model, turns.last.text);
      } else {
        final abort = Completer<void>();
        setState(() => replyAbort = abort);
        reply = await api.reply(
          model,
          turns,
          webMode: webMode,
          context: await replyContext(),
          streaming: streaming,
          abort: abort.future,
          onText: (text) {
            if (mounted && !abort.isCompleted) {
              setState(() => streamedText = text);
              scrollDown();
            }
          },
          onStatus: (status) {
            if (mounted && !abort.isCompleted) {
              setState(() => replyStatus = status);
            }
          },
        );
      }
      if (!mounted) return;
      setState(() {
        streamedText = '';
        replyAbort = null;
      });
      unsavedReply = reply;
      await append(reply);
      unsavedReply = null;
      completedReply = reply;
    } on http.RequestAbortedException {
      if (mounted) {
        final partial = streamedText;
        setState(() {
          streamedText = '';
          replyAbort = null;
        });
        if (partial.trim().isEmpty) {
          setState(() => error = 'تم إيقاف الرد. يمكنك إعادة طلبه.');
        } else {
          unsavedReply = Turn(
            'assistant',
            partial,
            notice: 'تم إيقاف الرد قبل اكتماله.',
          );
          try {
            await append(unsavedReply!);
            unsavedReply = null;
          } catch (_) {
            if (mounted) setState(() => error = 'تعذّر حفظ الرد الجزئي.');
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : 'تعذّر إكمال العملية. حاول مجدداً.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          working = false;
          streamedText = '';
          replyStatus = null;
          replyAbort = null;
        });
      }
    }
    if (mounted &&
        voiceMode &&
        completedReply != null &&
        completedReply.text.isNotEmpty) {
      unawaited(playVoice(completedReply.text, resume: true));
    }
  }

  String? projectName(int? id) =>
      projects.where((project) => project.id == id).firstOrNull?.name;

  List<Widget> navigationItems(BuildContext context, {required bool busy}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return [
      FilledButton.icon(
        onPressed: busy || storageFailed ? null : () => startChat(),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: const Icon(Icons.add_rounded),
        label: Text(context.tr('محادثة جديدة')),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: busy ? null : () => startChat(privateChat: true),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: const Icon(Icons.visibility_off_outlined),
        label: Text(context.tr('محادثة مؤقتة · Incognito')),
      ),
      const SizedBox(height: 20),
      Row(
        children: [
          Expanded(
            child: Text(
              context.tr('المشاريع'),
              style: theme.textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: context.tr('مشروع جديد'),
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: busy || storageFailed ? null : () => editProject(null),
          ),
        ],
      ),
      if (projects.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            context.tr('لا توجد مشاريع بعد.'),
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ),
      for (final project in projects)
        ListTile(
          contentPadding: EdgeInsets.zero,
          selected: !onHome && projectId == project.id,
          leading: const Icon(Icons.folder_outlined),
          title: Text(
            project.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: busy ? null : () => editProject(project),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: context.tr('محادثة مؤقتة في ${project.name}'),
                icon: const Icon(Icons.visibility_off_outlined),
                onPressed: busy
                    ? null
                    : () => startChat(project: project.id, privateChat: true),
              ),
              IconButton(
                tooltip: context.tr('محادثة جديدة في ${project.name}'),
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                onPressed: busy ? null : () => startChat(project: project.id),
              ),
            ],
          ),
        ),
      const Divider(height: 28),
      Text(context.tr('سجل المحادثات'), style: theme.textTheme.titleMedium),
      const SizedBox(height: 6),
      if (threads.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            context.tr('لا توجد محادثات محفوظة بعد.'),
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ),
      for (final thread in threads)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          selected: current?.id == thread.id,
          leading: const Icon(Icons.chat_bubble_outline_rounded, size: 19),
          title: Text(
            thread.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: thread.projectId == null
              ? null
              : Text(
                  projectName(thread.projectId) ?? context.tr('مشروع'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          onTap: busy ? null : () => openThread(thread),
          trailing: IconButton(
            tooltip: context.tr('حذف ${thread.title}'),
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: locked ? null : () => deleteConversation(thread),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = locked || unsavedReply != null;
    return PopScope(
      canPop: onHome,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (scaffoldKey.currentState?.isDrawerOpen == true) {
          closeDrawer();
          return;
        }
        if (!onHome && !busy) showHome();
      },
      child: Scaffold(
        key: scaffoldKey,
        onDrawerChanged: (open) {
          if (open) endVoiceMode();
        },
        appBar: AppBar(
          titleSpacing: 4,
          shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
          title: Text(
            onHome
                ? 'MWAPI Chat'
                : temporary
                ? (activeProject == null
                      ? context.tr('محادثة مؤقتة')
                      : context.tr('محادثة مؤقتة · ${activeProject!.name}'))
                : current?.title ??
                      activeProject?.name ??
                      context.tr('محادثة جديدة'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (!onHome)
              IconButton(
                tooltip: context.tr('الرئيسية'),
                icon: const Icon(Icons.home_outlined),
                onPressed: busy ? null : showHome,
              ),
            IconButton(
              tooltip: context.tr('الإعدادات'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: locked ? null : openSettings,
            ),
            if (current != null && projects.isNotEmpty)
              IconButton(
                tooltip: context.tr('نقل المحادثة إلى مشروع'),
                icon: const Icon(Icons.drive_file_move_outline),
                onPressed: busy ? null : moveConversation,
              ),
            if (activeProject != null)
              IconButton(
                tooltip: context.tr('إعدادات المشروع'),
                icon: const Icon(Icons.folder_open_outlined),
                onPressed: busy ? null : () => editProject(activeProject),
              ),
            const SizedBox(width: 4),
          ],
          bottom: onHome
              ? null
              : PreferredSize(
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
                            label: model.isEmpty
                                ? context.tr('اختيار النموذج')
                                : model,
                            onPressed: busy ? null : selectModel,
                          ),
                          if (!imaging)
                            _Pill(
                              icon: Icons.language_rounded,
                              label: context.tr(webLabel),
                              accent: webMode != WebMode.off,
                              onPressed: busy ? null : webSettings,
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
                            context.tr('المحادثات'),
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
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  children: navigationItems(context, busy: busy),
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
                        dense: true,
                        leading: const Icon(Icons.psychology_outlined),
                        title: Text(context.tr('الذاكرة')),
                        subtitle: Text(
                          context.tr(memoryEnabled ? 'مفعّلة' : 'متوقفة'),
                        ),
                        onTap: busy
                            ? null
                            : () {
                                closeDrawer();
                                memorySettings();
                              },
                      ),
                      ListTile(
                        leading: const Icon(Icons.key_rounded),
                        title: Text(context.tr('المفاتيح')),
                        subtitle: Text(key.name),
                        trailing: Icon(
                          Directionality.of(context) == TextDirection.rtl
                              ? Icons.chevron_left_rounded
                              : Icons.chevron_right_rounded,
                        ),
                        onTap: busy
                            ? null
                            : () {
                                closeDrawer();
                                openKeys();
                              },
                      ),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.settings_outlined),
                        title: Text(context.tr('إعدادات البوابات')),
                        subtitle: Text(
                          context.tr('الخدمة: ${key.gateway.name}'),
                        ),
                        onTap: busy
                            ? null
                            : () {
                                closeDrawer();
                                openGatewaySettings();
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
              child: onHome
                  ? ListView(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                      children: [
                        if (loading) const LinearProgressIndicator(),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              context.tr(error!),
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        ...navigationItems(context, busy: busy),
                      ],
                    )
                  : Column(
                      children: [
                        if (temporary)
                          Container(
                            margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colors.secondaryContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.visibility_off_outlined,
                                  color: colors.onSecondaryContainer,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    context.tr(
                                      'محادثة مؤقتة. تُحذف عند العودة للرئيسية أو فتح محادثة أخرى أو إغلاق التطبيق. الذاكرة معطّلة والطلبات تصل إلى بوابة الـAPI المختارة.',
                                    ),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (model.isEmpty && modelError != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                            child: Text(
                              '${context.tr('تعذّر جلب النماذج.')} ${context.tr(modelError!)}',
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
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    16,
                                    14,
                                    8,
                                  ),
                                  itemCount:
                                      turns.length +
                                      (streamedText.isEmpty ? 0 : 1),
                                  itemBuilder: (_, i) => i < turns.length
                                      ? _Bubble(
                                          turns[i],
                                          onSpeak: busy
                                              ? null
                                              : () => playVoice(turns[i].text),
                                        )
                                      : _Bubble(
                                          Turn('assistant', streamedText),
                                          streaming: true,
                                        ),
                                ),
                        ),
                        if (voiceMode || listening || speaking)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  listening
                                      ? Icons.mic
                                      : speaking
                                      ? Icons.volume_up
                                      : Icons.headset_mic,
                                  color: colors.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    context.tr(
                                      listening
                                          ? 'جارٍ الاستماع…'
                                          : speaking
                                          ? 'جارٍ قراءة الإجابة…'
                                          : 'المحادثة الصوتية مفعّلة',
                                    ),
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: context.tr('لغة التحدث'),
                                  initialValue: voiceLanguage,
                                  onSelected: (language) => savePreferences(
                                    context,
                                    context.preferences.copyWith(
                                      dictationLanguage: language,
                                    ),
                                  ),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'ar-SY',
                                      child: Text(context.tr('العربية')),
                                    ),
                                    PopupMenuItem(
                                      value: 'en-US',
                                      child: Text('English'),
                                    ),
                                  ],
                                  child: Text(
                                    context.tr(
                                      voiceLanguage == 'ar-SY' ? 'عربي' : 'EN',
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: context.tr('إيقاف الصوت'),
                                  icon: const Icon(Icons.stop_circle_outlined),
                                  onPressed: endVoiceMode,
                                ),
                              ],
                            ),
                          ),
                        if (working)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: const LinearProgressIndicator(
                                minHeight: 3,
                              ),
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
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  spacing: 10,
                                  children: [
                                    Icon(
                                      Icons.error_outline_rounded,
                                      color: colors.onErrorContainer,
                                    ),
                                    Expanded(
                                      child: Text(
                                        context.tr(error!),
                                        style: TextStyle(
                                          color: colors.onErrorContainer,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (voiceSetupLanguage != null)
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: colors.onErrorContainer,
                                    ),
                                    onPressed: showVoiceSetupHelp,
                                    icon: const Icon(Icons.settings_outlined),
                                    label: Text(
                                      context.tr('إعداد الصوت وتحميل اللغة'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if ((!storageFailed || temporary) && awaitingReply)
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: FilledButton.tonalIcon(
                              onPressed: replyAbort != null
                                  ? stopReply
                                  : (locked ? null : send),
                              icon: Icon(
                                replyAbort != null
                                    ? Icons.stop_circle_outlined
                                    : Icons.refresh_rounded,
                              ),
                              label: Text(
                                working
                                    ? (imaging
                                          ? context.tr('جارٍ توليد الصورة…')
                                          : '${context.tr(replyStatus ?? 'بانتظار الرد…')}${replyAbort != null ? ' · ${context.tr('إيقاف')}' : ''}')
                                    : unsavedReply != null
                                    ? context.tr('إعادة حفظ الرد')
                                    : context.tr('إعادة طلب الرد'),
                              ),
                            ),
                          ),
                        if (awaitingReply &&
                            error != null &&
                            !locked &&
                            !imaging &&
                            (!storageFailed || temporary) &&
                            unsavedReply == null)
                          TextButton.icon(
                            onPressed: () => send(streaming: false),
                            icon: const Icon(Icons.refresh),
                            label: Text(context.tr('إعادة طلب الرد بدون بث')),
                          ),
                        if (!awaitingReply && (!storageFailed || temporary))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerLowest,
                                borderRadius: BorderRadius.circular(26),
                                border: Border.all(
                                  color: colors.outlineVariant,
                                ),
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
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              child: Image.memory(
                                                file.bytes,
                                                width: 76,
                                                height: 68,
                                                fit: BoxFit.cover,
                                              ),
                                            )
                                          else
                                            Padding(
                                              padding:
                                                  const EdgeInsetsDirectional.only(
                                                    end: 34,
                                                  ),
                                              child: FileChip(file),
                                            ),
                                          PositionedDirectional(
                                            top: file.isImage ? 2 : 4,
                                            end: file.isImage ? 2 : 0,
                                            child: IconButton.filledTonal(
                                              tooltip: context.tr(
                                                'إزالة المرفق',
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                              iconSize: 16,
                                              onPressed: locked
                                                  ? null
                                                  : () => setState(
                                                      () => attachment = null,
                                                    ),
                                              icon: const Icon(
                                                Icons.close_rounded,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      IconButton(
                                        tooltip: context.tr('إرفاق'),
                                        onPressed: locked || imaging
                                            ? null
                                            : attach,
                                        icon: const Icon(
                                          Icons.attach_file_rounded,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: context.tr(
                                          listening
                                              ? 'إنهاء الإملاء'
                                              : 'إملاء صوتي',
                                        ),
                                        onPressed: locked || speaking
                                            ? null
                                            : dictate,
                                        icon: Icon(
                                          listening
                                              ? Icons.mic
                                              : Icons.mic_none_rounded,
                                          color: listening
                                              ? colors.primary
                                              : null,
                                        ),
                                      ),
                                      Expanded(
                                        child: TextField(
                                          controller: draft,
                                          enabled: !locked,
                                          minLines: 1,
                                          maxLines: 5,
                                          decoration: InputDecoration(
                                            hintText: context.tr(
                                              imaging
                                                  ? 'صف الصورة…'
                                                  : 'اكتب رسالتك…',
                                            ),
                                            filled: false,
                                            isDense: true,
                                            border: InputBorder.none,
                                            enabledBorder: InputBorder.none,
                                            focusedBorder: InputBorder.none,
                                            disabledBorder: InputBorder.none,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: 4,
                                                  vertical: 12,
                                                ),
                                          ),
                                        ),
                                      ),
                                      if (!imaging)
                                        IconButton(
                                          tooltip: context.tr(
                                            voiceMode
                                                ? 'إيقاف المحادثة الصوتية'
                                                : 'بدء المحادثة الصوتية',
                                          ),
                                          onPressed: locked && !voiceMode
                                              ? null
                                              : toggleVoiceMode,
                                          icon: Icon(
                                            voiceMode
                                                ? Icons.headset_mic
                                                : Icons.headset_mic_outlined,
                                            color: voiceMode
                                                ? colors.primary
                                                : null,
                                          ),
                                        ),
                                      const SizedBox(width: 2),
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
        tooltip: context.tr('إرسال'),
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
              context.tr(
                imaging ? 'شو الصورة اللي بدك ياها؟' : 'شو حابب تسأل؟',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.tr(
                imaging
                    ? 'اكتب وصف الصورة، وبيرجعلك النموذج صورة.'
                    : 'اكتب رسالة أو أرفق صورة.',
              ),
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
  const _Bubble(this.turn, {this.streaming = false, this.onSpeak});
  final Turn turn;
  final bool streaming;
  final VoidCallback? onSpeak;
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
                      context.tr('المساعد'),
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
                      semanticLabel: context.tr('صورة مولّدة'),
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
                  : MarkdownView(turn.text, artifacts: !streaming),
            if (turn.notice case final notice?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  context.tr(notice),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            if (turn.sources.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                context.tr('المصادر ونتائج البحث'),
                style: theme.textTheme.labelLarge,
              ),
              for (final source in turn.sources)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  onPressed: () async {
                    final uri = Uri.tryParse(source.url);
                    if (uri != null && WebTools.isPublicUrl(uri)) {
                      try {
                        if (await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        )) {
                          return;
                        }
                      } catch (_) {
                        /* Show feedback below. */
                      }
                    }
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(
                          content: Text(context.tr('تعذّر فتح المصدر.')),
                        ),
                      );
                    }
                  },
                  icon: Icon(
                    source.read ? Icons.article_outlined : Icons.link,
                    size: 16,
                  ),
                  label: Text(
                    source.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            if (turn.fileReferences.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                leading: const Icon(Icons.snippet_folder_outlined),
                title: Text(
                  context.tr('مراجع الملفات (${turn.fileReferences.length})'),
                  style: theme.textTheme.labelLarge,
                ),
                children: [
                  for (final reference in turn.fileReferences)
                    ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                      title: Text(
                        '${reference.id} · ${reference.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(reference.location),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                          child: SelectableText(
                            reference.text,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            if (!streaming &&
                (!user || turn.input != null || turn.output != null))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: turn.input != null || turn.output != null
                          ? Text(
                              context.tr(
                                'رموز الإدخال ${turn.input ?? "—"}  ·  الإخراج ${turn.output ?? "—"}',
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: muted,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (!user && turn.text.isNotEmpty) ...[
                      if (onSpeak != null)
                        IconButton(
                          tooltip: context.tr('قراءة الرد صوتياً'),
                          icon: const Icon(Icons.volume_up_outlined, size: 20),
                          onPressed: onSpeak,
                        ),
                      CopyButton(turn.text, tooltip: context.tr('نسخ الرد')),
                    ],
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
    title: Text(context.tr('اختيار النموذج')),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: input,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: context.tr('معرّف النموذج'),
              ),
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
                label: Text(
                  context.tr(busy ? 'جارٍ التحميل…' : 'تحديث القائمة'),
                ),
              ),
            ),
            if (items.isEmpty)
              Text(
                context.tr('يمكنك كتابة معرّف النموذج المتاح لمفتاحك يدوياً.'),
              ),
            for (final id in items)
              ListTile(
                leading: isImageModel(id)
                    ? const Icon(Icons.image_outlined)
                    : null,
                title: Text(id),
                subtitle: isImageModel(id)
                    ? Text(context.tr('توليد صور'))
                    : null,
                onTap: () => Navigator.pop(context, id),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('إلغاء')),
      ),
      FilledButton(
        onPressed: () {
          if (input.text.trim().isNotEmpty) {
            Navigator.pop(context, input.text.trim());
          }
        },
        child: Text(context.tr('اختيار')),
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
          SnackBar(content: Text(context.tr('تعذّر حفظ المفاتيح على الجهاز.'))),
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
        title: Text(context.tr('حذف «${key.name}»؟')),
        content: Text(
          context.tr(
            'يُحذف المفتاح من هذا الجهاز فقط، ويبقى صالحاً في حسابك لدى الخدمة.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('حذف')),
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
                context.tr('المفاتيح'),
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
                                key.gateway.name,
                                if (key.model.isNotEmpty) key.model,
                              ].join('  ·  '),
                              textDirection: TextDirection.ltr,
                              textAlign: TextAlign.end,
                            )
                          : Text(
                              context.tr(
                                'في المفتاح أحرف غير صالحة. احذفه وأضفه من جديد.',
                              ),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                      onTap: busy
                          ? null
                          : () => change(ring.select(key.id), close: true),
                      trailing: PopupMenuButton<String>(
                        tooltip: context.tr('خيارات المفتاح'),
                        enabled: !busy,
                        onSelected: (action) =>
                            action == 'rename' ? rename(key) : remove(key),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'rename',
                            child: Text(context.tr('تسمية')),
                          ),
                          PopupMenuItem(
                            value: 'remove',
                            enabled: !last,
                            child: Text(
                              context.tr(
                                last
                                    ? 'حذف (يلزم مفتاح واحد على الأقل)'
                                    : 'حذف',
                              ),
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
                label: Text(context.tr('إضافة مفتاح')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchKeyDialog extends StatefulWidget {
  const _SearchKeyDialog(this.keyValue);
  final String keyValue;

  @override
  State<_SearchKeyDialog> createState() => _SearchKeyDialogState();
}

class _SearchKeyDialogState extends State<_SearchKeyDialog> {
  late final input = TextEditingController(text: widget.keyValue);

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('مفتاح Brave Search')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.tr(
            'اختياري. اترك الحقل فارغاً لاستخدام محركات البحث التلقائية.',
          ),
        ),
        TextField(
          controller: input,
          obscureText: true,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'Brave API Key'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('إلغاء')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text.trim()),
        child: Text(context.tr('حفظ')),
      ),
    ],
  );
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
    title: Text(context.tr('تسمية المفتاح')),
    content: TextField(
      controller: input,
      autofocus: true,
      maxLength: 30,
      decoration: InputDecoration(labelText: context.tr('الاسم')),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('إلغاء')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text),
        child: Text(context.tr('حفظ')),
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
                  file.name ?? context.tr('ملف'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${context.tr(kindLabel(file))} · ${context.tr(sizeLabel(file.bytes.length))}',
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
