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
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Telemetry.call<bool>('initialNotificationPermission');
  });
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
  AppPreferences preferences = const AppPreferences();
  AssistantConfig assistantConfig = const AssistantConfig();
  static final assistantStore = AssistantConfigStore(store.vault);

  @override
  void initState() {
    super.initState();
    load();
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
        home: switch (keys) {
          null when loadFailed => Scaffold(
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
          null => const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
          final ring when ring.active == null => KeyForm(
            (name, key, gateway) =>
                save(Keyring.empty.add(name, key, gateway: gateway)),
          ),
          final ring => Conversation(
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
