import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/account.dart';
import 'package:mwapi_chat/brand.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/conversation.dart';
import 'package:mwapi_chat/drawing.dart';
import 'package:mwapi_chat/files.dart';
import 'package:mwapi_chat/history.dart';
import 'package:mwapi_chat/keys.dart';
import 'package:mwapi_chat/main.dart';
import 'package:mwapi_chat/markdown.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/setup.dart';
import 'package:sqflite/sqflite.dart';

class MemoryHistory implements History {
  final items = <int, Thread>{};
  final messages = <int, List<Turn>>{};
  @override
  Database get db => throw UnsupportedError('test');
  @override
  Future<Thread> append(
    Thread? current,
    String model,
    String keyId,
    Turn turn,
  ) async {
    final id = current?.id ?? items.length + 1;
    final thread = Thread(id, current?.title ?? turn.text, model, keyId);
    items[id] = thread;
    (messages[id] ??= []).add(turn);
    return thread;
  }

  @override
  Future<List<Thread>> threads() async =>
      items.values.toList().reversed.toList();
  @override
  Future<List<Turn>> turns(int id) async => [...messages[id]!];
}

/// Hosts the chat screen with a keyring the way the app does: a saved
/// change rebuilds the same screen with the new ring.
class KeyHost extends StatefulWidget {
  const KeyHost(
    this.ring,
    this.client,
    this.store, {
    super.key,
    this.dark = false,
  });
  final Keyring ring;
  final bool dark;
  final http.Client client;
  final History store;
  @override
  State<KeyHost> createState() => KeyHostState();
}

class KeyHostState extends State<KeyHost> {
  late Keyring ring = widget.ring;
  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: Brand.theme(widget.dark ? Brightness.dark : Brightness.light),
    home: Conversation(
      keys: ring,
      saveKeys: (next) async => setState(() => ring = next),
      client: widget.client,
      history: Future.value(widget.store),
    ),
  );
}

