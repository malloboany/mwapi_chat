import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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
  final picker = ImagePicker();
  VoiceService? voice;
  VoiceService get speech =>
      voice ??= VoiceService(onText: receiveSpeech, onError: speechError);
  bool listening = false, speaking = false, voiceMode = false;
  String voiceLanguage = 'ar-SY';
  String voicePrefix = '';
  int playbackGeneration = 0;
  List<Thread> threads = [];
  List<ChatProject> projects = [];
  int? projectId;
  bool memoryEnabled = true;
  ChatProject? get activeProject =>
      projects.where((project) => project.id == projectId).firstOrNull;
  List<Thread> get visibleThreads =>
      threads.where((thread) => thread.projectId == projectId).toList();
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

  Future<void> showVoiceSetupHelp() async {
    final language = voiceSetupLanguage;
    if (language == null) return;
    final arabic = language.startsWith('ar');
    final action = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(arabic ? 'إعداد الصوت العربي' : 'إعداد قراءة النصوص'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            const Text(
              'افتح إعدادات تحويل النص إلى كلام واختر محركاً يدعم اللغة، مثل محرك Google.',
            ),
            Text(
              'من إعدادات المحرك اختر «تثبيت بيانات الصوت» ونزّل ${arabic ? 'اللغة العربية' : 'اللغة الإنجليزية'}.',
            ),
            const Text(
              'على أجهزة Samsung: الإعدادات ← الإدارة العامة ← تحويل النص إلى كلام.',
            ),
            const Text(
              'بعد تثبيت الصوت، ارجع إلى المحادثة واضغط زر قراءة الرد مجدداً.',
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialog, 'settings'),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('فتح إعدادات النطق'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(dialog, 'install'),
              icon: const Icon(Icons.download_outlined),
              label: const Text('تثبيت بيانات الصوت'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(dialog, 'google'),
              icon: const Icon(Icons.shop_outlined),
              label: const Text('تثبيت أو تحديث محرك Google'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    var opened = false;
    try {
      opened = switch (action) {
        'settings' => await VoiceService.openTtsSettings(),
        'install' => await VoiceService.installTtsData(),
        'google' => await launchUrl(
          Uri.https('play.google.com', '/store/apps/details', {
            'id': 'com.google.android.tts',
          }),
          mode: LaunchMode.externalApplication,
        ),
        _ => false,
      };
    } catch (_) {
      // The instructions remain available if the device cannot open the link.
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تعذّر فتح الصفحة. ابحث في إعدادات الجهاز عن «تحويل النص إلى كلام»، أو عن Speech Recognition & Synthesis في Google Play.',
          ),
        ),
      );
    }
  }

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
    final message = prose.isEmpty && resume ? 'تم إعداد المحتوى.' : text;
    final language =
        RegExp(r'[\u0600-\u06ff]').hasMatch(prose.isEmpty ? message : prose)
        ? 'ar'
        : 'en-US';
    try {
      finished = await speech.speak(message, language);
    } catch (e) {
      if (mounted && generation == playbackGeneration) {
        setState(() {
          error = voiceError(e);
          if (defaultTargetPlatform == TargetPlatform.android &&
              e is PlatformException &&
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
      final thread = items.firstOrNull;
      final messages = thread == null ? <Turn>[] : await store.turns(thread.id);
      if (!mounted) return;
      setState(() {
        threads = items;
        projects = savedProjects;
        memoryEnabled = savedMemoryEnabled;
        projectId = thread?.projectId;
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
      if (isImageModel(selected)) endVoiceMode();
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

  Future<void> openThread(Thread? thread) async {
    Navigator.pop(context);
    await activateThread(thread);
  }

  Future<void> activateThread(Thread? thread) async {
    if (locked || unsavedReply != null) return;
    endVoiceMode();
    setState(() => loading = true);
    try {
      final items = thread == null
          ? <Turn>[]
          : await (await widget.history).turns(thread.id);
      if (!mounted) return;
      setState(() {
        current = thread;
        if (thread != null) projectId = thread.projectId;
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
                subtitle: const Text(
                  'PDF أو Word أو Excel أو CSV أو نص أو صورة',
                ),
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

  Future<void> chooseProject(int? id) async {
    Navigator.pop(context);
    if (locked || unsavedReply != null) return;
    setState(() => projectId = id);
    await activateThread(
      threads.where((thread) => thread.projectId == id).firstOrNull,
    );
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
      current = updatedThreads
          .where((thread) => thread.id == current?.id)
          .firstOrNull;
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

  Future<void> editProject(ChatProject? project) async {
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
              title: const Text('المحادثات العامة'),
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
    final store = await widget.history;
    final active = activeProject;
    final enabled = await store.memoryEnabled();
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
                  title: Text(title),
                  subtitle: Text(subtitle),
                  onTap: () => Navigator.pop(context, mode.name),
                ),
              if (widget.saveBraveKey != null)
                ListTile(
                  leading: const Icon(Icons.manage_search),
                  title: const Text('محرك البحث'),
                  subtitle: Text(
                    (widget.braveKey ?? '').isEmpty
                        ? 'تلقائي · DuckDuckGo وBing'
                        : 'Brave Search API',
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
    if (thread == null || turns.isEmpty) return true;
    final previous = thread.keyId == null
        ? ring.keys.first
        : ring.byId(thread.keyId);
    if (previous?.gateway.baseUrl == key.gateway.baseUrl) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('متابعة المحادثة مع بوابة أخرى؟'),
            content: Text(
              'سيُرسل سياق المحادثة الحالي إلى ${key.gateway.name} (${key.gateway.baseUrl}).',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('متابعة'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> send({bool streaming = true}) async {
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
    if (unsavedReply == null && !await confirmGatewayChange()) return;
    if (!mounted || locked) return;
    Turn? completedReply;
    setState(() {
      working = true;
      error = null;
      streamedText = '';
      replyStatus = null;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = locked || unsavedReply != null;
    return Scaffold(
      onDrawerChanged: (open) {
        if (open) endVoiceMode();
      },
      appBar: AppBar(
        titleSpacing: 4,
        shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
        title: Text(
          current?.title ?? activeProject?.name ?? 'محادثة جديدة',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (current != null && projects.isNotEmpty)
            IconButton(
              tooltip: 'نقل المحادثة إلى مشروع',
              icon: const Icon(Icons.drive_file_move_outline),
              onPressed: busy ? null : moveConversation,
            ),
          if (activeProject != null)
            IconButton(
              tooltip: 'إعدادات المشروع',
              icon: const Icon(Icons.folder_open_outlined),
              onPressed: busy ? null : () => editProject(activeProject),
            ),
          if (key.gateway.supportsUsage)
            IconButton(
              tooltip: 'الرصيد والاستخدام',
              icon: const Icon(Icons.account_balance_wallet_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UsagePage(api, name: key.name),
                ),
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
                  if (!imaging)
                    _Pill(
                      icon: Icons.language_rounded,
                      label: webLabel,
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
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.chat_bubble_outline_rounded),
                    title: const Text('المحادثات العامة'),
                    selected: projectId == null,
                    onTap: busy ? null : () => chooseProject(null),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'المشاريع',
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'مشروع جديد',
                        icon: const Icon(Icons.create_new_folder_outlined),
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.pop(context);
                                editProject(null);
                              },
                      ),
                    ],
                  ),
                  for (final project in projects)
                    ListTile(
                      dense: true,
                      selected: projectId == project.id,
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(
                        project.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: busy ? null : () => chooseProject(project.id),
                      trailing: IconButton(
                        tooltip: 'إعدادات ${project.name}',
                        icon: const Icon(Icons.more_horiz),
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.pop(context);
                                editProject(project);
                              },
                      ),
                    ),
                  const Divider(),
                  if (visibleThreads.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'لا توجد محادثات محفوظة بعد.',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                  for (final thread in visibleThreads)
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
                      dense: true,
                      leading: const Icon(Icons.psychology_outlined),
                      title: const Text('الذاكرة'),
                      subtitle: Text(memoryEnabled ? 'مفعّلة' : 'متوقفة'),
                      onTap: busy
                          ? null
                          : () {
                              Navigator.pop(context);
                              memorySettings();
                            },
                    ),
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
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.settings_outlined),
                      title: const Text('إعدادات البوابات'),
                      subtitle: Text('الخدمة: ${key.gateway.name}'),
                      onTap: busy
                          ? null
                          : () {
                              Navigator.pop(context);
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
                          itemCount:
                              turns.length + (streamedText.isEmpty ? 0 : 1),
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
                            listening
                                ? 'جارٍ الاستماع…'
                                : speaking
                                ? 'جارٍ قراءة الإجابة…'
                                : 'المحادثة الصوتية مفعّلة',
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'لغة التحدث',
                          initialValue: voiceLanguage,
                          onSelected: (language) =>
                              setState(() => voiceLanguage = language),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'ar-SY',
                              child: Text('العربية'),
                            ),
                            PopupMenuItem(
                              value: 'en-US',
                              child: Text('English'),
                            ),
                          ],
                          child: Text(voiceLanguage == 'ar-SY' ? 'عربي' : 'EN'),
                        ),
                        IconButton(
                          tooltip: 'إيقاف الصوت',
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
                                error!,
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
                            label: const Text('إعداد الصوت وتحميل اللغة'),
                          ),
                      ],
                    ),
                  ),
                if (!storageFailed && awaitingReply)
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
                                  ? 'جارٍ توليد الصورة…'
                                  : '${replyStatus ?? 'بانتظار الرد…'}${replyAbort != null ? ' · إيقاف' : ''}')
                            : unsavedReply != null
                            ? 'إعادة حفظ الرد'
                            : 'إعادة طلب الرد',
                      ),
                    ),
                  ),
                if (awaitingReply &&
                    error != null &&
                    !locked &&
                    !imaging &&
                    !storageFailed &&
                    unsavedReply == null)
                  TextButton.icon(
                    onPressed: () => send(streaming: false),
                    icon: const Icon(Icons.refresh),
                    label: const Text('إعادة طلب الرد بدون بث'),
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
                              IconButton(
                                tooltip: listening
                                    ? 'إنهاء الإملاء'
                                    : 'إملاء صوتي',
                                onPressed: locked || speaking ? null : dictate,
                                icon: Icon(
                                  listening
                                      ? Icons.mic
                                      : Icons.mic_none_rounded,
                                  color: listening ? colors.primary : null,
                                ),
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
                              if (!imaging)
                                IconButton(
                                  tooltip: voiceMode
                                      ? 'إيقاف المحادثة الصوتية'
                                      : 'بدء المحادثة الصوتية',
                                  onPressed: locked && !voiceMode
                                      ? null
                                      : toggleVoiceMode,
                                  icon: Icon(
                                    voiceMode
                                        ? Icons.headset_mic
                                        : Icons.headset_mic_outlined,
                                    color: voiceMode ? colors.primary : null,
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
                  : MarkdownView(turn.text, artifacts: !streaming),
            if (turn.notice case final notice?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  notice,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            if (turn.sources.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('المصادر ونتائج البحث', style: theme.textTheme.labelLarge),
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
                        const SnackBar(content: Text('تعذّر فتح المصدر.')),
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
                  'مراجع الملفات (${turn.fileReferences.length})',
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
                              'رموز الإدخال ${turn.input ?? "—"}  ·  الإخراج ${turn.output ?? "—"}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: muted,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (!user && turn.text.isNotEmpty) ...[
                      if (onSpeak != null)
                        IconButton(
                          tooltip: 'قراءة الرد صوتياً',
                          icon: const Icon(Icons.volume_up_outlined, size: 20),
                          onPressed: onSpeak,
                        ),
                      CopyButton(turn.text, tooltip: 'نسخ الرد'),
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
          'يُحذف المفتاح من هذا الجهاز فقط، ويبقى صالحاً في حسابك لدى الخدمة.',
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
                                key.gateway.name,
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
    title: const Text('مفتاح Brave Search'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'اختياري. اترك الحقل فارغاً لاستخدام محركات البحث التلقائية.',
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
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text.trim()),
        child: const Text('حفظ'),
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
