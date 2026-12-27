import 'dart:async';
import 'dart:convert';

import 'advanced_models.dart';
import 'assistant_models.dart';
import 'assistant_settings.dart';
import 'mcp.dart';
import 'model_routing.dart';
import 'telemetry.dart';
import 'prompt_library.dart';
import 'ocr.dart';

import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'localization.dart';
import 'account.dart';
import 'brand.dart';
import 'chat.dart';
import 'context_compaction.dart';
import 'chat_search.dart';
import 'conversation_export.dart';
import 'library_page.dart';
import 'workspace_library.dart';
import 'usage_dashboard.dart';
import 'backup_page.dart';
import 'backup_store.dart';
import 'scheduled_tasks.dart';
import 'scheduled_tasks_page.dart';
import 'model_comparison.dart';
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
import 'productivity_ui.dart';
import 'web_tools.dart';
import 'workspace.dart';
import 'workspace_ui.dart';
import 'voice.dart';
import 'voice_screen.dart';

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
    this.assistantConfig = const AssistantConfig(),
    this.saveAssistantConfig,
  });

  /// The saved keys. The chat uses the active one.
  final Keyring keys;

  /// Saves a changed keyring. The app then rebuilds this screen with it.
  final Future<void> Function(Keyring) saveKeys;
  final http.Client client;
  final Future<History> history;
  final AssistantConfig assistantConfig;
  final Future<void> Function(AssistantConfig)? saveAssistantConfig;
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
  final scroller = ScrollController(keepScrollOffset: false);
  final matchedSliver = GlobalKey();
  int? focusIndex;
  final checkedBudgets = <String, DateTime>{};

  final scaffoldKey = GlobalKey<ScaffoldState>();
  final picker = ImagePicker();
  Timer? scheduleTimer;
  late final ScheduledRunner scheduleRunner = ScheduledRunner(
    () async => ScheduledTaskStore((await widget.history).db),
    widget.client,
    () => ring,
    (task, success) {
      if (!mounted) return;
      final message = task.target == null
          ? '${context.l10n.aScheduledTaskIsDue} ${task.title}'
          : context.tr(
              success
                  ? appSource.theScheduledReportIsReady
                  : appSource.couldNotGenerateTheScheduledReport,
            );
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    },
    onUsage: (target, reply) =>
        unawaited(recordUsage(target.keyId, target.model, reply)),
  );
  VoiceService? voice;
  VoiceService get speech =>
      voice ??= VoiceService(onText: receiveSpeech, onError: speechError);
  bool listening = false, speaking = false, voiceMode = false;
  bool voiceScreenOpen = false;
  int listenGeneration = 0;
  String get voiceLanguage => context.preferences.dictationLanguage;
  String voicePrefix = '';
  int playbackGeneration = 0;
  SpeechStreamBuffer? liveSpeech;
  final speechQueue = <String>[];
  Future<void>? speechDrain;
  bool voiceInterrupted = false;
  bool resumeAfterInterrupt = false;

  List<Thread> threads = [];
  List<ChatProject> projects = [];
  int? projectId;
  AssistantProfile? activeAssistant;
  bool onHome = true, temporary = false;
  int conversationGeneration = 0;
  final privateRevisions = <(int, int), List<ArtifactRevision>>{};
  String? temporaryGatewayBase;
  ChatProject? get activeProject =>
      projects.where((project) => project.id == projectId).firstOrNull;
  List<Turn> turns = [];
  ContextCompaction contextCompaction = ContextCompaction();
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
    WebMode.auto => appSource.autoWeb,
    WebMode.always => appSource.alwaysSearch,
    WebMode.research => appSource.deepResearch,
    WebMode.off => appSource.webOff,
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
  bool extractingText = false;

  bool get locked => working || loading;
  bool get awaitingReply => turns.isNotEmpty && turns.last.role == 'user';
  bool get imaging => isImageModel(model);
  bool get canEditImage => supportsImageEdit(model);
  Keyring get ring => widget.keys;
  ApiKey get key => ring.active!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    restore();
    loadModels();
    scheduleTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(checkSchedules());
      unawaited(checkBudgets());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkSchedules(refreshNotifications: true);
    });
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
    scheduleTimer?.cancel();
    scheduleRunner.dispose();
    voice?.dispose();
    stopReply();
    draft.dispose();
    scroller.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    scheduleRunner.foreground = state == AppLifecycleState.resumed;
    if (scheduleRunner.foreground) checkSchedules(refreshNotifications: true);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      endVoiceMode();
    }
  }

  String voiceError(Object error) =>
      error is PlatformException && error.message != null
      ? VoiceService.errorMessage(error.message)
      : appSource.voiceServiceIsUnavailableOnThisDevice;

  Future<void> showVoiceSetupHelp() =>
      showVoiceSettings(context, failedLanguage: voiceSetupLanguage);

  void receiveSpeech(String text, bool complete) {
    if (!mounted || !listening) return;
    if (voiceMode) {
      if (!complete) return;
      final prompt = text.trim();
      setState(() {
        listening = false;
        if (prompt.isEmpty) voiceMode = false;
      });
      if (prompt.isNotEmpty) unawaited(send(spokenPrompt: prompt));
      return;
    }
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
    if (complete) setState(() => listening = false);
  }

  void speechError(String message) {
    if (!mounted) return;
    setState(() {
      listening = false;
      voiceMode = false;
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
    final generation = ++listenGeneration;
    if (!voiceMode) voicePrefix = draft.text.trim();
    setState(() {
      listening = true;
      error = null;
    });
    try {
      if (!await speech.listen(voiceLanguage) &&
          mounted &&
          generation == listenGeneration &&
          listening) {
        setState(() {
          listening = false;
          voiceMode = false;
        });
      }
    } catch (e) {
      if (mounted && generation == listenGeneration) speechError(voiceError(e));
    }
  }

  void endVoiceMode() {
    if (!mounted || (!voiceMode && !listening && !speaking)) return;
    listenGeneration++;
    cancelLiveSpeech();
    resumeAfterInterrupt = false;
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

  Future<void> openVoiceScreen() async {
    if (locked || awaitingReply || imaging || voiceScreenOpen) return;
    final generation = conversationGeneration;
    if (model.isEmpty) await selectModel();
    if (!mounted ||
        generation != conversationGeneration ||
        locked ||
        model.isEmpty ||
        imaging ||
        voiceScreenOpen) {
      return;
    }
    endVoiceMode();
    FocusScope.of(context).unfocus();
    setState(() {
      voiceScreenOpen = true;
      error = null;
    });
  }

  Future<void> startVoiceConversation() async {
    if (!voiceScreenOpen || locked || listening || speaking) return;
    setState(() => voiceMode = true);
    if (awaitingReply) {
      await send();
    } else {
      await dictate();
    }
  }

  void closeVoiceScreen() {
    endVoiceMode();
    setState(() => voiceScreenOpen = false);
    scrollDown();
  }

  void cancelLiveSpeech() {
    playbackGeneration++;
    liveSpeech = null;
    speechQueue.clear();
    speechDrain = null;
  }

  void queueLiveSpeech(String text, {bool complete = false}) {
    if (!voiceMode || liveSpeech == null) return;
    if (text.isEmpty && !complete) speechQueue.clear();
    speechQueue.addAll(liveSpeech!.update(text, complete: complete));
    if (speechQueue.isNotEmpty && speechDrain == null) {
      final generation = playbackGeneration;
      speechDrain = drainLiveSpeech(generation);
    }
  }

  Future<void> drainLiveSpeech(int generation) async {
    // Defer so the caller can retain the future before any callbacks finish.
    await Future<void>.value();
    if (!mounted || generation != playbackGeneration) return;
    setState(() => speaking = true);
    final preference = context.preferences.readingLanguage;
    try {
      while (mounted &&
          voiceMode &&
          generation == playbackGeneration &&
          speechQueue.isNotEmpty) {
        final message = speechQueue.removeAt(0);
        final language = preference == 'auto'
            ? (RegExp(r'[\u0600-\u06ff]').hasMatch(message) ? 'ar' : 'en-US')
            : preference;
        try {
          if (!await speech.speak(message, language)) {
            if (generation == playbackGeneration) speechQueue.clear();
            break;
          }
        } catch (e) {
          if (mounted && generation == playbackGeneration) {
            setState(() {
              error = voiceError(e);
              voiceMode = false;
              if (e is PlatformException &&
                  const {
                    'language',
                    'language_missing',
                    'language_unsupported',
                    'tts_unavailable',
                  }.contains(e.code)) {
                voiceSetupLanguage = language;
              }
            });
            speechQueue.clear();
          }
          break;
        }
      }
    } finally {
      if (mounted && generation == playbackGeneration) {
        speechDrain = null;
        setState(() => speaking = false);
      }
    }
  }

  Future<void> interruptVoice() async {
    if (!voiceMode || resumeAfterInterrupt) return;
    final session = conversationGeneration;
    final pending = working;
    voiceInterrupted = pending;
    resumeAfterInterrupt = pending;
    cancelLiveSpeech();
    final abort = replyAbort;
    if (pending && abort != null && !abort.isCompleted) abort.complete();
    await speech.stopSpeaking();
    if (!mounted || session != conversationGeneration) return;
    setState(() => speaking = false);
    if (!pending && voiceMode && !locked && !awaitingReply) await dictate();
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
        ? context.l10n.contentIsReady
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
        setState(() {
          speaking = false;
          if (resume && !finished) voiceMode = false;
        });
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
      if (!mounted) return;
      setState(() {
        threads = items;
        projects = savedProjects;
        loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          storageFailed = true;
          error = appSource.couldNotOpenConversationHistoryOnThis;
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
            throw ChatError(
              appSource.thisKeyIsAlreadySavedAs((same.name).toString()),
            );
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
        if (mounted) {
          setState(() => error = appSource.couldNotSaveGatewaySettings);
        }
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
    privateRevisions.clear();
    onHome = home;
    temporary = privateChat;
    temporaryGatewayBase = null;
    current = null;
    activeAssistant = null;
    projectId = project;
    turns = [];
    contextCompaction = ContextCompaction();
    focusIndex = null;
    attachment = null;
    unsavedReply = null;
    streamedText = '';
    replyStatus = null;
    replyAbort = null;
    voicePrefix = '';
    draft.clear();
    error = home && storageFailed
        ? appSource.couldNotOpenConversationHistoryOnThis
        : null;
    model = key.model.isNotEmpty ? key.model : preferredModel(models);
  }

  void showHome() {
    closeDrawer();
    if (locked || unsavedReply != null) return;
    endVoiceMode();
    setState(() => resetConversation(home: true));
  }

  void startChat({
    int? project,
    bool privateChat = false,
    AssistantProfile? assistant,
  }) {
    closeDrawer();
    if (locked || unsavedReply != null || (storageFailed && !privateChat)) {
      return;
    }
    endVoiceMode();
    setState(() {
      resetConversation(
        home: false,
        privateChat: privateChat,
        project: project,
      );
      activeAssistant = assistant;
      if (assistant != null && models.contains(assistant.model)) {
        model = assistant.model;
      }
    });
    if (assistant != null && !privateChat) Telemetry.event('assistant_started');
  }

  Future<void> openThread(Thread thread, {int? turnId}) async {
    closeDrawer();
    if (locked || unsavedReply != null) return;
    endVoiceMode();
    setState(() => loading = true);
    try {
      final store = await widget.history;
      final items = await store.turns(thread.id);
      final summary = await store
          .conversationSummary(thread.id)
          .catchError((Object _) => null);
      if (!mounted) return;
      setState(() {
        resetConversation(home: false, project: thread.projectId);
        current = thread;
        activeAssistant = thread.assistant;
        turns = items;
        contextCompaction = ContextCompaction(summary);
        final matched = turnId == null
            ? -1
            : items.indexWhere((turn) => turn.id == turnId);
        focusIndex = matched < 0 ? null : matched;
        model = thread.model;
      });
      await follow(thread);
      if (focusIndex == null) scrollDown();
    } catch (_) {
      if (mounted) {
        setState(() => error = appSource.couldNotReadTheConversation);
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> previewOcr(Attachment file) async {
    final text = utf8.decode(file.bytes, allowMalformed: true);
    final generation = conversationGeneration;
    final use = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.extractedText),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (text.contains('[…]') || text.contains('[illegible]')) ...[
                  Text(
                    dialog.tr(
                      appSource.unreadableMarkersIndicatePartsThatCouldNot,
                    ),
                    style: Theme.of(dialog).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                ],
                SelectableText(text),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (dialog.mounted) Navigator.pop(dialog);
            },
            child: Text(dialog.l10n.copy),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.l10n.close),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.use),
          ),
        ],
      ),
    );
    if (use != true ||
        !mounted ||
        locked ||
        conversationGeneration != generation ||
        attachment != file) {
      return;
    }
    final combined = draft.text.trim().isEmpty
        ? text
        : '${draft.text}\n\n$text';
    draft.value = TextEditingValue(
      text: combined,
      selection: TextSelection.collapsed(offset: combined.length),
    );
  }

  Future<void> extractAttachmentText() async {
    final file = attachment;
    if (locked || file == null || (!file.isImage && !file.isPdf) || imaging) {
      return;
    }
    if (model.isEmpty) {
      await selectModel();
      if (!mounted ||
          model.isEmpty ||
          imaging ||
          attachment != file ||
          locked) {
        return;
      }
    }
    endVoiceMode();
    final abort = Completer<void>();
    setState(() {
      working = true;
      extractingText = true;
      replyAbort = abort;
      error = null;
      replyStatus = appSource.extractingTextOcr;
    });
    try {
      final text = await api.ocr(
        model,
        file,
        abort: abort.future,
        onStatus: (status) {
          if (mounted && !abort.isCompleted) {
            setState(() => replyStatus = status);
          }
        },
      );
      if (!mounted || abort.isCompleted) return;
      setState(() => attachment = text);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.textExtractedAndAttached)),
      );
    } on http.RequestAbortedException {
      // Keep the original file when OCR is cancelled.
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : appSource.couldNotExtractTextChooseAVision,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          working = false;
          extractingText = false;
          replyAbort = null;
          replyStatus = null;
        });
      }
    }
  }

  Future<void> attach() async {
    final generation = conversationGeneration;
    final file = imaging
        ? false
        : await showModalBottomSheet<bool>(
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
                      title: Text(context.l10n.photoFromGallery),
                      onTap: () => Navigator.pop(context, false),
                    ),
                    ListTile(
                      leading: const Icon(Icons.attach_file_rounded),
                      title: Text(context.l10n.file),
                      subtitle: Text(context.l10n.pdfWordExcelCsvTextOrImage),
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
        if (imaging) {
          useImageReference(picked);
        } else {
          setState(() {
            attachment = picked;
            error = null;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : file
              ? appSource.couldNotOpenTheFileOnThis
              : appSource.couldNotOpenTheImageOnThis,
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  void useImageReference(Attachment file) {
    setState(() {
      if (!isImageReference(file)) {
        error = appSource.chooseAPngJpegOrWebpImage;
        return;
      }
      attachment = file;
      error = null;
    });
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
      throw ChatError(appSource.chooseAnImageOf5MbOr);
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
      assistant: activeAssistant,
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
    if (!mounted) return;
    setState(() {
      projects = updatedProjects;
      threads = updatedThreads;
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
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.delete),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> deleteConversation(Thread thread) async {
    closeDrawer();
    if (locked ||
        !await confirmDeletion(
          title: appSource.deleteConversation,
          message: appSource.andItsAttachmentsAndSavedRepliesWill(
            (thread.title).toString(),
          ),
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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.couldNotDeleteTheConversationTryAgain),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<bool> deleteAllConversations() async {
    if (locked ||
        !await confirmDeletion(
          title: appSource.deleteAllConversations2,
          message: appSource.allGeneralAndProjectConversationsRepliesAnd,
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
        SnackBar(content: Text(context.l10n.allConversationsDeleted)),
      );
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.couldNotDeleteConversationHistory),
          ),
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

  Future<void> openPromptLibrary({bool insert = false}) async {
    if (locked) return;
    endVoiceMode();
    final generation = conversationGeneration;
    try {
      final store = await widget.history;
      if (!mounted) return;
      final text = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => PromptLibraryPage(store, canInsert: insert),
        ),
      );
      if (text != null &&
          mounted &&
          generation == conversationGeneration &&
          !locked) {
        final old = draft.text;
        final next = old.isEmpty ? text : '$old\n$text';
        draft.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = appSource.couldNotSaveOrLoadTemplates);
      }
    }
  }

  ArtifactRevisionStore? revisionStore(int turn, int block) {
    final chat = current?.id;
    final generation = conversationGeneration;
    if (chat == null && !temporary) return null;
    final private = temporary;
    void checkSession() {
      if (!mounted || generation != conversationGeneration) {
        throw ChatError(appSource.theConversationWasClosed);
      }
    }

    return ArtifactRevisionStore(
      () async {
        checkSession();
        if (private) return [...?privateRevisions[(turn, block)]];
        return (await widget.history).artifactVersions(chat!, turn, block);
      },
      (code) async {
        checkSession();
        if (private) {
          final list = privateRevisions.putIfAbsent((turn, block), () => []);
          final revision = ArtifactRevision(
            (list.lastOrNull?.number ?? 1) + 1,
            code,
            DateTime.now().microsecondsSinceEpoch,
          );
          list.add(revision);
          return revision;
        }
        return (await widget.history).saveArtifactVersion(
          chat!,
          turn,
          block,
          code,
        );
      },
    );
  }

  Future<void> openAssistantSettings() async {
    if (locked || widget.saveAssistantConfig == null) return;
    endVoiceMode();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AssistantSettingsPage(
          config: widget.assistantConfig,
          save: widget.saveAssistantConfig!,
          client: widget.client,
          models: models,
        ),
      ),
    );
  }

  Future<void> branchAt(
    int index, {
    bool edit = false,
    bool regenerate = false,
  }) async {
    if (locked ||
        temporary ||
        unsavedReply != null ||
        current == null ||
        index >= turns.length) {
      return;
    }
    final source = current!;
    final original = turns[index];
    final count = edit || regenerate ? index : index + 1;
    final prefix = turns.take(count).toList();
    if (regenerate && prefix.lastOrNull?.role != 'user') return;
    if (!edit) {
      final generation = conversationGeneration;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            dialog.tr(
              regenerate
                  ? appSource.regenerateReply
                  : appSource.branchFromHere2,
            ),
          ),
          content: Text(
            dialog.tr(
              regenerate
                  ? appSource.startANewBranchBeforeThisReply
                  : appSource.continueInASeparateChatContainingThe,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(dialog.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                dialog.tr(
                  regenerate ? appSource.regenerate : appSource.createBranch,
                ),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          locked ||
          unsavedReply != null ||
          generation != conversationGeneration ||
          current?.id != source.id) {
        return;
      }
    }
    endVoiceMode();
    setState(() => loading = true);
    try {
      final store = await widget.history;
      final fork = await store.branch(source, count);
      final summary = await store
          .conversationSummary(fork.id)
          .catchError((Object _) => null);
      if (!mounted) return;
      setState(() {
        resetConversation(home: false, project: fork.projectId);
        current = fork;
        activeAssistant = fork.assistant;
        model = fork.model;
        turns = prefix;
        contextCompaction = ContextCompaction(summary);
        threads = [fork, ...threads];
        if (edit) {
          draft.text = original.text;
          attachment = original.attachment;
        }
        loading = false;
      });
      Telemetry.event('chat_branched');
      scrollDown();
      if (regenerate) await send();
    } catch (_) {
      if (mounted) {
        setState(() => error = appSource.couldNotCreateConversationBranch);
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<bool> approveMcp(McpServer server, String tool, Json args) async {
    if (!mounted || replyAbort?.isCompleted == true) return false;
    final encoded = const JsonEncoder.withIndent('  ').convert(args);
    // Keep gateway credentials and server tokens out of tool-call arguments.
    if (ring.keys.any(
          (item) => item.secret.isNotEmpty && encoded.contains(item.secret),
        ) ||
        widget.assistantConfig.servers.any(
          (item) => item.bearer.isNotEmpty && encoded.contains(item.bearer),
        )) {
      return false;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.allowMcpToolCall),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${server.name} · ${server.endpoint?.host ?? ""}'),
                Text(tool, style: Theme.of(dialog).textTheme.titleMedium),
                Text(dialog.l10n.theFollowingDataWillBeSentTo),
                SelectableText(encoded),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.allow),
          ),
        ],
      ),
    );
    final allowed =
        approved == true && mounted && replyAbort?.isCompleted != true;
    if (allowed) Telemetry.event('mcp_tool_used');
    return allowed;
  }

  Future<ChatSearchHit?> openChatSearch(BuildContext page) async {
    try {
      final store = await widget.history;
      if (!page.mounted) return null;
      return await Navigator.push<ChatSearchHit>(
        page,
        MaterialPageRoute(
          builder: (screen) => ChatSearchPage(
            store,
            projects: projects,
            onFavorite: (hit) => saveFavorite(
              screen,
              WorkspaceLibrary(store.db),
              title: hit.thread.title,
              body: hit.excerpt,
              threadId: hit.thread.id,
              turnId: hit.turnId,
            ),
          ),
        ),
      );
    } catch (_) {
      if (page.mounted) {
        ScaffoldMessenger.of(
          page,
        ).showSnackBar(SnackBar(content: Text(page.l10n.couldNotSearchChats)));
      }
      return null;
    }
  }

  Future<void> openComparison() async {
    closeDrawer();
    if (locked) return;
    endVoiceMode();
    final store = await widget.history.then<History?>(
      (store) => store,
      onError: (Object _) => null,
    );
    if (!mounted) return;
    WorkspaceLibrary? library;
    try {
      if (store != null) library = WorkspaceLibrary(store.db);
    } catch (_) {
      // Comparisons can run without a local database.
    }
    final thread = await Navigator.push<Thread>(
      context,
      MaterialPageRoute(
        builder: (_) => ModelComparisonPage(
          keys: ring,
          client: widget.client,
          library: library,
          onContinue: store == null || library == null
              ? null
              : (question, reply, target) => store.continueComparison(
                  question,
                  reply,
                  target.keyId,
                  target.model,
                ),
          onUsage: (target, reply) =>
              unawaited(recordUsage(target.keyId, target.model, reply)),
        ),
      ),
    );
    if (thread != null && mounted) {
      await refreshWorkspace();
      await openThread(thread);
    }
  }

  Future<void> openFavorites() async {
    closeDrawer();
    if (locked || storageFailed || unsavedReply != null) return;
    endVoiceMode();
    try {
      final store = await widget.history;
      if (!mounted) return;
      final item = await Navigator.push<LibraryItem>(
        context,
        MaterialPageRoute(
          builder: (_) => FavoritesPage(WorkspaceLibrary(store.db)),
        ),
      );
      if (item?.threadId == null || !mounted) return;
      final thread = (await store.threads())
          .where((thread) => thread.id == item!.threadId)
          .firstOrNull;
      if (thread != null && mounted) {
        await openThread(thread, turnId: item!.turnId);
      }
    } catch (_) {
      if (mounted) setState(() => error = appSource.couldNotOpenFavorites);
    }
  }

  Future<void> bookmarkTurn(int index) async {
    final thread = current;
    if (thread == null || temporary) return;
    try {
      final store = await widget.history;
      final turn = turns[index];
      final id =
          turn.id ??
          (await store.db.query(
                'turns',
                columns: ['id'],
                where: 'chat = ?',
                whereArgs: [thread.id],
                orderBy: 'id',
                limit: 1,
                offset: index,
              )).firstOrNull?['id']
              as int?;
      if (id == null || !mounted || current?.id != thread.id) return;
      await saveFavorite(
        context,
        WorkspaceLibrary(store.db),
        title: thread.title,
        body: turn.text.isNotEmpty
            ? turn.text
            : turn.attachment?.name ?? context.l10n.file,
        threadId: thread.id,
        turnId: id,
      );
    } catch (_) {
      if (mounted) setState(() => error = appSource.couldNotSaveTheItem);
    }
  }

  Future<void> exportCurrent() => showConversationExport(
    context,
    current?.title ?? context.l10n.temporaryChat,
    [
      for (final turn in turns)
        (
          label: context.tr(
            turn.role == 'user' ? appSource.you : appSource.assistant,
          ),
          turn: turn,
        ),
    ],
  );

  Future<void> openUsageDashboard() async {
    closeDrawer();
    try {
      final store = await widget.history;
      if (!mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => UsageDashboard(
            ledger: UsageLedger(store.db),
            ring: ring,
            client: widget.client,
          ),
        ),
      );
      if (mounted) {
        checkedBudgets.clear();
        unawaited(checkBudgets());
      }
    } catch (_) {
      if (mounted) setState(() => error = appSource.couldNotLoadUsageData);
    }
  }

  Future<void> recordUsage(String keyId, String usedModel, Turn reply) async {
    try {
      final ledger = UsageLedger((await widget.history).db);
      await ledger.record(keyId, usedModel, reply);
      if (mounted) unawaited(checkBudgets(keyId: keyId));
    } catch (_) {
      // A usage statistic must not prevent saving the reply.
    }
  }

  Future<void> checkBudgets({String? keyId}) async {
    if (!mounted || storageFailed || !scheduleRunner.foreground) return;
    try {
      final ledger = UsageLedger((await widget.history).db);
      final budgets = await ledger.budgets();
      for (final entry in budgets.entries) {
        if (!mounted) break;
        if (keyId != null && keyId != entry.key) continue;
        final selected = ring.byId(entry.key);
        if (selected == null || !selected.gateway.supportsUsage) continue;
        final now = DateTime.now();
        final previous = checkedBudgets[selected.id];
        if (previous != null &&
            now.difference(previous) < const Duration(minutes: 5)) {
          continue;
        }
        checkedBudgets[selected.id] = now;
        try {
          final cost = dailyGatewayCost(
            await Mwapi(
              widget.client,
              selected.secret,
              gateway: selected.gateway,
            ).usage(),
          );
          if (cost != null &&
              mounted &&
              await ledger.claimAlert(selected.id, cost) &&
              mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '${context.l10n.aKeyReachedItsDailyBudget} ${selected.name} · ${cost.toStringAsFixed(2)} USD',
                ),
              ),
            );
          }
        } catch (_) {
          // The next check can retry a temporarily unavailable gateway.
        }
      }
    } catch (_) {
      // Storage can be unavailable on a temporary-only session.
    }
  }

  Future<void> checkSchedules({bool refreshNotifications = false}) async {
    if (!mounted || storageFailed) return;
    try {
      final store = ScheduledTaskStore((await widget.history).db);
      if (!mounted) return;
      await scheduleRunner.check();
      if (!refreshNotifications || !mounted) return;
      final strings = context.l10n;
      for (final task in await store.list()) {
        await TaskNotifications.schedule(
          task,
          strings.appTitle,
          strings.aScheduledTaskIsDueOpenThe,
        );
      }
    } catch (_) {
      // Settings and the task list expose failures when the user manages tasks.
    }
  }

  Future<void> openScheduledTasks() async {
    closeDrawer();
    if (locked || storageFailed) return;
    endVoiceMode();
    final store = ScheduledTaskStore((await widget.history).db);
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ScheduledTasksPage(
          store: store,
          runner: scheduleRunner,
          keys: ring,
          client: widget.client,
        ),
      ),
    );
  }

  Future<void> openBackup() async {
    if (locked || storageFailed || unsavedReply != null) return;
    final store = BackupStore((await widget.history).db);
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => BackupPage(
          store: store,
          client: widget.client,
          onRestored: () async {
            if (!mounted) return;
            setState(() => resetConversation(home: true));
            await refreshWorkspace();
          },
        ),
      ),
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
          openPrompts: openPromptLibrary,
          openBackup: openBackup,
          openAssistantSettings: openAssistantSettings,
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
              title: Text(context.l10n.generalConversations),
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
      if (mounted) {
        setState(() => error = appSource.couldNotMoveTheConversation);
      }
    }
  }

  Future<ChatContext> replyContext({
    McpToolSet? mcp,
    void Function()? onToolExecution,
  }) async {
    if (temporary && activeProject == null) {
      return ChatContext(
        artifacts: true,
        temporary: true,
        productivity: true,
        assistant: activeAssistant,
        onToolExecution: onToolExecution,
      );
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
      productivity: true,
      assistant: activeAssistant,
      mcp: mcp,
      onToolExecution: onToolExecution,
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
                  appSource.automaticSearch,
                  appSource.searchesWhenCurrentInformationIsNeededSearch,
                ),
                (
                  WebMode.always,
                  appSource.alwaysSearchMode,
                  appSource.searchOnEveryMessageQuestionTermsMay,
                ),
                (
                  WebMode.research,
                  appSource.deepResearch2,
                  appSource.plansSeveralTopicsSearchesAndReadsSources,
                ),
                (
                  WebMode.off,
                  appSource.turnWebOff,
                  appSource.answerWithoutWebSearchOrBrowsingTools,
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
                  title: Text(context.l10n.searchEngine),
                  subtitle: Text(
                    context.tr(
                      (widget.braveKey ?? '').isEmpty
                          ? appSource.automaticDuckduckgoAndBing
                          : appSource.braveSearchApi,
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
        if (mounted) {
          setState(() => error = appSource.couldNotSaveSearchSettings);
        }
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
      setState(() => error = appSource.searchKeyContainsInvalidCharacters);
      return;
    }
    try {
      await widget.saveBraveKey?.call(value.isEmpty ? null : value);
    } catch (_) {
      if (mounted) setState(() => error = appSource.couldNotSaveTheSearchKey);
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
            title: Text(context.l10n.continueWithAnotherGateway),
            content: Text(
              context.l10n.theCurrentConversationContextWillBeSent(
                (key.gateway.name).toString(),
                (key.gateway.baseUrl).toString(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(context.l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.l10n.continueLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<Turn> routedReply(Completer<void> abort, bool streaming) async {
    final compaction = contextCompaction;
    final previousSummary = compaction.summary;
    final thread = temporary ? null : current;
    McpToolSet? tools;
    var toolStarted = false;
    var emitted = false;
    try {
      final available = widget.assistantConfig.servers
          .where((server) => server.enabled)
          .toList();
      if (!temporary && activeAssistant?.mcp != false && available.isNotEmpty) {
        tools = McpToolSet(approveMcp);
        if (mounted) {
          setState(() => replyStatus = appSource.discoveringMcpTools);
        }
        await tools.connect(widget.client, available, abort: abort.future);
        if (mounted && tools.failures.isNotEmpty) {
          setState(
            () => replyStatus = appSource.someMcpServersCouldNotBeReached,
          );
        }
      }
      final replySettings = await replyContext(
        mcp: tools,
        onToolExecution: () => toolStarted = true,
      );
      final candidates = routeModels(
        model,
        models,
        turns,
        smart: widget.assistantConfig.smartRouting,
        fixed: activeAssistant?.model == model,
        research: webMode == WebMode.research,
      );
      final selected = model;
      final result = await tryModelRoutes(
        candidates,
        (candidate) async {
          if (abort.isCompleted || voiceInterrupted) {
            throw http.RequestAbortedException();
          }
          if (mounted && model != candidate) setState(() => model = candidate);
          return api.reply(
            candidate,
            turns,
            webMode: webMode,
            context: replySettings,
            compaction: compaction,
            streaming: streaming,
            abort: abort.future,
            onText: (text) {
              if (text.isNotEmpty) emitted = true;
              if (mounted && !abort.isCompleted) {
                setState(() => streamedText = text);
                scrollDown();
                queueLiveSpeech(text);
              }
            },
            onStatus: (status) {
              if (mounted && !abort.isCompleted) {
                setState(() => replyStatus = status);
              }
            },
          );
        },
        canRetry: () =>
            !abort.isCompleted && !voiceInterrupted && !emitted && !toolStarted,
        onFallback: () {
          if (!temporary) Telemetry.event('model_fallback');
          if (mounted) {
            setState(
              () => replyStatus = appSource.switchingToAnAlternativeModel,
            );
          }
        },
      );
      final notices = [
        if (result.notice != null) result.notice!,
        if (selected != model) appSource.modelUsed((model).toString()),
        if (tools?.failures.isNotEmpty == true)
          appSource.someMcpServersCouldNotBeReached,
      ];
      if (notices.isEmpty) return result;
      return Turn(
        result.role,
        result.text,
        attachment: result.attachment,
        input: result.input,
        output: result.output,
        sources: result.sources,
        fileReferences: result.fileReferences,
        notice: notices.join('\n'),
        generatedFiles: result.generatedFiles,
        codeRuns: result.codeRuns,
      );
    } finally {
      final summary = compaction.summary;
      if (thread != null &&
          summary != null &&
          summary != previousSummary &&
          identical(contextCompaction, compaction)) {
        try {
          await (await widget.history).saveConversationSummary(
            thread.id,
            summary,
          );
        } catch (_) {
          // The current session still has the summary if the cache write fails.
        }
      }
      if (tools != null) await tools.close();
    }
  }

  Future<void> send({bool streaming = true, String? spokenPrompt}) async {
    if (onHome || locked || (storageFailed && !temporary)) return;
    final generation = conversationGeneration;
    if (!awaitingReply &&
        (spokenPrompt ?? draft.text).trim().isEmpty &&
        (spokenPrompt != null || attachment == null)) {
      return;
    }
    if (model.isEmpty) {
      await selectModel();
      if (!mounted || generation != conversationGeneration || model.isEmpty) {
        return;
      }
    }
    if (imaging && unsavedReply == null) {
      final prompt = awaitingReply ? turns.last.text : draft.text;
      final reference = awaitingReply ? turns.last.attachment : attachment;
      final String? problem;
      if (prompt.trim().isEmpty) {
        problem = appSource.describeTheImageOrEdit;
      } else if (reference != null && !canEditImage) {
        problem = appSource.chooseAGptImageModelToEdit;
      } else if (reference != null && !isImageReference(reference)) {
        problem = appSource.chooseAPngJpegOrWebpImage;
      } else {
        problem = null;
      }
      if (problem != null) {
        setState(() => error = problem);
        return;
      }
    }
    if (unsavedReply == null && !await confirmGatewayChange()) {
      if (mounted && voiceMode) setState(() => voiceMode = false);
      return;
    }
    if (!mounted || locked || generation != conversationGeneration || onHome) {
      return;
    }
    Turn? completedReply;
    if (!temporary) Telemetry.event('chat_sent');
    cancelLiveSpeech();
    voiceInterrupted = false;
    resumeAfterInterrupt = false;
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
      if (!awaitingReply && spokenPrompt != null) {
        await append(Turn('user', spokenPrompt));
        if (!mounted) return;
      } else if (!awaitingReply) {
        final file = attachment;
        if (!imaging &&
            file != null &&
            (file.isImage || file.isPdf) &&
            ocrRequest.hasMatch(draft.text)) {
          final abort = Completer<void>();
          setState(() {
            replyAbort = abort;
            replyStatus = appSource.extractingTextOcr;
          });
          final transcript = await api.ocr(
            model,
            file,
            abort: abort.future,
            onStatus: (status) {
              if (mounted && !abort.isCompleted) {
                setState(() => replyStatus = status);
              }
            },
          );
          if (!mounted) return;
          if (abort.isCompleted) throw http.RequestAbortedException();
          setState(() => attachment = transcript);
        }
        await append(Turn('user', draft.text.trim(), attachment: attachment));
        if (!mounted) return;
        setState(() {
          draft.clear();
          attachment = null;
        });
      }
      if (voiceInterrupted) throw http.RequestAbortedException();
      if (voiceMode && !imaging) liveSpeech = SpeechStreamBuffer();
      final Turn reply;
      if (unsavedReply != null) {
        reply = unsavedReply!;
      } else if (imaging) {
        final abort = Completer<void>();
        setState(() => replyAbort = abort);
        final prompt = turns.last;
        reply = await api.image(
          model,
          prompt.text,
          reference: prompt.attachment,
          abort: abort.future,
        );
        if (abort.isCompleted) throw http.RequestAbortedException();
      } else {
        final abort = Completer<void>();
        setState(() => replyAbort = abort);
        reply = await routedReply(abort, streaming);
      }
      if (!mounted) return;
      if (voiceInterrupted) throw http.RequestAbortedException();
      setState(() {
        streamedText = '';
        replyAbort = null;
      });
      unsavedReply = reply;
      await append(reply);
      unsavedReply = null;
      completedReply = reply;
      if (!temporary) {
        Telemetry.event('chat_completed');
        unawaited(recordUsage(key.id, model, completedReply));
      }
    } on http.RequestAbortedException {
      if (mounted) {
        final partial = streamedText;
        setState(() {
          streamedText = '';
          replyAbort = null;
        });
        if (partial.trim().isEmpty && (!voiceInterrupted || !awaitingReply)) {
          setState(() => error = appSource.replyStoppedYouCanRetryIt);
        } else {
          unsavedReply = Turn(
            'assistant',
            partial,
            notice: voiceInterrupted
                ? appSource.voiceReplyInterrupted
                : appSource.replyStoppedBeforeCompletion,
          );
          try {
            await append(unsavedReply!);
            unsavedReply = null;
          } catch (_) {
            if (mounted) {
              setState(() => error = appSource.couldNotSaveThePartialReply);
            }
          }
        }
      }
    } catch (e) {
      if (!temporary) Telemetry.event('chat_failed');
      if (mounted) {
        setState(
          () => error = e is ChatError
              ? e.message
              : appSource.couldNotCompleteTheOperationTryAgain,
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
    if (!mounted || generation != conversationGeneration) return;
    if (resumeAfterInterrupt) {
      resumeAfterInterrupt = false;
      voiceInterrupted = false;
      await speech.stopSpeaking();
      if (mounted && voiceMode && !locked && !awaitingReply) {
        setState(() => speaking = false);
        await dictate();
      }
    } else if (voiceMode && completedReply != null && liveSpeech != null) {
      final playback = playbackGeneration;
      final text = spokenText(completedReply.text).isEmpty
          ? context.l10n.contentIsReady
          : completedReply.text;
      queueLiveSpeech(text, complete: true);
      await speechDrain;
      if (mounted &&
          generation == conversationGeneration &&
          playback == playbackGeneration &&
          voiceMode &&
          !locked &&
          !awaitingReply) {
        liveSpeech = null;
        await dictate();
      }
    } else if (voiceMode && completedReply != null) {
      unawaited(playVoice(completedReply.text, resume: true));
    } else {
      if (voiceMode) setState(() => voiceMode = false);
      cancelLiveSpeech();
      if (speaking) {
        await speech.stopSpeaking();
        if (mounted) setState(() => speaking = false);
      }
    }
  }

  String? projectName(int? id) =>
      projects.where((project) => project.id == id).firstOrNull?.name;

  Widget messageList(bool busy) {
    final count = turns.length + (streamedText.isEmpty ? 0 : 1);
    Widget bubble(BuildContext context, int index) {
      if (index >= turns.length) {
        return _Bubble(Turn('assistant', streamedText), streaming: true);
      }
      final turn = turns[index];
      final result = _Bubble(
        turn,
        key: ValueKey((conversationGeneration, index)),
        revisionStore: (block) => revisionStore(index, block),
        onSpeak: busy ? null : () => playVoice(turn.text),
        onImageReference: !busy && canEditImage && !awaitingReply
            ? useImageReference
            : null,
        onBranch: busy || temporary ? null : () => branchAt(index),
        onBookmark: busy || temporary ? null : () => bookmarkTurn(index),
        onEdit: busy || temporary || turn.role != 'user'
            ? null
            : () => branchAt(index, edit: true),
        onRegenerate: busy || temporary || turn.role != 'assistant'
            ? null
            : () => branchAt(index, regenerate: true),
      );
      if (index != focusIndex) return result;
      final colors = Theme.of(context).colorScheme;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.tertiaryContainer.withValues(alpha: .6),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.tertiary),
        ),
        child: Padding(padding: const EdgeInsets.all(6), child: result),
      );
    }

    const padding = EdgeInsets.fromLTRB(14, 16, 14, 8);
    if (focusIndex case final focus?) {
      return Padding(
        padding: padding,
        child: CustomScrollView(
          controller: scroller,
          center: matchedSliver,
          slivers: [
            SliverList.builder(
              itemCount: focus,
              itemBuilder: (context, i) => bubble(context, focus - i - 1),
            ),
            SliverList.builder(
              key: matchedSliver,
              itemCount: count - focus,
              itemBuilder: (context, i) => bubble(context, focus + i),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: scroller,
      padding: padding,
      itemCount: count,
      itemBuilder: bubble,
    );
  }

  List<Widget> drawerActions(BuildContext context, {required bool busy}) => [
    ListTile(
      dense: true,
      leading: const Icon(Icons.add_rounded),
      title: Text(context.l10n.newChat),
      onTap: busy || storageFailed ? null : () => startChat(),
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.visibility_off_outlined),
      title: Text(context.l10n.temporaryChatIncognito),
      onTap: busy ? null : () => startChat(privateChat: true),
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.compare_arrows),
      title: Text(context.l10n.compareModels),
      onTap: busy ? null : openComparison,
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.bookmark_outline),
      title: Text(context.l10n.favorites),
      onTap: busy || storageFailed ? null : openFavorites,
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.bar_chart_outlined),
      title: Text(context.l10n.usageAndBudgets),
      onTap: busy || storageFailed ? null : openUsageDashboard,
    ),
    for (final assistant in widget.assistantConfig.assistants)
      ListTile(
        dense: true,
        leading: const Icon(Icons.smart_toy_outlined),
        title: Text(assistant.name),
        onTap: busy ? null : () => startChat(assistant: assistant),
      ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.event_repeat_outlined),
      title: Text(context.l10n.scheduledTasks),
      onTap: busy || storageFailed ? null : openScheduledTasks,
    ),
  ];

  List<Widget> projectItems(BuildContext context, {required bool busy}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.projects,
              style: theme.textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: context.l10n.newProject,
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: busy || storageFailed ? null : () => editProject(null),
          ),
        ],
      ),
      if (projects.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            context.l10n.noProjectsYet,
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
                tooltip: context.l10n.temporaryChatIn(
                  (project.name).toString(),
                ),
                icon: const Icon(Icons.visibility_off_outlined),
                onPressed: busy
                    ? null
                    : () => startChat(project: project.id, privateChat: true),
              ),
              IconButton(
                tooltip: context.l10n.newChatIn((project.name).toString()),
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                onPressed: busy ? null : () => startChat(project: project.id),
              ),
            ],
          ),
        ),
    ];
  }

  Future<void> openHistory() async {
    closeDrawer();
    if (locked || storageFailed || unsavedReply != null) return;
    endVoiceMode();
    var deleting = false;
    final selection = await Navigator.push<({Thread thread, int? turnId})>(
      context,
      MaterialPageRoute(
        builder: (_) => StatefulBuilder(
          builder: (page, refresh) => Scaffold(
            appBar: AppBar(
              title: Text(page.l10n.conversationHistory),
              actions: [
                IconButton(
                  tooltip: page.l10n.chatSearch,
                  icon: const Icon(Icons.search),
                  onPressed: deleting
                      ? null
                      : () async {
                          final hit = await openChatSearch(page);
                          if (hit != null && page.mounted) {
                            Navigator.pop(page, (
                              thread: hit.thread,
                              turnId: hit.turnId,
                            ));
                          }
                        },
                ),
              ],
            ),
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 840),
                  child: threads.isEmpty
                      ? Center(child: Text(page.l10n.noSavedConversationsYet))
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          itemCount: threads.length,
                          itemBuilder: (context, index) {
                            final thread = threads[index];
                            return ListTile(
                              selected: current?.id == thread.id,
                              leading: const Icon(
                                Icons.chat_bubble_outline_rounded,
                              ),
                              title: Text(
                                thread.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: thread.projectId == null
                                  ? null
                                  : Text(
                                      projectName(thread.projectId) ??
                                          page.l10n.project,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                              onTap: deleting
                                  ? null
                                  : () =>
                                        Navigator.pop<
                                          ({Thread thread, int? turnId})
                                        >(page, (thread: thread, turnId: null)),
                              trailing: IconButton(
                                tooltip: page.l10n.deleteNamedItem(
                                  thread.title,
                                ),
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: deleting
                                    ? null
                                    : () async {
                                        refresh(() => deleting = true);
                                        await deleteConversation(thread);
                                        if (page.mounted) {
                                          refresh(() => deleting = false);
                                        }
                                      },
                              ),
                            );
                          },
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (selection != null && mounted) {
      await openThread(selection.thread, turnId: selection.turnId);
    }
  }

  Widget homeContent(BuildContext context, {required bool busy}) {
    final colors = Theme.of(context).colorScheme;
    final buttonStyle = FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 64),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 408),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandLogo(size: 104),
            const SizedBox(height: 28),
            IntrinsicHeight(
              child: Row(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: FilledButton(
                      style: buttonStyle,
                      onPressed: busy || storageFailed
                          ? null
                          : () => startChat(),
                      child: _HomeButtonLabel(
                        icon: Icons.add_rounded,
                        label: context.l10n.newChat,
                      ),
                    ),
                  ),
                  Expanded(
                    child: FilledButton.tonal(
                      style: buttonStyle,
                      onPressed: busy
                          ? null
                          : () => startChat(privateChat: true),
                      child: _HomeButtonLabel(
                        icon: Icons.visibility_off_outlined,
                        label: context.l10n.temporaryChat,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: busy || storageFailed ? null : openHistory,
              icon: const Icon(Icons.history_rounded),
              label: Text(context.l10n.conversationHistory),
            ),
            if (loading) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  context.tr(error!),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.error),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget voiceLanguageMenu() => PopupMenuButton<String>(
    tooltip: context.l10n.speakingLanguage,
    initialValue: voiceLanguage,
    onSelected: (language) => savePreferences(
      context,
      context.preferences.copyWith(dictationLanguage: language),
    ),
    itemBuilder: (_) => [
      PopupMenuItem(value: 'ar-SY', child: Text(context.l10n.arabic)),
      PopupMenuItem(value: 'en-US', child: Text(appSource.english2)),
    ],
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(
        context.tr(
          voiceLanguage == 'ar-SY'
              ? appSource.arabicShort
              : appSource.englishShort,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (voiceScreenOpen) {
      final active = voiceMode || listening || working || speaking;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) closeVoiceScreen();
        },
        child: VoiceConversationScreen(
          temporary: temporary,
          active: active,
          status: resumeAfterInterrupt
              ? appSource.stoppingTheReply
              : speaking
              ? appSource.readingTheReply
              : listening
              ? appSource.listening
              : active
              ? appSource.waitingForReply
              : awaitingReply
              ? appSource.retryReply
              : appSource.tapTheMicrophoneToStart,
          error: error,
          languageMenu: voiceLanguageMenu(),
          onBack: closeVoiceScreen,
          onStart: startVoiceConversation,
          onInterrupt:
              voiceMode &&
                  !resumeAfterInterrupt &&
                  (replyAbort != null || speaking)
              ? interruptVoice
              : null,
          onVoiceSetup: voiceSetupLanguage == null ? null : showVoiceSetupHelp,
        ),
      );
    }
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
        extendBodyBehindAppBar: onHome,
        onDrawerChanged: (open) {
          if (open) endVoiceMode();
        },
        appBar: AppBar(
          titleSpacing: 4,
          shape: onHome
              ? null
              : Border(bottom: BorderSide(color: colors.outlineVariant)),
          title: onHome
              ? null
              : Text(
                  temporary
                      ? (activeProject == null
                            ? context.l10n.temporaryChat
                            : context.l10n.temporaryChatForProject(
                                (activeProject!.name).toString(),
                              ))
                      : current?.title ??
                            activeAssistant?.name ??
                            activeProject?.name ??
                            context.l10n.newChat,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          actions: [
            if (!onHome)
              IconButton(
                tooltip: context.l10n.home,
                icon: const Icon(Icons.home_outlined),
                onPressed: busy ? null : showHome,
              ),
            if (onHome)
              IconButton(
                tooltip: context.l10n.settings,
                icon: const Icon(Icons.settings_outlined),
                onPressed: locked ? null : openSettings,
              )
            else
              PopupMenuButton<VoidCallback>(
                tooltip: context.l10n.more,
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  if (!imaging)
                    PopupMenuItem(
                      enabled: !busy,
                      value: webSettings,
                      child: Text(context.tr(webLabel)),
                    ),
                  PopupMenuItem(
                    enabled: !busy,
                    value: () => openPromptLibrary(insert: true),
                    child: Text(context.l10n.promptLibrary),
                  ),
                  if (widget.assistantConfig.smartRouting && !imaging)
                    PopupMenuItem(
                      enabled: !busy,
                      value: openAssistantSettings,
                      child: Text(context.l10n.smartRouting),
                    ),
                  if (turns.isNotEmpty)
                    PopupMenuItem(
                      enabled: !busy,
                      value: exportCurrent,
                      child: Text(context.l10n.exportConversation),
                    ),
                  if (current != null && projects.isNotEmpty)
                    PopupMenuItem(
                      enabled: !busy,
                      value: moveConversation,
                      child: Text(context.l10n.moveConversationToProject),
                    ),
                  if (activeProject != null)
                    PopupMenuItem(
                      enabled: !busy,
                      value: () => editProject(activeProject),
                      child: Text(context.l10n.projectSettings),
                    ),
                  PopupMenuItem(
                    enabled: !locked,
                    value: openSettings,
                    child: Text(context.l10n.settings),
                  ),
                ],
              ),
          ],
          bottom: onHome
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(50),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      spacing: 8,
                      children: [
                        Flexible(
                          child: _Pill(
                            icon: imaging
                                ? Icons.image_outlined
                                : Icons.auto_awesome_outlined,
                            label: model.isEmpty
                                ? context.l10n.selectModel
                                : model,
                            onPressed: busy ? null : selectModel,
                          ),
                        ),
                        if (current == null &&
                            turns.isEmpty &&
                            (!working || extractingText))
                          IconButton(
                            isSelected: temporary,
                            tooltip: context.tr(
                              temporary
                                  ? appSource.switchToRegularChat
                                  : appSource.switchToTemporaryChat,
                            ),
                            icon: const Icon(Icons.visibility_off_outlined),
                            selectedIcon: const Icon(Icons.visibility_off),
                            onPressed: busy || (temporary && storageFailed)
                                ? null
                                : () => setState(() => temporary = !temporary),
                          ),
                      ],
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
                            context.l10n.conversations,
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
                  children: [
                    ...drawerActions(context, busy: busy),
                    const Divider(height: 20),
                    ...projectItems(context, busy: busy),
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.history_rounded),
                      title: Text(context.l10n.conversationHistory),
                      onTap: busy || storageFailed ? null : openHistory,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              SafeArea(
                top: false,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: AppFooter(),
                ),
              ),
            ],
          ),
        ),
        body: SafeArea(
          top: !onHome,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: onHome
                  ? homeContent(context, busy: busy)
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
                                    context
                                        .l10n
                                        .temporaryChatItIsDiscardedWhenYou,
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
                              '${context.l10n.couldNotLoadModels} ${context.tr(modelError!)}',
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        Expanded(
                          child: loading
                              ? const Center(child: CircularProgressIndicator())
                              : turns.isEmpty
                              ? _Welcome(imaging: imaging)
                              : messageList(busy),
                        ),
                        if (listening || speaking)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  listening ? Icons.mic : Icons.volume_up,
                                  color: colors.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    context.tr(
                                      listening
                                          ? appSource.listening
                                          : appSource.readingTheReply,
                                    ),
                                  ),
                                ),
                                voiceLanguageMenu(),
                                IconButton(
                                  tooltip: context.l10n.stopVoice,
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
                                      context
                                          .l10n
                                          .voiceSetupAndLanguageDownloads,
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
                                          ? context.l10n.generatingImage
                                          : '${context.tr(replyStatus ?? appSource.waitingForReply)}${replyAbort != null ? ' · ${context.l10n.stop}' : ''}')
                                    : unsavedReply != null
                                    ? context.l10n.retrySavingReply
                                    : context.l10n.retryReply,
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
                            label: Text(context.l10n.retryWithoutStreaming),
                          ),
                        if (!awaitingReply &&
                            (!storageFailed || temporary) &&
                            !imaging &&
                            (attachment?.isImage == true ||
                                attachment?.isPdf == true))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                            child: SizedBox(
                              width: double.infinity,
                              child: FilledButton.tonalIcon(
                                onPressed: extractingText
                                    ? (replyAbort?.isCompleted == false
                                          ? stopReply
                                          : null)
                                    : (locked ? null : extractAttachmentText),
                                icon: Icon(
                                  extractingText
                                      ? Icons.stop_circle_outlined
                                      : Icons.document_scanner_outlined,
                                ),
                                label: Text(
                                  extractingText
                                      ? '${context.tr(replyStatus ?? appSource.extractingTextOcr)} · ${context.l10n.stop}'
                                      : context.l10n.extractTextOcr,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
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
                                              tooltip:
                                                  context.l10n.removeAttachment,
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
                                  if (attachment case final file?
                                      when file.name?.endsWith('.ocr.txt') ==
                                          true)
                                    TextButton.icon(
                                      onPressed: locked
                                          ? null
                                          : () => previewOcr(file),
                                      icon: const Icon(
                                        Icons.visibility_outlined,
                                      ),
                                      label: Text(context.l10n.extractedText),
                                    ),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      IconButton(
                                        tooltip: context.tr(
                                          imaging
                                              ? appSource.attachAReferenceImage
                                              : appSource.attach,
                                        ),
                                        onPressed:
                                            locked || (imaging && !canEditImage)
                                            ? null
                                            : attach,
                                        icon: const Icon(
                                          Icons.attach_file_rounded,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: context.tr(
                                          listening
                                              ? appSource.finishDictation
                                              : appSource.voiceDictation,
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
                                                  ? (attachment == null
                                                        ? appSource
                                                              .describeTheImage
                                                        : appSource
                                                              .describeTheEdit)
                                                  : appSource.writeYourMessage,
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
                                          tooltip: context
                                              .l10n
                                              .openVoiceConversation,
                                          onPressed: locked
                                              ? null
                                              : openVoiceScreen,
                                          icon: const Icon(
                                            Icons.headset_mic_outlined,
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

class _HomeButtonLabel extends StatelessWidget {
  const _HomeButtonLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(icon, size: 22),
        Text(label, textAlign: TextAlign.center),
      ],
    ),
  );
}

/// A rounded button above the chat for selecting the model.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: colors.surfaceContainerHigh,
        foregroundColor: colors.onSurface,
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
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 190),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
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
        tooltip: context.l10n.send,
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
                imaging
                    ? appSource.whatImageWouldYouLike
                    : appSource.whatWouldYouLikeToAsk,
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
                    ? appSource.describeTheImageAndTheModelWill
                    : appSource.writeAMessageOrAttachAnImage,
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
  const _Bubble(
    this.turn, {
    super.key,
    this.streaming = false,
    this.onSpeak,
    this.onBranch,
    this.onBookmark,
    this.onEdit,
    this.onRegenerate,
    this.onImageReference,
    this.revisionStore,
  });
  final ArtifactRevisionStore? Function(int)? revisionStore;
  final Turn turn;
  final bool streaming;
  final VoidCallback? onSpeak, onBranch, onBookmark, onEdit, onRegenerate;
  final ValueChanged<Attachment>? onImageReference;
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
                      context.l10n.assistant,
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
                      semanticLabel: context.l10n.generatedImage,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
              ),
              ImageActions(() async => photo.bytes),
              if (onImageReference != null && isImageReference(photo))
                TextButton.icon(
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(context.l10n.useAsReferenceImage),
                  onPressed: () => onImageReference!(photo),
                ),
            ],
            if (turn.text.isNotEmpty)
              user
                  ? SelectableText(
                      turn.text,
                      style: const TextStyle(color: Colors.white, height: 1.45),
                    )
                  : MarkdownView(
                      turn.text,
                      artifacts: !streaming,
                      revisionStore: revisionStore,
                    ),
            for (final run in turn.codeRuns) CodeRunView(run),
            for (final file in turn.generatedFiles) GeneratedFileCard(file),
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
                context.l10n.sourcesAndSearchResults,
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
                          content: Text(context.l10n.couldNotOpenTheSource),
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
                  context.l10n.fileReferenceCount(
                    (turn.fileReferences.length).toString(),
                  ),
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
                (!user ||
                    turn.input != null ||
                    turn.output != null ||
                    onBranch != null ||
                    onEdit != null))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  spacing: 8,
                  children: [
                    if (turn.input != null || turn.output != null)
                      _ReplyTokenCounts(
                        input: turn.input,
                        output: turn.output,
                        color: muted,
                      ),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Wrap(
                          alignment: WrapAlignment.start,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (onBookmark != null)
                              IconButton(
                                tooltip: context.l10n.saveToFavorites,
                                onPressed: onBookmark,
                                icon: const Icon(
                                  Icons.bookmark_add_outlined,
                                  size: 20,
                                ),
                                color: muted,
                              ),
                            if (onBranch != null)
                              IconButton(
                                tooltip: context.l10n.branchFromHere,
                                onPressed: onBranch,
                                icon: const Icon(Icons.call_split, size: 20),
                                color: muted,
                              ),
                            if (onEdit != null)
                              IconButton(
                                tooltip: context.l10n.editMessageInNewBranch,
                                onPressed: onEdit,
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                color: muted,
                              ),
                            if (onRegenerate != null)
                              IconButton(
                                tooltip:
                                    context.l10n.regenerateReplyInNewBranch,
                                onPressed: onRegenerate,
                                icon: const Icon(Icons.refresh, size: 20),
                              ),
                            if (!user && turn.text.isNotEmpty) ...[
                              if (onSpeak != null)
                                IconButton(
                                  tooltip: context.l10n.readAloud,
                                  icon: const Icon(
                                    Icons.volume_up_outlined,
                                    size: 20,
                                  ),
                                  onPressed: onSpeak,
                                ),
                              CopyButton(
                                turn.text,
                                tooltip: context.l10n.copyReply,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ReplyTokenCounts extends StatelessWidget {
  const _ReplyTokenCounts({
    required this.input,
    required this.output,
    required this.color,
  });

  final int? input, output;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: color, fontSize: 10, height: 1.2);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        for (final (icon, label, count) in [
          (Icons.north_rounded, appSource.inputTokens, input),
          (Icons.south_rounded, appSource.outputTokens, output),
        ])
          Tooltip(
            message: context.tr(label),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 3,
              children: [
                Icon(icon, size: 11, color: color),
                Text(count?.toString() ?? '—', style: style),
              ],
            ),
          ),
      ],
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
    title: Text(context.l10n.selectModel),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: input,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: context.l10n.modelId),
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
                  context.tr(busy ? appSource.loading : appSource.refreshList),
                ),
              ),
            ),
            if (items.isEmpty) Text(context.l10n.youCanManuallyEnterAModelId),
            for (final id in items)
              ListTile(
                leading: isImageModel(id)
                    ? const Icon(Icons.image_outlined)
                    : null,
                title: Text(id),
                subtitle: isImageModel(id)
                    ? Text(context.l10n.imageGeneration)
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
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () {
          if (input.text.trim().isNotEmpty) {
            Navigator.pop(context, input.text.trim());
          }
        },
        child: Text(context.l10n.select),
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
          SnackBar(content: Text(context.l10n.couldNotSaveKeysOnThisDevice)),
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
        title: Text(
          context.l10n.deleteNamedItemQuestion((key.name).toString()),
        ),
        content: Text(context.l10n.theKeyWillBeRemovedFromThis),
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
                context.l10n.keys,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final key in ring.keys)
                    ListTile(
                      selected: !last && key.id == ring.active?.id,
                      leading: Icon(
                        last
                            ? Icons.key_outlined
                            : key.id == ring.active?.id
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
                              context
                                  .l10n
                                  .theKeyContainsInvalidCharactersRemoveIt,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                      onTap: busy || last
                          ? null
                          : () => change(ring.select(key.id), close: true),
                      trailing: PopupMenuButton<String>(
                        tooltip: context.l10n.keyOptions,
                        enabled: !busy,
                        onSelected: (action) =>
                            action == 'rename' ? rename(key) : remove(key),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'rename',
                            child: Text(context.l10n.rename),
                          ),
                          PopupMenuItem(
                            value: 'remove',
                            enabled: !last,
                            child: Text(
                              context.tr(
                                last
                                    ? appSource.deleteAtLeastOneKeyRequired
                                    : appSource.delete,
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
                label: Text(context.l10n.addKey),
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
    title: Text(context.l10n.braveSearchKey),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(context.l10n.optionalLeaveBlankToUseTheAutomatic),
        TextField(
          controller: input,
          obscureText: true,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: context.l10n.braveApiKey),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text.trim()),
        child: Text(context.l10n.save),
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
    title: Text(context.l10n.renameKey),
    content: TextField(
      controller: input,
      autofocus: true,
      maxLength: 30,
      decoration: InputDecoration(labelText: context.l10n.name),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, input.text),
        child: Text(context.l10n.save),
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
                  file.name ?? context.l10n.file,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${context.tr(kindLabel(file))} · ${sizeLabel(file.bytes.length, strings: context.l10n)}',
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