/// A 1×1 PNG.
const pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first launch accepts and saves the pasted key', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const ChatApp());
    await tester.pumpAndSettle();
    expect(find.byType(KeyForm), findsOneWidget);
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pump();
    expect(find.text('ألصق مفتاح API صالحاً.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, ' Claude ');
    await tester.enterText(find.byType(TextField).last, '  example-key  ');
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pumpAndSettle();
    final ring = await const KeyStore(FlutterSecureStorage()).load();
    expect(ring.keys.map((k) => (k.name, k.secret)), [
      ('Claude', 'example-key'),
    ]);
    expect(ring.active, ring.keys.single);
    expect(find.byType(KeyForm), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const ChatApp());
    await tester.pumpAndSettle();
    expect(find.byType(Conversation), findsOneWidget);
    expect(find.byType(KeyForm), findsNothing);
  });

  test(
    'image bytes survive storage and travel with follow-up context',
    () async {
      final photo = Attachment.fromBytes(
        Uint8List.fromList([0xff, 0xd8, 0xff, 4]),
      );
      final first = Turn.fromRow(
        Turn('user', 'شو بالصورة؟', attachment: photo).toRow(2),
      );
      final api = Mwapi(
        MockClient((request) async {
          expect(request.url.toString(), 'https://api.mwapi.dev/v1/messages');
          expect(request.headers['Authorization'], 'Bearer example-key');
          final body = jsonDecode(utf8.decode(request.bodyBytes));
          expect(body['messages'], hasLength(3));
          final content = body['messages'][0]['content'];
          expect(content[0]['source'], {
            'type': 'base64',
            'media_type': 'image/jpeg',
            'data': base64Encode(photo.bytes),
          });
          expect(content[1]['text'], first.text);
          return http.Response.bytes(
            utf8.encode(
              '{"content":[{"type":"text","text":"تفاصيل"}],"usage":{"input_tokens":10,"output_tokens":3}}',
            ),
            200,
          );
        }),
        'example-key',
      );
      final result = await api.reply('test-model', [
        first,
        const Turn('assistant', 'وصف'),
        const Turn('user', 'تفاصيل؟'),
      ]);
      expect(result.text, 'تفاصيل');
      expect(result.input, 10);
      expect(result.output, 3);
    },
  );

  test(
    'a group that refuses /v1/messages gets the OpenAI format instead',
    () async {
      final photo = Attachment.fromBytes(
        Uint8List.fromList([0xff, 0xd8, 0xff, 4]),
      );
      final paths = <String>[];
      final api = Mwapi(
        MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/v1/messages') {
            return http.Response(
              '{"type":"error","error":{"type":"permission_error","message":"This group does not allow /v1/messages dispatch"}}',
              403,
              headers: {'content-type': 'application/json'},
            );
          }
          expect(request.url.path, '/v1/chat/completions');
          expect(request.headers['Authorization'], 'Bearer sample');
          final body = jsonDecode(utf8.decode(request.bodyBytes));
          expect(body['model'], 'deepseek-test');
          final messages = body['messages'] as List;
          if (messages.length == 1) {
            expect(messages[0], {
              'role': 'user',
              'content': [
                {
                  'type': 'image_url',
                  'image_url': {
                    'url':
                        'data:image/jpeg;base64,${base64Encode(photo.bytes)}',
                  },
                },
                {'type': 'text', 'text': 'شو بالصورة؟'},
              ],
            });
          } else {
            expect(messages[1], {'role': 'assistant', 'content': 'منظفات'});
            expect(messages[2], {'role': 'user', 'content': 'كم؟'});
          }
          return http.Response.bytes(
            utf8.encode(
              '{"choices":[{"message":{"role":"assistant","content":"منظفات"}}],"usage":{"prompt_tokens":12,"completion_tokens":2}}',
            ),
            200,
          );
        }),
        'sample',
      );
      final first = Turn('user', 'شو بالصورة؟', attachment: photo);
      final result = await api.reply('deepseek-test', [first]);
      expect(result.text, 'منظفات');
      expect(result.input, 12);
      expect(result.output, 2);
      await api.reply('deepseek-test', [
        first,
        result,
        const Turn('user', 'كم؟'),
      ]);
      expect(paths, [
        '/v1/messages',
        '/v1/chat/completions',
        '/v1/chat/completions',
      ]);
    },
  );

  test('other 403 errors are not retried in another format', () async {
    var calls = 0;
    final api = Mwapi(
      MockClient((request) async {
        calls++;
        return http.Response(
          '{"error":{"type":"permission_error","message":"Model access denied"}}',
          403,
          headers: {'content-type': 'application/json'},
        );
      }),
      'sample',
    );
    await expectLater(
      api.reply('claude-test', [const Turn('user', 'hi')]),
      throwsA(isA<ChatError>().having((e) => e.status, 'status', 403)),
    );
    expect(calls, 1);
  });

  test(
    'account values distinguish a zero balance and an absent balance',
    () async {
      final api = Mwapi(
        MockClient((r) async {
          expect(r.url.path, '/v1/usage');
          return http.Response(
            '{"balance":0,"quota":{"remaining":12.5},"usage":{"today":{"requests":8}}}',
            200,
          );
        }),
        'sample',
      );
      final rows = usageRows(await api.usage());
      expect(rows['رصيد المحفظة'], '0.0000 USD');
      expect(rows['المتبقي من الحصة'], '12.5000 USD');
      expect(rows['الطلبات · اليوم'], '8');
      expect(usageRows({}), isEmpty);
    },
  );

  test(
    '403 identifies the failed operation and redacts the key from the reason',
    () async {
      final api = Mwapi(
        MockClient(
          (request) async => http.Response(
            '{"error":{"type":"permission_error","message":"Model access denied for sample-secret"}}',
            403,
            headers: {'content-type': 'application/json'},
          ),
        ),
        'sample-secret',
      );
      await expectLater(
        api.models(),
        throwsA(
          isA<ChatError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('GET /v1/models (HTTP 403)'),
              contains('Model access denied'),
              isNot(contains('sample-secret')),
            ),
          ),
        ),
      );
    },
  );

  testWidgets('retry, start a separate chat, then reopen the first', (
    tester,
  ) async {
    final store = MemoryHistory();
    var calls = 0;
    final api = Mwapi(
      MockClient((request) async {
        if (request.url.path == '/v1/models') {
          return http.Response('{"data":[{"id":"claude-test"}]}', 200);
        }
        calls++;
        if (calls == 1) return http.Response('', 429);
        expect(
          jsonDecode(utf8.decode(request.bodyBytes))['messages'],
          hasLength(1),
        );
        return http.Response(
          '{"content":[{"type":"text","text":"reply $calls"}]}',
          200,
        );
      }),
      'sample',
    );
    await tester.pumpWidget(
      KeyHost(Keyring.empty.add('', 'sample'), api.client, store),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'first');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.textContaining('429'), findsOneWidget);
    await tester.tap(find.text('إعادة طلب الرد'));
    await tester.pumpAndSettle();
    expect(find.text('reply 2'), findsOneWidget);
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'محادثة جديدة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'second');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.text('reply 3'), findsOneWidget);
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'first'));
    await tester.pumpAndSettle();
    expect(find.text('reply 2'), findsOneWidget);
    expect(find.text('reply 3'), findsNothing);
    expect(store.messages[1], hasLength(2));
  });
  testWidgets('replies render Markdown, open links and copy', (tester) async {
    const reply =
        '**آخر إصدار مستقر هو PHP 8.4**.\n\n'
        '- `new MyClass()->method()` مثال\n'
        '- Lazy Objects\n\n'
        '```php\necho 1;\n```\n\n'
        '| A | B |\n|---|---|\n| 1 | 2 |\n\n'
        'راجع **[php.net](https://www.php.net)** أو [هذا](javascript:alert(1))';
    final launched = <String>[];
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    messenger.setMockMethodCallHandler(launcher, (call) async {
      launched.add((call.arguments as Map)['url'] as String);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(launcher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Column(
              children: [
                MarkdownView(reply),
                CopyButton(reply, tooltip: 'نسخ الرد'),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('**'), findsNothing);
    expect(find.textContaining('```'), findsNothing);
    expect(find.text('آخر إصدار مستقر هو PHP 8.4.'), findsOneWidget);
    expect(
      find.text('\u2066new MyClass()->method()\u2069 مثال'),
      findsOneWidget,
    );
    expect(find.text('•'), findsNWidgets(2));
    expect(find.text('echo 1;'), findsOneWidget);
    expect(find.byTooltip('نسخ الكود'), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    final english = tester.widget<Directionality>(
      find
          .ancestor(
            of: find.text('•').last,
            matching: find.byType(Directionality),
          )
          .first,
    );
    expect(english.textDirection, TextDirection.rtl);

    await tester.tapOnText(find.textRange.ofSubstring('php.net'));
    await tester.pump();
    expect(launched, ['https://www.php.net']);
    await tester.tapOnText(find.textRange.ofSubstring('هذا'));
    await tester.pump();
    expect(launched, hasLength(1));
    expect(find.text('لا يمكن فتح هذا الرابط.'), findsOneWidget);

    await tester.tap(find.byTooltip('نسخ الرد'));
    await tester.pump();
    expect(copied, reply);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.check_rounded), findsNothing);
  });

  testWidgets('an English reply in the Arabic app reads left to right', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: MarkdownView('PHP 8.4 adds **property hooks**.\n\nشكراً'),
          ),
        ),
      ),
    );
    TextDirection directionOf(String text) => tester
        .widget<Directionality>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(Directionality),
              )
              .first,
        )
        .textDirection;
    expect(directionOf('PHP 8.4 adds property hooks.'), TextDirection.ltr);
    expect(directionOf('شكراً'), TextDirection.rtl);
  });
  test('only SVG documents in code blocks count as drawings', () {
    const svg = '<svg viewBox="0 0 10 10"><circle r="4"/></svg>';
    expect(svgOf(svg, 'svg'), svg);
    expect(
      svgOf('<?xml version="1.0"?>\n<!-- duck -->\n$svg\n', 'xml'),
      '<?xml version="1.0"?>\n<!-- duck -->\n$svg',
    );
    expect(svgOf('  $svg', ''), svg);
    expect(svgOf('<div>$svg</div>', 'html'), isNull);
    expect(svgOf('print("$svg")', 'python'), isNull);
    expect(svgOf('<svg viewBox="0 0 10 10">', 'svg'), isNull);
  });

  test('a drawing becomes a white PNG with its aspect ratio', () async {
    final png = await svgToPng(
      '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100">'
      '<rect x="10" y="10" width="50" height="50" fill="#ff0000"/></svg>',
      side: 400,
    );
    expect(png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final header = ByteData.sublistView(png, 16, 24);
    expect(header.getUint32(0), 400);
    expect(header.getUint32(4), 200);
  });

  testWidgets('an SVG reply shows the drawing and hides its code', (
    tester,
  ) async {
    const reply =
        'هذه بطة:\n\n```svg\n<svg xmlns="http://www.w3.org/2000/svg" '
        'viewBox="0 0 40 40"><circle cx="20" cy="20" r="15" fill="gold"/>'
        '</svg>\n```\n\n```python\nprint(1)\n```';
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(child: MarkdownView(reply)),
          ),
        ),
      ),
    );
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.text('حفظ في المعرض'), findsOneWidget);
    expect(find.text('مشاركة'), findsOneWidget);
    expect(find.textContaining('<circle'), findsNothing);
    expect(find.text('print(1)'), findsOneWidget);
    await tester.tap(find.text('عرض الكود'));
    await tester.pump();
    expect(find.textContaining('<circle'), findsOneWidget);
    expect(find.byTooltip('نسخ الكود'), findsNWidgets(2));
    await tester.tap(find.text('إخفاء الكود'));
    await tester.pump();
    expect(find.textContaining('<circle'), findsNothing);
  });

  test('the keyring names, switches and keeps at least one key', () {
    var ring = Keyring.empty.add('', 'first-secret');
    expect(ring.active!.name, 'مفتاح 1');
    expect(ring.active!.hint, '••••cret');
    ring = ring.add('  صور  ', 'second-secret');
    final first = ring.keys.first, second = ring.keys.last;
    expect(ring.active, second);
    expect(second.name, 'صور');
    expect(ring.nextName, 'مفتاح 3');
    expect(ring.bySecret('first-secret'), first);
    ring = ring.select(first.id).setModel(first.id, 'claude-test');
    expect(ring.active!.model, 'claude-test');
    expect(ring.rename(first.id, '   ').active!.name, 'مفتاح 1');
    ring = ring.rename(first.id, 'Claude');
    expect(ring.active!.name, 'Claude');
    ring = ring.remove(first.id);
    expect(ring.keys, hasLength(1));
    expect(ring.active!.id, second.id);
    expect(ring.remove(second.id).keys, hasLength(1));
  });

  test('a key saved by an older version becomes the main key', () async {
    FlutterSecureStorage.setMockInitialValues({'mwapi.api_key': 'old-key'});
    const vault = FlutterSecureStorage();
    const store = KeyStore(vault);
    final ring = await store.load();
    expect(ring.keys.single.name, 'المفتاح الأساسي');
    expect(ring.active!.secret, 'old-key');
    expect(await vault.read(key: 'mwapi.api_key'), isNull);
    final again = await store.load();
    expect(again.active!.id, ring.active!.id);
    expect(again.keys, hasLength(1));
  });

  test('a generated image stays out of the context sent to the model', () {
    final photo = Attachment.fromBytes(base64Decode(pixel));
    final reply = Turn('assistant', '', attachment: photo);
    expect(reply.toApi()['content'], [
      {'type': 'text', 'text': '[صورة مولّدة]'},
    ]);
    expect(reply.toOpenAi()['content'], '[صورة مولّدة]');
    final question = Turn('user', 'what is this?', attachment: photo);
    expect((question.toApi()['content'] as List).first['type'], 'image');
    expect(isImageModel('gpt-image-2'), isTrue);
    expect(isImageModel('dall-e-3'), isTrue);
    expect(isImageModel('grok-2-image'), isTrue);
    expect(isImageModel('gpt-5'), isFalse);
    expect(isImageModel('claude-opus-5-5'), isFalse);
  });

  test('an image link is downloaded without the key on other hosts', () async {
    final seen = <String, String?>{};
    final api = Mwapi(
      MockClient((request) async {
        seen[request.url.host] = request.headers['Authorization'];
        if (request.url.path == '/v1/images/generations') {
          expect(jsonDecode(request.body), {
            'model': 'gpt-image-2',
            'prompt': 'a red circle',
          });
          return http.Response(
            '{"data":[{"url":"https://files.example.com/a.png"}]}',
            200,
          );
        }
        if (request.url.path == '/bad.png') {
          return http.Response('not an image', 200);
        }
        return http.Response.bytes(base64Decode(pixel), 200);
      }),
      'secret-key',
    );
    final turn = await api.image('gpt-image-2', 'a red circle');
    expect(turn.role, 'assistant');
    expect(turn.attachment!.mime, 'image/png');
    expect(seen['api.mwapi.dev'], 'Bearer secret-key');
    expect(seen['files.example.com'], isNull);

    final broken = Mwapi(
      MockClient(
        (request) async => request.url.host == 'api.mwapi.dev'
            ? http.Response(
                '{"data":[{"url":"https://files.example.com/bad.png"}]}',
                200,
              )
            : http.Response('not an image', 200),
      ),
      'secret-key',
    );
    await expectLater(
      broken.image('gpt-image-2', 'x'),
      throwsA(
        isA<ChatError>().having(
          (e) => e.message,
          'message',
          'وصلت الصورة بصيغة لا يعرضها التطبيق.',
        ),
      ),
    );
  });

  testWidgets('add a second key, draw with it, then reopen the first chat', (
    tester,
  ) async {
    final store = MemoryHistory();
    final calls = <String>[];
    final client = MockClient((request) async {
      final key = request.headers['Authorization']!.split(' ').last;
      calls.add('$key ${request.url.path}');
      return switch ((key, request.url.path)) {
        ('claude-key', '/v1/models') => http.Response(
          '{"data":[{"id":"claude-test"}]}',
          200,
        ),
        ('openai-key', '/v1/models') => http.Response(
          '{"data":[{"id":"gpt-image-2"},{"id":"gpt-5"}]}',
          200,
        ),
        ('claude-key', '/v1/messages') => http.Response(
          '{"content":[{"type":"text","text":"hello from claude"}]}',
          200,
        ),
        ('openai-key', '/v1/images/generations') => http.Response(
          '{"data":[{"b64_json":"$pixel"}],'
          '"usage":{"input_tokens":9,"output_tokens":272}}',
          200,
        ),
        _ => http.Response('{"error":{"message":"unexpected"}}', 400),
      };
    });
    await tester.pumpWidget(
      KeyHost(Keyring.empty.add('Claude', 'claude-key'), client, store),
    );
    await tester.pumpAndSettle();
    expect(find.text('claude-test'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hi');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.text('hello from claude'), findsOneWidget);

    // Add a second key from the key button above the chat.
    await tester.tap(find.widgetWithText(TextButton, 'Claude'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('حذف (يلزم مفتاح واحد على الأقل)'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة مفتاح'));
    await tester.pumpAndSettle();
    expect(find.text('مفتاح 2'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'claude-key');
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pumpAndSettle();
    expect(find.text('هذا المفتاح مضاف باسم «Claude».'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'صور');
    await tester.enterText(find.byType(TextField).last, 'openai-key');
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyForm), findsNothing);
    expect(find.widgetWithText(TextButton, 'صور'), findsOneWidget);
    expect(find.text('gpt-5'), findsOneWidget);

    // A new chat with the image model.
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'محادثة جديدة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('gpt-5'));
    await tester.pumpAndSettle();
    expect(find.text('توليد صور'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'gpt-image-2'));
    await tester.pumpAndSettle();
    expect(find.text('شو الصورة اللي بدك ياها؟'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'a red circle');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('صورة مولّدة'), findsOneWidget);
    expect(find.text('حفظ في المعرض'), findsOneWidget);
    expect(find.text('مشاركة'), findsOneWidget);
    expect(find.textContaining('الإخراج 272'), findsOneWidget);
    expect(store.messages[2]!.last.attachment!.mime, 'image/png');

    // The first chat brings its own key back.
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'hi'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'Claude'), findsOneWidget);
    expect(find.text('claude-test'), findsOneWidget);
    expect(find.text('hello from claude'), findsOneWidget);
    final host = tester.state<KeyHostState>(find.byType(KeyHost));
    expect(host.ring.active!.name, 'Claude');
    expect(host.ring.keys.last.model, 'gpt-image-2');
    expect(calls, isNot(contains('openai-key /v1/messages')));
    expect(calls, isNot(contains('claude-key /v1/images/generations')));
  });

  testWidgets('rename a key from the sheet, then cancel a rename', (
    tester,
  ) async {
    final client = MockClient(
      (request) async => http.Response('{"data":[{"id":"claude-test"}]}', 200),
    );
    await tester.pumpWidget(
      KeyHost(
        Keyring.empty.add('المفتاح الأساسي', 'secret-key'),
        client,
        MemoryHistory(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> openRename() async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تسمية'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.widgetWithText(TextButton, 'المفتاح الأساسي'));
    await tester.pumpAndSettle();
    await openRename();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('تسمية المفتاح'), findsNothing);
    await openRename();
    await tester.enterText(find.byType(TextField).last, 'Claude');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Claude'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Claude'), findsOneWidget);
    final host = tester.state<KeyHostState>(find.byType(KeyHost));
    expect(host.ring.active!.name, 'Claude');
  });

  testWidgets('the sidebar ends with the author link, in light and dark', (
    tester,
  ) async {
    final launched = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    messenger.setMockMethodCallHandler(launcher, (call) async {
      launched.add((call.arguments as Map)['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
    final client = MockClient(
      (request) async => http.Response('{"data":[{"id":"claude-test"}]}', 200),
    );
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        KeyHost(
          Keyring.empty.add('Claude', 'secret-key'),
          client,
          MemoryHistory(),
          dark: dark,
          key: ValueKey(dark),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('شو حابب تسأل؟'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Claude'), findsOneWidget);
      await tester.tap(find.byType(DrawerButton));
      await tester.pumpAndSettle();
      expect(find.text('MWAPI'), findsOneWidget);
      expect(find.byType(BrandLogo), findsWidgets);
      expect(find.text('By '), findsOneWidget);
      await tester.tap(find.text('m.alloboany'));
      await tester.pumpAndSettle();
    }
    expect(launched, [
      'https://www.linkedin.com/in/mohammed-alloboany/',
      'https://www.linkedin.com/in/mohammed-alloboany/',
    ]);
    expect(tester.takeException(), isNull);
  });

  Uint8List docx(String body) => ZipEncoder().encodeBytes(
    Archive()..addFile(
      ArchiveFile.string(
        'word/document.xml',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
            '<w:body>$body</w:body></w:document>',
      ),
    ),
  );
  Uint8List bytesOf(String text) => Uint8List.fromList(utf8.encode(text));
  Matcher refused(String message) =>
      throwsA(isA<ChatError>().having((e) => e.message, 'message', message));

  test('files become pictures, PDFs or text the model can read', () {
    final pdf = readFile('report.pdf', bytesOf('%PDF-1.7\n%…'));
    expect(pdf.mime, 'application/pdf');
    expect(pdf.name, 'report.pdf');
    expect(kindLabel(pdf), 'PDF');

    final csv = readFile(
      'data.csv',
      Uint8List.fromList([
        0xef,
        0xbb,
        0xbf,
        ...utf8.encode('الاسم,العمر\nسامي,30'),
      ]),
    );
    expect(csv.isText, isTrue);
    expect(csv.inline, '<file name="data.csv">\nالاسم,العمر\nسامي,30\n</file>');
    expect(kindLabel(csv), 'CSV');

    final word = readFile(
      'تقرير.docx',
      docx(
        '<w:p><w:r><w:t>مرحبا</w:t></w:r><w:r><w:tab/>'
        '<w:t xml:space="preserve"> بالعالم</w:t></w:r></w:p>'
        '<w:p><w:r><w:t>سطر &amp; ثانٍ</w:t></w:r></w:p>',
      ),
    );
    expect(utf8.decode(word.bytes), 'مرحبا\t بالعالم\nسطر & ثانٍ');
    expect(word.name, 'تقرير.docx');
    expect(kindLabel(word), 'Word');

    expect(readFile('cat.png', base64Decode(pixel)).mime, 'image/png');

    const unsupported =
        'لا يمكن إرسال هذا النوع من الملفات. أرسل PDF أو مستند Word (docx) أو ملفاً نصياً أو صورة.';
    expect(
      () => readFile(
        'song.mp3',
        Uint8List.fromList([0x49, 0x44, 0x33, 4, 0, 0xff, 0xfe]),
      ),
      refused(unsupported),
    );
    expect(() => readFile('sheet.xlsx', docx('')), refused(unsupported));
    expect(
      () => readFile('empty.docx', docx('<w:p/>')),
      refused('لم أجد نصاً في مستند Word.'),
    );
    expect(
      () => readFile(
        'big.txt',
        Uint8List(maxTextBytes + 1)..fillRange(0, maxTextBytes + 1, 0x61),
      ),
      refused('نص الملف أطول من 300 كيلوبايت. أرسل جزءاً منه أو لخّصه.'),
    );
    expect(sizeLabel(512), '512 بايت');
    expect(sizeLabel(2048), '2 كيلوبايت');
    expect(sizeLabel(3 * 1024 * 1024), '3.0 ميغابايت');
  });

  test('PDFs and text files reach both API formats', () {
    final pdf = readFile('r.pdf', bytesOf('%PDF-1.7'));
    final turn = Turn('user', 'لخّص', attachment: pdf);
    expect(turn.toApi()['content'], [
      {
        'type': 'document',
        'source': {
          'type': 'base64',
          'media_type': 'application/pdf',
          'data': base64Encode(pdf.bytes),
        },
        'title': 'r.pdf',
      },
      {'type': 'text', 'text': 'لخّص'},
    ]);
    expect(turn.toOpenAi()['content'], [
      {
        'type': 'file',
        'file': {
          'filename': 'r.pdf',
          'file_data': 'data:application/pdf;base64,${base64Encode(pdf.bytes)}',
        },
      },
      {'type': 'text', 'text': 'لخّص'},
    ]);
    final notes = Turn(
      'user',
      '',
      attachment: readFile('notes.md', bytesOf('# hi')),
    );
    const inline = {
      'type': 'text',
      'text': '<file name="notes.md">\n# hi\n</file>',
    };
    expect(notes.toApi()['content'], [inline]);
    expect(notes.toOpenAi()['content'], [inline]);
  });

  test(
    'a PDF goes to non-Claude models in the Chat Completions format',
    () async {
      final paths = <String>[];
      final api = Mwapi(
        MockClient((r) async {
          paths.add(r.url.path);
          return r.url.path == '/v1/messages'
              ? http.Response('{"content":[{"type":"text","text":"ok"}]}', 200)
              : http.Response(
                  '{"choices":[{"message":{"content":"ok"}}]}',
                  200,
                );
        }),
        'k',
      );
      final pdf = [
        Turn(
          'user',
          'لخّص',
          attachment: readFile('r.pdf', bytesOf('%PDF-1.7')),
        ),
      ];
      await api.reply('gpt-5', pdf);
      await api.reply('claude-opus-5-5', pdf);
      await api.reply('gpt-5', [const Turn('user', 'hi')]);
      expect(paths, ['/v1/chat/completions', '/v1/messages', '/v1/messages']);
    },
  );

  testWidgets('attach a file, send it, and see it in the chat', (tester) async {
    final store = MemoryHistory();
    final bodies = <Json>[];
    final client = MockClient((r) async {
      if (r.url.path == '/v1/models') {
        return http.Response('{"data":[{"id":"claude-test"}]}', 200);
      }
      bodies.add(jsonDecode(utf8.decode(r.bodyBytes)) as Json);
      return http.Response.bytes(
        utf8.encode('{"content":[{"type":"text","text":"قرأت الملف"}]}'),
        200,
      );
    });
    var picks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Conversation(
          keys: Keyring.empty.add('Claude', 'k'),
          saveKeys: (_) async {},
          client: client,
          history: Future.value(store),
          pickFile: () async {
            picks++;
            return readFile('report.pdf', bytesOf('%PDF-1.7 test'));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إرفاق'));
    await tester.pumpAndSettle();
    expect(find.text('صورة من المعرض'), findsOneWidget);
    await tester.tap(find.text('ملف'));
    await tester.pumpAndSettle();
    expect(picks, 1);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('PDF · 13 بايت'), findsOneWidget);
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.text('قرأت الملف'), findsOneWidget);
    expect(find.byTooltip('إزالة المرفق'), findsNothing);
    expect(find.byType(FileChip), findsOneWidget);
    expect(bodies.single['messages'][0]['content'][0]['type'], 'document');
    expect(store.messages[1]!.first.attachment!.name, 'report.pdf');
  });

  testWidgets('a key with a stray Arabic letter is refused', (tester) async {
    String? saved;
    await tester.pumpWidget(
      MaterialApp(home: KeyForm((name, key) async => saved = key)),
    );
    await tester.enterText(find.byType(TextField).last, 'sk-test939و');
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pump();
    expect(
      find.text('في المفتاح أحرف لا تكون في مفاتيح API. ألصقه من جديد.'),
      findsOneWidget,
    );
    expect(saved, isNull);
  });

  testWidgets('a chat from before named keys opens with the first key', (
    tester,
  ) async {
    final store = MemoryHistory();
    store.items[1] = const Thread(1, 'old', 'claude-old');
    store.messages[1] = [
      const Turn('user', 'hi'),
      const Turn('assistant', 'hello'),
    ];
    final ring = Keyring.empty
        .add('main', 'main-key')
        .add('open ai', 'openai-key');
    final client = MockClient(
      (r) async => http.Response('{"data":[{"id":"claude-old"}]}', 200),
    );
    await tester.pumpWidget(KeyHost(ring, client, store));
    await tester.pumpAndSettle();
    final host = tester.state<KeyHostState>(find.byType(KeyHost));
    expect(host.ring.active!.name, 'main');
    expect(host.ring.active!.model, 'claude-old');
    expect(host.ring.keys.last.model, isEmpty);
    expect(find.widgetWithText(TextButton, 'main'), findsOneWidget);
  });

  test('a broken key is named as the problem, not the service', () async {
    var sent = 0;
    final broken = Mwapi(
      MockClient((_) async {
        sent++;
        return http.Response('{}', 200);
      }),
      'sk-test939و',
    );
    await expectLater(
      broken.reply('claude-test', [const Turn('user', 'hi')]),
      refused(
        'في مفتاح API الحالي أحرف لا تكون في المفاتيح، مثل حرف عربي. '
        'احذفه من «المفاتيح» وأضفه من جديد.',
      ),
    );
    expect(sent, 0);

    final refusing = Mwapi(
      MockClient((_) async => throw const FormatException('header')),
      'sk-test',
    );
    await expectLater(
      refusing.models(),
      refused('تعذّر تجهيز الطلب. تحقق من مفتاح API.'),
    );

    final garbled = Mwapi(
      MockClient((_) async => http.Response('<html>ok</html>', 200)),
      'sk-test',
    );
    await expectLater(garbled.models(), refused('وصل رد غير متوقع من الخدمة.'));
  });

  testWidgets('the keys sheet marks a broken key', (tester) async {
    final ring = Keyring.empty
        .add('main', 'main-key')
        .add('open ai', 'sk-test939و');
    await tester.pumpWidget(
      KeyHost(
        ring.select(ring.keys.first.id),
        MockClient((_) async => http.Response('{"data":[]}', 200)),
        MemoryHistory(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'main'));
    await tester.pumpAndSettle();
    expect(
      find.text('في المفتاح أحرف غير صالحة. احذفه وأضفه من جديد.'),
      findsOneWidget,
    );
  });
}
