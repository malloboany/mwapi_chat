import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/account.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/conversation.dart';
import 'package:mwapi_chat/drawing.dart';
import 'package:mwapi_chat/history.dart';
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
  Future<Thread> append(Thread? current, String model, Turn turn) async {
    final id = current?.id ?? items.length + 1;
    final thread = Thread(id, current?.title ?? turn.text, model);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first launch accepts and saves the pasted key', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const ChatApp());
    await tester.pumpAndSettle();
    expect(find.byType(KeyForm), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  example-key  ');
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pumpAndSettle();
    expect(
      await const FlutterSecureStorage().read(key: 'mwapi.api_key'),
      'example-key',
    );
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
        Turn('user', 'شو بالصورة؟', image: photo).toRow(2),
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
      final first = Turn('user', 'شو بالصورة؟', image: photo);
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
      MaterialApp(
        home: Conversation(
          api: api,
          history: Future.value(store),
          changeKey: () {},
        ),
      ),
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
}
