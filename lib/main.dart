import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'brand.dart';
import 'conversation.dart';
import 'history.dart';
import 'keys.dart';
import 'setup.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
  bool loadFailed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final ring = await store.load();
      if (mounted) setState(() => keys = ring);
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

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محادثات MWAPI',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: Brand.theme(Brightness.light),
      darkTheme: Brand.theme(Brightness.dark),
      home: switch (keys) {
        null when loadFailed => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () {
                setState(() => loadFailed = false);
                load();
              },
              child: const Text('تعذّرت قراءة المفاتيح. أعد المحاولة'),
            ),
          ),
        ),
        null => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
        final ring when ring.active == null => KeyForm(
          (name, key) => save(Keyring.empty.add(name, key)),
        ),
        final ring => Conversation(
          keys: ring,
          saveKeys: save,
          client: client,
          history: history,
        ),
      },
    );
  }
}
