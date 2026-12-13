import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'conversation.dart';
import 'history.dart';
import 'mwapi.dart';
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
  static const vault = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  final client = http.Client();
  late Future<String?> saved = vault.read(key: 'mwapi.api_key');
  int keyRevision = 0;
  late final history = History.open();
  Future<void> save(String key) async {
    await vault.write(key: 'mwapi.api_key', value: key);
    if (mounted) {
      setState(() {
        saved = Future.value(key);
        keyRevision++;
      });
    }
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xff17645c),
      surface: const Color(0xfffafaf6),
    );
    return MaterialApp(
      title: 'محادثات MWAPI',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: scheme.surface,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
        ),
      ),
      home: FutureBuilder<String?>(
        future: saved,
        builder: (context, state) {
          if (state.connectionState != ConnectionState.done) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (state.hasError) {
            return Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => setState(() {
                    saved = vault.read(key: 'mwapi.api_key');
                  }),
                  child: const Text('تعذّرت قراءة المفتاح. أعد المحاولة'),
                ),
              ),
            );
          }
          final key = state.data;
          if (key == null || key.isEmpty) return KeyForm(save);
          return Conversation(
            key: ValueKey(keyRevision),
            api: Mwapi(client, key),
            history: history,
            changeKey: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => KeyForm(save, changing: true)),
            ),
          );
        },
      ),
    );
  }
}
