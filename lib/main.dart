import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'brand.dart';
import 'app_language.dart';
import 'conversation.dart';
import 'history.dart';
import 'keys.dart';
import 'preferences.dart';
import 'localization.dart';
import 'setup.dart';
import 'web_tools.dart';
import 'telemetry.dart';
import 'assistant_models.dart';
import 'assistant_config_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Telemetry.initialize();
  runApp(const ChatApp());
}

class ChatApp extends StatefulWidget {
  const ChatApp({super.key});
  @override
  State<ChatApp> createState() => _ChatAppState();
}

class _ChatAppState extends State<ChatApp> {
  static const store = KeyStore(
    FlutterSecureStorage(
      mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    ),
  );
  final client = http.Client();
  late final history = History.open();
  Keyring? keys;
  String? braveKey;
  WebMode webMode = WebMode.auto;
  bool loadFailed = false;
  bool showSplash = true;
  AppPreferences preferences = const AppPreferences();
  AssistantConfig assistantConfig = const AssistantConfig();
  static final assistantStore = AssistantConfigStore(store.vault);

  @override
  void initState() {
    super.initState();
    load();
  }

  void finishSplash() {
    if (!mounted || !showSplash) return;
    setState(() => showSplash = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Telemetry.call<bool>('initialNotificationPermission');
    });
  }

  Future<void> load() async {
    try {
      final ring = await store.load();
      final config = await assistantStore.load().catchError(
        (_) => const AssistantConfig(),
      );
      final searchKey = await store.vault.read(key: 'mwapi.brave_key');
      final searchMode = await store.vault.read(key: 'mwapi.web_mode');
      final storedPreferences = AppPreferences.decode(
        await store.vault.read(key: 'mwapi.preferences'),
      );
      if (mounted) {
        setState(() {
          keys = ring;
          assistantConfig = config;
          preferences = storedPreferences;
          braveKey = searchKey;
          webMode =
              WebMode.values
                  .where((mode) => mode.name == searchMode)
                  .firstOrNull ??
              WebMode.auto;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loadFailed = true);
    }
  }

  /// Saves [ring], then shows it. Saving first means an error leaves the
  /// screen as it was.
  Future<void> save(Keyring ring) async {
    await store.save(ring);
    if (mounted) setState(() => keys = ring);
  }

  Future<void> saveWebMode(WebMode mode) async {
    await store.vault.write(key: 'mwapi.web_mode', value: mode.name);
    if (mounted) setState(() => webMode = mode);
  }

  Future<void> saveBraveKey(String? value) async {
    if (value == null || value.isEmpty) {
      await store.vault.delete(key: 'mwapi.brave_key');
    } else {
      await store.vault.write(key: 'mwapi.brave_key', value: value);
    }
    if (mounted) setState(() => braveKey = value);
  }

  Future<void> savePreferences(AppPreferences next) async {
    await store.vault.write(key: 'mwapi.preferences', value: next.encode());
    if (mounted) setState(() => preferences = next);
  }

  Future<void> saveAssistantConfig(AssistantConfig next) async {
    await assistantStore.save(next);
    if (mounted) setState(() => assistantConfig = next);
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PreferencesScope(
      preferences: preferences,
      save: savePreferences,
      child: MaterialApp(
        onGenerateTitle: (context) => context.l10n.appTitle,
        debugShowCheckedModeBanner: false,
        locale: preferences.locale,
        supportedLocales: AppLanguage.locales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: Brand.theme(Brightness.light),
        darkTheme: Brand.theme(Brightness.dark),
        home: switch ((showSplash, keys)) {
          (true, _) => _SplashScreen(onFinished: finishSplash),
          (false, null) when loadFailed => Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () {
                    setState(() => loadFailed = false);
                    load();
                  },
                  child: Text(context.l10n.couldNotReadYourKeysTryAgain),
                ),
              ),
            ),
          ),
          (false, null) => const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
          (false, final ring?) when ring.active == null => KeyForm(
            (name, key, gateway) =>
                save(Keyring.empty.add(name, key, gateway: gateway)),
          ),
          (false, final ring?) => Conversation(
            keys: ring,
            saveKeys: save,
            client: client,
            history: history,
            assistantConfig: assistantConfig,
            saveAssistantConfig: saveAssistantConfig,
            braveKey: braveKey,
            saveBraveKey: saveBraveKey,
            initialWebMode: webMode,
            saveWebMode: saveWebMode,
          ),
        },
      ),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen({required this.onFinished});

  final VoidCallback onFinished;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(gradient: Brand.night),
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 850),
            curve: Curves.easeOutCubic,
            onEnd: () {
              WidgetsBinding.instance.addPostFrameCallback((_) => onFinished());
            },
            builder: (context, progress, child) => Opacity(
              opacity: .25 + .75 * progress,
              child: Transform.scale(scale: .78 + .22 * progress, child: child),
            ),
            child: Semantics(
              label: context.l10n.appTitle,
              child: const BrandLogo(size: 120),
            ),
          ),
        ),
      ),
    );
  }
}
