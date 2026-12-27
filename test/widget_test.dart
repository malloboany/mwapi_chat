import 'dart:async';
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
import 'package:mwapi_chat/advanced_models.dart';
import 'package:mwapi_chat/app_language.dart';
import 'package:mwapi_chat/assistant_models.dart';
import 'package:mwapi_chat/prompt_library.dart';
import 'package:mwapi_chat/artifacts.dart';
import 'package:mwapi_chat/voice.dart';
import 'package:html/parser.dart' as html;
import 'package:mwapi_chat/brand.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/context_compaction.dart';
import 'package:mwapi_chat/conversation.dart';
import 'package:mwapi_chat/drawing.dart';
import 'package:mwapi_chat/files.dart';
import 'package:mwapi_chat/gateway.dart';
import 'package:mwapi_chat/history.dart';
import 'package:mwapi_chat/keys.dart';
import 'package:mwapi_chat/main.dart';
import 'package:mwapi_chat/markdown.dart';
import 'package:mwapi_chat/model_target.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/setup.dart';
import 'package:mwapi_chat/settings.dart';
import 'package:mwapi_chat/workspace.dart';
import 'package:mwapi_chat/preferences.dart';
import 'package:mwapi_chat/localization.dart';
import 'package:sqflite/sqflite.dart';

class MemoryHistory implements History {
  final items = <int, Thread>{};
  final messages = <int, List<Turn>>{};
  final summaries = <int, ConversationSummary>{};
  @override
  Database get db => throw UnsupportedError('test');
  @override
  Future<Thread> append(
    Thread? current,
    String model,
    String keyId,
    Turn turn, {
    int? projectId,
    AssistantProfile? assistant,
  }) async {
    final id =
        current?.id ??
        items.keys.fold(0, (highest, id) => id > highest ? id : highest) + 1;
    final thread = Thread(
      id,
      current?.title ?? turn.text,
      model,
      keyId,
      current?.projectId ?? projectId,
      current?.assistant ?? assistant,
      current?.parentId,
    );
    items[id] = thread;
    (messages[id] ??= []).add(turn);
    return thread;
  }

  @override
  Future<Thread> continueComparison(
    String question,
    Turn reply,
    String keyId,
    String model,
  ) async {
    final thread = await append(null, model, keyId, Turn('user', question));
    return append(thread, model, keyId, reply);
  }

  @override
  Future<Thread> branch(Thread source, int count) async {
    final id =
        items.keys.fold(0, (highest, id) => id > highest ? id : highest) + 1;
    final fork = Thread(
      id,
      '↳ ${source.title}',
      source.model,
      source.keyId,
      source.projectId,
      source.assistant,
      source.id,
    );
    items[id] = fork;
    messages[id] = messages[source.id]!.take(count).toList();
    final summary = summaries[source.id];
    if (summary != null && summary.coveredTurns <= count) {
      summaries[id] = summary;
    }
    for (final entry in revisions.entries.toList()) {
      if (entry.key.$1 == source.id && entry.key.$2 < count) {
        revisions[(id, entry.key.$2, entry.key.$3)] = [...entry.value];
      }
    }
    return fork;
  }

  @override
  Future<List<Thread>> threads() async =>
      items.values.toList().reversed.toList();
  @override
  Future<List<ChatSearchHit>> search(
    String query, {
    ChatSearchFilter filter = const ChatSearchFilter(),
  }) async => [
    for (final thread in items.values)
      if (messages[thread.id]
              ?.where((turn) => turn.text.contains(query))
              .firstOrNull
          case final match?)
        ChatSearchHit(thread, match.text, turnId: match.id),
  ];
  @override
  Future<List<Turn>> turns(int id) async => [...messages[id]!];
  @override
  Future<ConversationSummary?> conversationSummary(int id) async =>
      summaries[id];
  @override
  Future<void> saveConversationSummary(
    int id,
    ConversationSummary summary,
  ) async {
    summaries[id] = summary;
  }

  @override
  Future<void> deleteThread(int id) async {
    items.remove(id);
    messages.remove(id);
    summaries.remove(id);
    revisions.removeWhere((key, _) => key.$1 == id);
  }

  @override
  Future<void> deleteAllThreads() async {
    items.clear();
    messages.clear();
    summaries.clear();
    revisions.clear();
  }

  final promptItems = <PromptTemplate>[];
  final revisions = <(int, int, int), List<ArtifactRevision>>{};
  @override
  Future<List<PromptTemplate>> prompts() async => [...promptItems];
  @override
  Future<PromptTemplate> savePrompt(int? id, String title, String body) async {
    final result = PromptTemplate(
      id ?? ((promptItems.lastOrNull?.id ?? 0) + 1),
      title,
      body,
    );
    promptItems.removeWhere((item) => item.id == id);
    promptItems.add(result);
    return result;
  }

  @override
  Future<void> deletePrompt(int id) async =>
      promptItems.removeWhere((item) => item.id == id);
  @override
  Future<List<ArtifactRevision>> artifactVersions(
    int chat,
    int turn,
    int block,
  ) async => [...?revisions[(chat, turn, block)]];
  @override
  Future<ArtifactRevision> saveArtifactVersion(
    int chat,
    int turn,
    int block,
    String code,
  ) async {
    final items = revisions.putIfAbsent((chat, turn, block), () => []);
    final result = ArtifactRevision(items.length + 2, code, 0);
    items.add(result);
    return result;
  }

  final projectItems = <ChatProject>[];
  final memoryItems = <MemoryEntry>[];
  final shared = <int, List<ProjectFile>>{};
  bool memoryActive = false;
  @override
  Future<List<ChatProject>> projects() async => [...projectItems];
  @override
  Future<bool> memoryEnabled() async => memoryActive;
  @override
  Future<void> setMemoryEnabled(bool enabled) async => memoryActive = enabled;
  @override
  Future<List<MemoryEntry>> memories() async => [...memoryItems];
  @override
  Future<MemoryEntry> remember(String text) async {
    final entry = MemoryEntry(memoryItems.length + 1, text);
    memoryItems.add(entry);
    return entry;
  }

  @override
  Future<void> editMemory(int id, String text) async {
    final index = memoryItems.indexWhere((entry) => entry.id == id);
    memoryItems[index] = MemoryEntry(id, text);
  }

  @override
  Future<bool> forget(int id) async {
    final old = memoryItems.length;
    memoryItems.removeWhere((entry) => entry.id == id);
    return old != memoryItems.length;
  }

  @override
  Future<ChatProject> saveProject(
    int? id,
    String name,
    String instructions,
  ) async {
    final result = ChatProject(
      id ?? projectItems.length + 1,
      name,
      instructions,
    );
    projectItems.removeWhere((item) => item.id == id);
    projectItems.add(result);
    return result;
  }

  @override
  Future<void> deleteProject(int id) async {
    projectItems.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> moveThread(int id, int? projectId) async {
    final thread = items[id]!;
    items[id] = Thread(
      id,
      thread.title,
      thread.model,
      thread.keyId,
      projectId,
      thread.assistant,
      thread.parentId,
    );
  }

  @override
  Future<List<ProjectFile>> projectFiles(int project) async => [
    ...?shared[project],
  ];
  @override
  Future<void> addProjectFile(int project, Attachment file) async {
    (shared[project] ??= []).add(
      ProjectFile((shared[project]?.length ?? 0) + 1, file),
    );
  }

  @override
  Future<void> removeProjectFile(int id) async {
    for (final files in shared.values) {
      files.removeWhere((file) => file.id == id);
    }
  }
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
  AppPreferences preferences = const AppPreferences();
  @override
  Widget build(BuildContext context) => PreferencesScope(
    preferences: preferences,
    save: (next) async => setState(() => preferences = next),
    child: MaterialApp(
      locale: preferences.locale,
      supportedLocales: AppLanguage.locales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: Brand.theme(widget.dark ? Brightness.dark : Brightness.light),
      home: Conversation(
        keys: ring,
        saveKeys: (next) async => setState(() => ring = next),
        client: widget.client,
        history: Future.value(widget.store),
      ),
    ),
  );
}

/// A 1×1 PNG.
const pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Future<void> beginChat(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'محادثة جديدة'));
  await tester.pumpAndSettle();
}

Future<void> openHistory(WidgetTester tester, {bool fromChat = false}) async {
  final button = fromChat
      ? find.widgetWithText(ListTile, 'سجل المحادثات')
      : find.widgetWithText(TextButton, 'سجل المحادثات');
  if (fromChat) await openDrawerItem(tester, button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> openDrawerItem(WidgetTester tester, Finder item) async {
  await tester.tap(find.byType(DrawerButton));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    item,
    100,
    scrollable: find.descendant(
      of: find.byType(Drawer),
      matching: find.byType(Scrollable),
    ),
  );
}

Future<void> openSettingsItem(WidgetTester tester, String label) async {
  final more = find.byTooltip('المزيد');
  if (more.evaluate().isNotEmpty) {
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('الإعدادات'));
  } else {
    await tester.tap(find.byTooltip('الإعدادات'));
  }
  await tester.pumpAndSettle();
  final item = find.widgetWithText(ListTile, label);
  await tester.scrollUntilVisible(
    item,
    100,
    scrollable: find.descendant(
      of: find.byType(SettingsPage),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.tap(item);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'artifact edits preserve original and reopen the latest revision',
    (tester) async {
      final history = MemoryHistory();
      final thread = await history.append(
        null,
        'test-model',
        'test-key',
        Turn('assistant', 'original'),
      );
      final store = ArtifactRevisionStore(
        () => history.artifactVersions(thread.id, 0, 0),
        (code) => history.saveArtifactVersion(thread.id, 0, 0, code),
      );
      Widget page() => MaterialApp(
        home: ArtifactPage(
          const Artifact('original', 'text'),
          revisionStore: store,
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('تعديل Artifact'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'edited');
      await tester.tap(find.text('حفظ إصدار'));
      await tester.pumpAndSettle();
      expect(find.text('edited'), findsOneWidget);
      expect((await store.load()).single.number, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text('edited'), findsOneWidget);
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('الإصدار 1').last);
      await tester.pumpAndSettle();
      expect(find.text('original'), findsOneWidget);
      await tester.tap(find.text('استعادة الإصدار'));
      await tester.pumpAndSettle();
      expect((await store.load()).map((item) => item.code), [
        'edited',
        'original',
      ]);
    },
  );

  testWidgets(
    'prompt template inserts filled variables into the draft route result',
    (tester) async {
      final history = MemoryHistory();
      await history.savePrompt(
        null,
        'Explain topic',
        'Explain {{topic}} in {{language}}.',
      );
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await Navigator.push<String>(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            PromptLibraryPage(history, canInsert: true),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Explain topic'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'topic'),
        'Flutter',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'language'),
        'Arabic',
      );
      await tester.tap(find.text('إدراج'));
      await tester.pumpAndSettle();
      expect(result, 'Explain Flutter in Arabic.');
      await history.deleteAllThreads();
      expect((await history.prompts()).single.title, 'Explain topic');
    },
  );

  testWidgets('first launch accepts and saves the pasted key', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const ChatApp());
    expect(find.byType(BrandLogo), findsOneWidget);
    expect(find.byType(KeyForm), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(KeyForm), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(KeyForm), findsOneWidget);
    await tester.ensureVisible(find.text('حفظ ومتابعة'));
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pump();
    expect(find.text('ألصق مفتاح API صالحاً.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, ' Claude ');
    await tester.enterText(find.byType(TextField).last, '  example-key  ');
    await tester.ensureVisible(find.text('حفظ ومتابعة'));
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

  testWidgets('chat search opens an old matching turn directly', (
    tester,
  ) async {
    final ring = Keyring.empty.add('Example', 'example-key');
    final store = MemoryHistory()
      ..items[1] = Thread(1, 'Saved thread', 'model-first', ring.active!.id)
      ..messages[1] = [
        for (var id = 1; id < 90; id++)
          Turn(
            'assistant',
            id == 12 ? 'Unique archived result' : 'Earlier item $id',
            id: id,
          ),
      ];
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response('{"data":[{"id":"model-first"}]}', 200);
    });
    await tester.pumpWidget(KeyHost(ring, client, store));
    await tester.pumpAndSettle();
    await openHistory(tester);
    await tester.tap(find.byTooltip('البحث في المحادثات'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Unique archived');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Saved thread'));
    await tester.pumpAndSettle();
    expect(find.text('Unique archived result').hitTestable(), findsOneWidget);
    expect(find.text('Earlier item 89').hitTestable(), findsNothing);
  });

  testWidgets('model picker skips key selection for a single saved key', (
    tester,
  ) async {
    final single = Keyring.empty.add('Example', 'example-key');
    final multiple = single.add('Second', 'another-key');
    final client = MockClient.streaming(
      (_, _) async => http.StreamedResponse(
        Stream.value(utf8.encode('{"data":[{"id":"model-first"}]}')),
        200,
      ),
    );
    for (final ring in [single, multiple]) {
      ModelTarget? target;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  target = await chooseTextModel(context, ring, client);
                },
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Open picker'));
        await tester.pump();
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(
        find.byType(DropdownButtonFormField<String>),
        findsNWidgets(ring.keys.length - 1),
      );
      final modelMenu = tester.widget<DropdownButton<String>>(
        find.widgetWithText(DropdownButton<String>, 'النماذج المتاحة'),
      );
      expect(modelMenu.items!.single.value, 'model-first');
      modelMenu.onChanged!('model-first');
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'اختيار'));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(target, (keyId: ring.active!.id, model: 'model-first'));
    }
  });

  testWidgets('comparison sends the same question to two selected models', (
    tester,
  ) async {
    final calls = <Json>[];
    final client = MockClient((request) async {
      if (request.url.path == '/v1/models') {
        return http.Response(
          '{"data":[{"id":"model-first"},{"id":"model-second"}]}',
          200,
        );
      }
      final body = jsonDecode(request.body) as Json;
      calls.add(body);
      return http.Response(
        jsonEncode({
          'content': [
            {'type': 'text', 'text': 'Answer from ${body['model']}'},
          ],
        }),
        200,
      );
    });
    await tester.pumpWidget(
      KeyHost(
        Keyring.empty.add('Example', 'example-key'),
        client,
        MemoryHistory(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('مقارنة النماذج'), findsNothing);
    await openDrawerItem(
      tester,
      find.widgetWithText(ListTile, 'مقارنة النماذج'),
    );
    await tester.tap(find.widgetWithText(ListTile, 'مقارنة النماذج'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Shared question');

    for (final id in ['model-first', 'model-second']) {
      await tester.tap(find.widgetWithText(ActionChip, 'إضافة نموذج'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(find.byType(TextField).last, id);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'اختيار'));
      await tester.pumpAndSettle();
    }

    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'قارن الإجابات'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(
      calls.map((call) => call['model']),
      unorderedEquals(['model-first', 'model-second']),
    );
    for (final body in calls) {
      final messages = body['messages'] as List<dynamic>;
      expect(messages, hasLength(1));
      expect(jsonEncode(messages.single), contains('Shared question'));
    }
    expect(find.text('Answer from model-first'), findsOneWidget);
    expect(find.text('Answer from model-second'), findsOneWidget);
  });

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
    await beginChat(tester);
    await tester.enterText(find.byType(TextField), 'first');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.textContaining('429'), findsOneWidget);
    await tester.tap(find.text('إعادة طلب الرد'));
    await tester.pumpAndSettle();
    expect(find.text('reply 2'), findsOneWidget);
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'محادثة جديدة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'second');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.text('reply 3'), findsOneWidget);
    await openHistory(tester, fromChat: true);
    await tester.tap(find.widgetWithText(ListTile, 'first'));
    await tester.pumpAndSettle();
    expect(find.text('reply 2'), findsOneWidget);
    expect(find.text('reply 3'), findsNothing);
    expect(store.messages[1], hasLength(2));
  });

  testWidgets(
    'a long saved chat keeps its transcript and reloads its summary',
    (tester) async {
      final store = MemoryHistory();
      final ring = Keyring.empty.add('Claude', 'example-key');
      final key = ring.active!;
      final filler = List.filled(175, 'تفاصيل').join(' ');
      const model = 'claude-test';
      const title = 'Archived chat';
      const summary = 'The old conversation agreed on a plan.';
      var thread = await store.append(
        null,
        model,
        key.id,
        const Turn('user', title),
      );
      thread = await store.append(
        thread,
        model,
        key.id,
        Turn('assistant', filler),
      );
      for (var i = 0; i < 8; i++) {
        thread = await store.append(
          thread,
          model,
          key.id,
          Turn('user', 'Q$i $filler'),
        );
        thread = await store.append(
          thread,
          model,
          key.id,
          Turn('assistant', 'A$i $filler'),
        );
      }
      final original = await store.turns(thread.id);
      var updates = 0;
      final replies = <String>[];
      final client = MockClient((request) async {
        if (request.url.path == '/v1/models') {
          return http.Response('{"data":[{"id":"claude-test"}]}', 200);
        }
        expect(request.url.path, '/v1/messages');
        final body = utf8.decode(request.bodyBytes);
        final String response;
        if (body.contains('Summarize the earlier conversation')) {
          updates++;
          response = summary;
        } else {
          replies.add(body);
          response = 'Reply ${replies.length}';
        }
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': response},
            ],
          }),
          200,
        );
      });
      await tester.runAsync(() async {
        await tester.pumpWidget(KeyHost(ring, client, store));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();

      Future<void> openSavedChat() async {
        final fromChat = find.byTooltip('الرئيسية').evaluate().isNotEmpty;
        await openHistory(tester, fromChat: fromChat);
        final item = find.widgetWithText(ListTile, title);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> sendFollowUp(String prompt, String reply) async {
        await tester.enterText(find.byType(TextField), prompt);
        await tester.tap(find.byTooltip('إرسال'));
        for (
          var frame = 0;
          frame < 30 && find.text(reply).evaluate().isEmpty;
          frame++
        ) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        await tester.pumpAndSettle();
      }

      await openSavedChat();
      await sendFollowUp('Continue the plan.', 'Reply 1');
      expect(find.text('Reply 1'), findsOneWidget);
      expect(updates, greaterThan(0));
      expect((await store.conversationSummary(thread.id))?.text, summary);
      expect(replies.single, contains(summary));
      expect(replies.single, isNot(contains(title)));
      final updatesAfterFirstReply = updates;

      await tester.tap(find.byTooltip('الرئيسية'));
      await tester.pumpAndSettle();
      await openSavedChat();
      await sendFollowUp('Proceed.', 'Reply 2');
      expect(find.text('Reply 2'), findsOneWidget);
      expect(updates, updatesAfterFirstReply);
      expect(replies.last, contains(summary));
      final saved = await store.turns(thread.id);
      expect(saved.take(original.length), original);
      expect(saved, hasLength(original.length + 4));
    },
  );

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

  testWidgets(
    'gateway settings switch to the selected service with its own key',
    (tester) async {
      final custom = Gateway.custom(
        'Other',
        'https://other.example.com/api/v1',
        GatewayProtocol.openai,
      )!;
      var ring = Keyring.empty.add('MW', 'example-mwapi');
      final first = ring.active!.id;
      ring = ring
          .add('Other key', 'example-other', gateway: custom)
          .select(first);
      final calls = <String, String?>{};
      final client = MockClient((request) async {
        calls[request.url.host] = request.headers['Authorization'];
        return http.Response('{"data":[{"id":"example-model"}]}', 200);
      });
      await tester.pumpWidget(KeyHost(ring, client, MemoryHistory()));
      await tester.pumpAndSettle();
      expect(calls['api.mwapi.dev'], 'Bearer example-mwapi');
      await openSettingsItem(tester, 'إعدادات البوابات');
      await tester.tap(find.text('Other · Other key'));
      await tester.pumpAndSettle();
      expect(calls['other.example.com'], 'Bearer example-other');
      expect(
        tester
            .widget<ListTile>(
              find.widgetWithText(ListTile, 'الرصيد والاستخدام'),
            )
            .enabled,
        isFalse,
      );
    },
  );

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
    await beginChat(tester);
    expect(find.text('claude-test'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hi');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(find.text('hello from claude'), findsOneWidget);

    // Add a second key from Settings.
    await openSettingsItem(tester, 'المفاتيح');
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('حذف (يلزم مفتاح واحد على الأقل)'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة مفتاح'));
    await tester.pumpAndSettle();
    expect(find.text('مفتاح 2'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'claude-key');
    await tester.ensureVisible(find.text('حفظ ومتابعة'));
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pumpAndSettle();
    expect(find.text('هذا المفتاح مضاف باسم «Claude».'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'صور');
    await tester.enterText(find.byType(TextField).last, 'openai-key');
    await tester.ensureVisible(find.text('حفظ ومتابعة'));
    await tester.tap(find.text('حفظ ومتابعة'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyForm), findsNothing);
    expect(
      tester.state<KeyHostState>(find.byType(KeyHost)).ring.active!.name,
      'صور',
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('gpt-5'), findsOneWidget);

    // A new chat with the image model.
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'محادثة جديدة'));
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
    expect(find.text('272'), findsOneWidget);
    expect(store.messages[2]!.last.attachment!.mime, 'image/png');

    // The first chat brings its own key back.
    await openHistory(tester, fromChat: true);
    await tester.tap(find.widgetWithText(ListTile, 'hi'));
    await tester.pumpAndSettle();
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
    await beginChat(tester);
    Future<void> openRename() async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تسمية'));
      await tester.pumpAndSettle();
    }

    await openSettingsItem(tester, 'المفاتيح');
    await openRename();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('تسمية المفتاح'), findsNothing);
    await openRename();
    await tester.enterText(find.byType(TextField).last, 'Claude');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Claude'), findsOneWidget);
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
    const app = MethodChannel('mwapi/app');
    messenger.setMockMethodCallHandler(app, (_) async => '1.2.3 (45)');
    addTearDown(() => messenger.setMockMethodCallHandler(app, null));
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
      await beginChat(tester);
      expect(find.text('شو حابب تسأل؟'), findsOneWidget);
      await tester.tap(find.byType(DrawerButton));
      await tester.pumpAndSettle();
      expect(find.text('MWAPI'), findsOneWidget);
      expect(find.byType(BrandLogo), findsWidgets);
      expect(find.text('بواسطة m.alloboany'), findsOneWidget);
      expect(find.text('رقم النسخة 1.2.3 (45)'), findsOneWidget);
      expect(find.text('الذاكرة'), findsNothing);
      expect(find.text('المفاتيح'), findsNothing);
      expect(find.text('إعدادات البوابات'), findsNothing);
      await tester.tap(find.text('بواسطة m.alloboany'));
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
        'لا يمكن إرسال هذا النوع من الملفات. أرسل PDF أو Word (docx) أو Excel (xlsx) أو CSV أو ملفاً نصياً أو صورة.';
    expect(
      () => readFile(
        'song.mp3',
        Uint8List.fromList([0x49, 0x44, 0x33, 4, 0, 0xff, 0xfe]),
      ),
      refused(unsupported),
    );
    expect(
      () => readFile('sheet.xlsx', docx('')),
      refused('تعذّرت قراءة ملف Excel (xlsx).'),
    );
    expect(
      () => readFile('empty.docx', docx('<w:p/>')),
      refused('لم أجد نصاً في مستند Word.'),
    );
    expect(
      () => readFile(
        'big.txt',
        Uint8List(maxTextBytes + 1)..fillRange(0, maxTextBytes + 1, 0x61),
      ),
      refused('نص الملف أطول من 2 ميغابايت. أرسل جزءاً منه أو لخّصه.'),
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
    await beginChat(tester);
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

  testWidgets('OCR banner preserves the draft and previews Arabic text', (
    tester,
  ) async {
    const channel = MethodChannel('mwapi/files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'renderOcrPages') {
        return {
          'pages': [base64Decode(pixel)],
          'total': 1,
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const transcript = 'النص الم[…]وع';
    final response = Completer<http.Response>();
    final store = MemoryHistory();
    var requests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/models') {
        return http.Response('{"data":[{"id":"claude-test"}]}', 200);
      }
      requests++;
      expect(request.body, contains('keep its readable letters'));
      return response.future;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Conversation(
          keys: Keyring.empty.add('Claude', 'k'),
          saveKeys: (_) async {},
          client: client,
          history: Future.value(store),
          pickFile: () async => readFile('scan.pdf', bytesOf('%PDF-1.7 test')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await beginChat(tester);
    final field = find.byType(TextField);
    final banner = find.widgetWithText(FilledButton, 'استخراج النص (OCR)');
    expect(banner, findsNothing);
    await tester.enterText(field, 'راجع النص');
    await tester.tap(find.byTooltip('إرفاق'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ملف'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(banner).bottom,
      lessThan(tester.getTopLeft(field).dy),
    );
    await tester.tap(banner);
    await tester.pump();
    expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);
    response.complete(
      http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': transcript},
            ],
          }),
        ),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'راجع النص');
    expect(banner, findsNothing);
    await tester.tap(find.text('النص المستخرج'));
    await tester.pumpAndSettle();
    expect(find.textContaining(transcript), findsOneWidget);
    expect(find.textContaining('أجزاء تعذّرت قراءتها'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'استخدام'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'راجع النص\n\n--- Page 1 ---\n$transcript',
    );
    expect(requests, 1);
    expect(store.items, isEmpty);
  });

  testWidgets('a key with a stray Arabic letter is refused', (tester) async {
    String? saved;
    await tester.pumpWidget(
      MaterialApp(home: KeyForm((name, key, gateway) async => saved = key)),
    );
    await tester.enterText(find.byType(TextField).last, 'sk-test939و');
    await tester.ensureVisible(find.text('حفظ ومتابعة'));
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
    expect(find.byType(TextField), findsNothing);
    await openHistory(tester);
    await tester.tap(find.widgetWithText(ListTile, 'old'));
    await tester.pumpAndSettle();
    final host = tester.state<KeyHostState>(find.byType(KeyHost));
    expect(host.ring.active!.name, 'main');
    expect(host.ring.active!.model, 'claude-old');
    expect(host.ring.keys.last.model, isEmpty);
  });

  testWidgets(
    'web mode toggles and the reply is displayed before SSE finishes',
    (tester) async {
      final chunks = StreamController<List<int>>();
      final store = MemoryHistory();
      final client = MockClient.streaming((request, body) async {
        if (request.url.path == '/v1/models') {
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"data":[{"id":"claude-test"}]}')),
            200,
          );
        }
        final json = jsonDecode(await body.bytesToString()) as Json;
        expect(json['stream'], true);
        expect(
          (json['tools'] as List).map((tool) => tool['name']),
          isNot(contains('web_search')),
        );
        expect(
          (json['tools'] as List).map((tool) => tool['name']),
          contains('run_code'),
        );
        return http.StreamedResponse(
          chunks.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });
      await tester.pumpWidget(
        KeyHost(Keyring.empty.add('Claude', 'key'), client, store),
      );
      await tester.pumpAndSettle();
      await beginChat(tester);
      await tester.tap(find.byTooltip('المزيد'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ويب تلقائي'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إيقاف الويب'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('المزيد'));
      await tester.pumpAndSettle();
      expect(find.text('الويب متوقف'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'hi');
      await tester.tap(find.byTooltip('إرسال'));
      await tester.pump();
      void event(Json data) =>
          chunks.add(utf8.encode('data: ${jsonEncode(data)}\n\n'));
      event({
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      });
      event({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'First part'},
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('First part'), findsOneWidget);
      expect(find.textContaining('إيقاف'), findsOneWidget);
      expect(store.messages[1], hasLength(1));
      event({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': ' complete'},
      });
      event({'type': 'content_block_stop', 'index': 0});
      event({'type': 'message_stop'});
      unawaited(chunks.close());
      await tester.pumpAndSettle();
      expect(find.text('First part complete'), findsOneWidget);
      expect(store.messages[1]!.last.text, 'First part complete');
    },
  );

  testWidgets('memory and project management contribute to a conversation', (
    tester,
  ) async {
    final store = MemoryHistory()..memoryActive = true;
    Json? requestBody;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/models') {
        return http.Response('{"data":[{"id":"claude-test"}]}', 200);
      }
      requestBody = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
      return http.Response('{"content":[{"type":"text","text":"done"}]}', 200);
    });
    await tester.pumpWidget(
      KeyHost(Keyring.empty.add('Claude', 'key'), client, store),
    );
    await tester.pumpAndSettle();
    await openSettingsItem(tester, 'الذاكرة');
    await tester.tap(find.text('إضافة معلومة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Prefers examples');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('Prefers examples'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openDrawerItem(tester, find.byTooltip('مشروع جديد'));
    await tester.tap(find.byTooltip('مشروع جديد'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'My project');
    await tester.enterText(find.byType(TextField).last, 'Use concise Arabic.');
    await tester.tap(find.text('حفظ المشروع'));
    await tester.pumpAndSettle();
    expect(store.projectItems.single.name, 'My project');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openDrawerItem(tester, find.text('My project'));
    await tester.tap(find.text('My project'));
    await tester.pumpAndSettle();
    expect(find.text('إعدادات المشروع'), findsOneWidget);
    expect(find.text('الملفات المشتركة'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openDrawerItem(tester, find.byTooltip('محادثة جديدة في My project'));
    await tester.tap(find.byTooltip('محادثة جديدة في My project'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.tap(find.byTooltip('إرسال'));
    await tester.pumpAndSettle();
    expect(requestBody!['system'], contains('Use concise Arabic.'));
    expect(requestBody!['system'], contains('Prefers examples'));
    expect(store.items.values.single.projectId, store.projectItems.single.id);
  });

  testWidgets('reply counters are stacked beside the RTL reply actions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var ring = Keyring.empty.add('Example', 'test-key');
    ring = ring.setModel(ring.active!.id, 'test-model');
    final history = MemoryHistory();
    final thread = await history.append(
      null,
      'test-model',
      ring.active!.id,
      const Turn('user', 'Usage question'),
    );
    await history.append(
      thread,
      'test-model',
      ring.active!.id,
      const Turn('assistant', 'Usage reply', input: 1234, output: 567),
    );
    final client = MockClient(
      (_) async => http.Response('{"data":[{"id":"test-model"}]}', 200),
    );
    await tester.pumpWidget(KeyHost(ring, client, history));
    await tester.pumpAndSettle();
    await openHistory(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Usage question'));
    await tester.pumpAndSettle();

    final input = tester.getRect(find.byIcon(Icons.north_rounded));
    final output = tester.getRect(find.byIcon(Icons.south_rounded));
    final bookmark = tester.getRect(
      find.widgetWithIcon(IconButton, Icons.bookmark_add_outlined).last,
    );
    final copy = tester.getRect(find.byType(CopyButton));
    expect(input.top, lessThan(output.top));
    expect(input.right, output.right);
    expect(input.left, greaterThan(bookmark.right));
    expect(copy.right, bookmark.right);
    expect(
      input.expandToInclude(output).center.dy,
      closeTo(bookmark.expandToInclude(copy).center.dy, 1),
    );
    expect(tester.widget<Text>(find.text('1234')).style?.fontSize, 10);
    expect(find.text('567'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch and regenerate wait for explicit confirmation', (
    tester,
  ) async {
    final store = MemoryHistory();
    final ring = Keyring.empty.add('Claude', 'test-key');
    final source = await store.append(
      null,
      'claude-test',
      ring.active!.id,
      const Turn('user', 'Question'),
    );
    await store.append(
      source,
      'claude-test',
      ring.active!.id,
      const Turn('assistant', 'Original'),
    );
    var requests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/models') {
        return http.Response('{"data":[{"id":"claude-test"}]}', 200);
      }
      requests++;
      return http.Response(
        '{"content":[{"type":"text","text":"Regenerated"}]}',
        200,
      );
    });
    await tester.pumpWidget(KeyHost(ring, client, store));
    await tester.pumpAndSettle();
    await openHistory(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Question'));
    await tester.pumpAndSettle();
    final regenerate = find.byTooltip('إعادة توليد الرد في فرع جديد');
    await tester.tap(regenerate);
    await tester.pumpAndSettle();
    expect(find.text('إعادة توليد الرد؟'), findsOneWidget);
    expect(store.items, hasLength(1));
    expect(requests, 0);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('Original'), findsOneWidget);

    await tester.tap(regenerate);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'إعادة التوليد'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(find.text('Regenerated'), findsOneWidget);
    expect(requests, 1);
    expect(store.items, hasLength(2));
    expect(store.messages[source.id]!.last.text, 'Original');

    final branch = find.byTooltip('إنشاء فرع هنا').last;
    await tester.tap(branch);
    await tester.pumpAndSettle();
    expect(find.text('إنشاء فرع هنا؟'), findsOneWidget);
    expect(store.items, hasLength(2));
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(store.items, hasLength(2));
    await tester.tap(branch);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'إنشاء فرع'));
    await tester.pumpAndSettle();
    expect(store.items, hasLength(3));
    expect(store.messages.values.last.last.text, 'Regenerated');
    expect(requests, 1);
  });

  testWidgets('temporary chats isolate history and memory in both scopes', (
    tester,
  ) async {
    final store = MemoryHistory()..memoryActive = true;
    await store.remember('Saved preference');
    final project = await store.saveProject(
      null,
      'Atlas',
      'Use Atlas instructions',
    );
    await store.addProjectFile(
      project.id,
      readFile('notes.txt', bytesOf('Shared reference')),
    );
    final bodies = <Json>[];
    final client = MockClient((request) async {
      if (request.url.path == '/v1/models') {
        return http.Response('{"data":[{"id":"claude-test"}]}', 200);
      }
      bodies.add(jsonDecode(request.body) as Json);
      return http.Response('{"content":[{"type":"text","text":"done"}]}', 200);
    });
    await tester.pumpWidget(
      KeyHost(Keyring.empty.add('Claude', 'key'), client, store),
    );
    await tester.pumpAndSettle();

    Future<void> sendText(String prompt) async {
      await tester.enterText(find.byType(TextField), prompt);
      await tester.tap(find.byTooltip('إرسال'));
      await tester.pumpAndSettle();
      expect(find.text('done'), findsOneWidget);
    }

    final field = find.byType(TextField);
    final enableTemporary = find.byTooltip('تحويل إلى محادثة مؤقتة');
    final disableTemporary = find.byTooltip('إيقاف المحادثة المؤقتة');
    final banner = find.textContaining('محادثة مؤقتة. تُحذف');
    final newChat = find.widgetWithText(FilledButton, 'محادثة جديدة');
    final temporaryChat = find.widgetWithText(FilledButton, 'محادثة مؤقتة');
    final history = find.widgetWithText(TextButton, 'سجل المحادثات');
    expect(tester.getTopLeft(newChat).dy, tester.getTopLeft(temporaryChat).dy);
    expect(
      tester.getCenter(find.byType(BrandLogo)).dy,
      lessThan(tester.getCenter(newChat).dy),
    );
    expect(
      tester.getCenter(history).dy,
      greaterThan(tester.getCenter(newChat).dy),
    );
    await tester.tap(temporaryChat);
    await tester.pumpAndSettle();
    expect(banner, findsOneWidget);
    await tester.tap(find.byTooltip('الرئيسية'));
    await tester.pumpAndSettle();
    await beginChat(tester);
    await tester.enterText(field, 'Remember general private fact');
    await tester.tap(enableTemporary);
    await tester.pumpAndSettle();
    expect(banner, findsOneWidget);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Remember general private fact',
    );
    await tester.tap(disableTemporary);
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
    await tester.tap(enableTemporary);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('إرسال'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(enableTemporary, findsNothing);
    expect(disableTemporary, findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('done'), findsOneWidget);
    expect(banner, findsOneWidget);
    expect(store.items, isEmpty);
    expect(store.messages, isEmpty);
    expect(bodies.last['system'], isNot(contains('Saved preference')));
    expect(
      jsonEncode(bodies.last['tools']),
      isNot(contains('remember_memory')),
    );
    await tester.tap(find.byTooltip('الرئيسية'));
    await tester.pumpAndSettle();
    expect(find.text('Remember general private fact'), findsNothing);

    await openDrawerItem(tester, find.byTooltip('محادثة مؤقتة في Atlas'));
    await tester.tap(find.byTooltip('محادثة مؤقتة في Atlas'));
    await tester.pumpAndSettle();
    await sendText('Remember project private fact');
    expect(store.items, isEmpty);
    expect(store.messages, isEmpty);
    expect(store.memoryItems.single.text, 'Saved preference');
    expect(bodies.last['system'], contains('Use Atlas instructions'));
    expect(jsonEncode(bodies.last['messages']), contains('Shared reference'));
    expect(bodies.last['system'], isNot(contains('Saved preference')));
    expect(
      jsonEncode(bodies.last['tools']),
      isNot(contains('remember_memory')),
    );

    await tester.tap(find.byTooltip('الرئيسية'));
    await tester.pumpAndSettle();
    await openDrawerItem(tester, find.byTooltip('محادثة جديدة في Atlas'));
    await tester.tap(find.byTooltip('محادثة جديدة في Atlas'));
    await tester.pumpAndSettle();
    expect(enableTemporary, findsOneWidget);
    await sendText('Normal project message');
    expect(enableTemporary, findsNothing);
    expect(store.items.values.single.projectId, project.id);
    expect(store.messages.values.single, hasLength(2));
    expect(bodies.last['system'], contains('Saved preference'));
    expect(jsonEncode(bodies.last['tools']), contains('remember_memory'));
    expect(jsonEncode(bodies.last), isNot(contains('private fact')));
  });

  testWidgets(
    'delete one chat and then clear all without deleting project data',
    (tester) async {
      final store = MemoryHistory()..memoryActive = true;
      await store.remember('Preference');
      final project = await store.saveProject(null, 'Atlas', '');
      await store.addProjectFile(
        project.id,
        readFile('notes.txt', bytesOf('Reference')),
      );
      final ring = Keyring.empty.add('Claude', 'key');
      await store.append(
        null,
        'claude-test',
        ring.active!.id,
        const Turn('user', 'General chat'),
      );
      await store.append(
        null,
        'claude-test',
        ring.active!.id,
        const Turn('user', 'Project chat'),
        projectId: project.id,
      );
      final client = MockClient(
        (_) async => http.Response('{"data":[{"id":"claude-test"}]}', 200),
      );
      await tester.pumpWidget(KeyHost(ring, client, store));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);

      await openHistory(tester);
      final delete = find.byTooltip('حذف General chat');
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(store.items, hasLength(2));
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
      await tester.pumpAndSettle();
      expect(store.items.values.single.title, 'Project chat');
      expect(store.messages, hasLength(1));
      expect(find.text('General chat'), findsNothing);
      expect(find.text('Project chat'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await openSettingsItem(tester, 'حذف جميع المحادثات');
      await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
      await tester.pumpAndSettle();
      expect(store.items, isEmpty);
      expect(store.messages, isEmpty);
      expect(store.projectItems.single.id, project.id);
      expect(store.shared[project.id], hasLength(1));
      expect(store.memoryItems.single.text, 'Preference');
      expect(find.text('Project chat'), findsNothing);
      await tester.tap(find.byType(DrawerButton));
      await tester.pumpAndSettle();
      expect(find.text('Atlas'), findsOneWidget);
    },
  );

  test('preferences round trip and invalid values fall back to defaults', () {
    final preferences = AppPreferences.decode(
      const AppPreferences(
        language: 'en',
        dictationLanguage: 'en-US',
        readingLanguage: 'ar',
      ).encode(),
    );
    expect(preferences.language, 'en');
    expect(preferences.dictationLanguage, 'en-US');
    expect(preferences.readingLanguage, 'ar');
    expect(AppPreferences.decode('invalid').language, 'ar');
    expect(
      AppPreferences.decode('{"language":"xx","readingLanguage":"xx"}')
          .readingLanguage,
      'auto',
    );
    expect(translate('مراجع الملفات (4)', 'en'), 'File references (4)');
    expect(
      translate(
        'بلغت حد الاستخدام. حاول لاحقاً.\nGET /v1/usage (HTTP 429)',
        'en',
      ),
      'Usage limit reached. Try again later.\nGET /v1/usage (HTTP 429)',
    );
  });

  test(
    'interface locales survive saved preferences and render placeholders',
    () {
      final settings = {
        AppLanguage.arabic: 'الإعدادات',
        AppLanguage.english: 'Settings',
        AppLanguage.spanish: 'Configuración',
        AppLanguage.portuguese: 'Configurações',
        AppLanguage.french: 'Paramètres',
        AppLanguage.indonesian: 'Pengaturan',
        AppLanguage.hindi: 'सेटिंग',
        AppLanguage.chinese: '设置',
      };
      for (final entry in settings.entries) {
        final language = entry.key;
        final stored = AppPreferences(language: language.tag).encode();
        final restored = AppPreferences.decode(stored);
        expect(restored.locale, language.locale);
        final strings = lookupAppLocalizations(restored.locale);
        expect(strings.settings, entry.value);
        expect(strings.newChatIn('Atlas'), contains('Atlas'));
      }
      expect(translate('مراجع الملفات (4)', 'zh-Hans'), '文件引用（4）');
    },
  );

  testWidgets(
    'settings switches locale, shows version and opens usage and voice',
    (tester) async {
      const app = MethodChannel('mwapi/app');
      const voice = MethodChannel('mwapi/voice');
      final messenger = tester.binding.defaultBinaryMessenger;
      final voiceCalls = <String>[];
      messenger.setMockMethodCallHandler(app, (_) async => '1.4.0 (6)');
      messenger.setMockMethodCallHandler(voice, (call) async {
        voiceCalls.add(call.method);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(app, null);
        messenger.setMockMethodCallHandler(voice, null);
      });
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add(request.url.path);
        return request.url.path == '/v1/usage'
            ? http.Response('{"balance":25}', 200)
            : http.Response('{"data":[{"id":"claude-test"}]}', 200);
      });
      await tester.pumpWidget(
        KeyHost(Keyring.empty.add('Claude', 'key'), client, MemoryHistory()),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('الرصيد والاستخدام'), findsNothing);
      expect(
        Directionality.of(tester.element(find.text('محادثة جديدة'))),
        TextDirection.rtl,
      );
      await tester.tap(find.byTooltip('الإعدادات'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English').last);
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('Settings'))),
        TextDirection.ltr,
      );
      await tester.tap(find.text('Balance and usage'));
      await tester.pumpAndSettle();
      expect(requests, contains('/v1/usage'));
      expect(find.text('Wallet balance'), findsOneWidget);
      expect(find.text('25.0000 USD'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Voice and speech'));
      await tester.pumpAndSettle();
      expect(find.text('Dictation language'), findsOneWidget);
      expect(find.text('Read-aloud language'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('English').last);
      await tester.pumpAndSettle();
      final host = tester.state<KeyHostState>(find.byType(KeyHost));
      expect(host.preferences.dictationLanguage, 'en-US');
      await tester.ensureVisible(find.text('Open speech settings'));
      await tester.tap(find.text('Open speech settings'));
      await tester.pumpAndSettle();
      expect(voiceCalls, contains('openTtsSettings'));

      await tester.scrollUntilVisible(find.text('Version 1.4.0 (6)'), 150);
      expect(find.text('By m.alloboany'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('New chat'), findsOneWidget);
      expect(find.text('Temporary chat'), findsOneWidget);
      await tester.tap(find.text('New chat'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Send'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.byType(TextField))),
        TextDirection.ltr,
      );
    },
  );

  test('artifact HTML has an isolated local preview policy', () {
    final source =
        '<html><head><meta http-equiv="refresh" content="0;url=https://example.com"><base href="https://example.com/"></head><body><button onclick="alert(1)">Test</button></body></html>';
    final wrapper = html.parse(isolatedArtifactHtml(source));
    final frame = wrapper.querySelector('iframe')!;
    expect(frame.attributes['sandbox'], 'allow-scripts');
    final document = html.parse(frame.attributes['srcdoc']);
    expect(document.querySelector('base'), isNull);
    expect(document.querySelector('meta[http-equiv=refresh]'), isNull);
    expect(
      document
          .querySelector('meta[http-equiv=Content-Security-Policy]')!
          .attributes['content'],
      contains("connect-src 'none'"),
    );
    expect(document.querySelector('button')!.attributes['onclick'], 'alert(1)');
    expect(Artifact(source, 'html').extension, 'html');
  });

  test('spoken replies preserve prose and split long utterances', () {
    expect(
      spokenText(
        'Hello **world** [link](https://example.com)\n```dart\nprint(1);\n```',
      ),
      'Hello world link',
    );
    final text = List.filled(1500, 'word').join(' ');
    final parts = speechChunks(text);
    expect(parts.join(' '), text);
    expect(parts.every((part) => part.length <= 3000), true);
  });

  testWidgets('dictation enters the recognized text in the composer', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('mwapi/voice');
    int? id;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'listen') {
        id = (call.arguments as Map)['id'] as int;
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final client = MockClient(
      (_) async => http.Response('{"data":[{"id":"claude-test"}]}', 200),
    );
    await tester.pumpWidget(
      KeyHost(Keyring.empty.add('Claude', 'key'), client, MemoryHistory()),
    );
    await tester.pumpAndSettle();
    await beginChat(tester);
    await tester.tap(find.byTooltip('إملاء صوتي'));
    await tester.pumpAndSettle();
    expect(id, isNotNull);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('final', {'id': id, 'text': 'مرحبا'}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'مرحبا',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  for (final temporary in [false, true]) {
    testWidgets(
      'full-screen voice continues and follows history policy (temporary: $temporary)',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        const channel = MethodChannel('mwapi/voice');
        final listenIds = <int>[];
        final spokenReplies = <String>[];
        final playback = Completer<bool>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'listen':
              listenIds.add((call.arguments as Map)['id'] as int);
              return true;
            case 'speak':
              spokenReplies.add((call.arguments as Map)['text'] as String);
              return playback.future;
            default:
              return null;
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final bodies = <Json>[];
        final client = MockClient.streaming((request, body) async {
          if (request.url.path == '/v1/models') {
            return http.StreamedResponse(
              Stream.value(utf8.encode('{"data":[{"id":"claude-test"}]}')),
              200,
            );
          }
          bodies.add(jsonDecode(await body.bytesToString()) as Json);
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                '{"content":[{"type":"text","text":"A spoken reply."}]}',
              ),
            ),
            200,
          );
        });
        final store = MemoryHistory();
        var ring = Keyring.empty.add('Example', 'test-key');
        ring = ring.setModel(ring.active!.id, 'claude-test');
        await tester.runAsync(() async {
          await tester.pumpWidget(KeyHost(ring, client, store));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();
        await beginChat(tester);
        if (temporary) {
          await tester.tap(find.byTooltip('تحويل إلى محادثة مؤقتة'));
          await tester.pumpAndSettle();
        }
        final composer = find.byType(TextField);
        await tester.enterText(composer, 'Unsent draft');
        await tester.tap(find.byTooltip('فتح المحادثة الصوتية'));
        await tester.pumpAndSettle();
        expect(composer, findsNothing);
        expect(find.text('Unsent draft'), findsNothing);
        expect(
          find.text('محادثة صوتية مؤقتة'),
          temporary ? findsOneWidget : findsNothing,
        );
        expect(listenIds, isEmpty);

        await tester.tap(find.byTooltip('بدء المحادثة الصوتية'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('جارٍ الاستماع…'), findsOneWidget);
        final firstListen = listenIds.single;
        await tester.runAsync(() async {
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('final', {
                'id': firstListen,
                'text': 'Spoken question',
              }),
            ),
            (_) {},
          );
          await Future<void>.delayed(Duration.zero);
        });
        for (var frame = 0; frame < 10 && spokenReplies.isEmpty; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        await tester.pump();
        expect(find.text('Spoken question'), findsNothing);
        expect(find.text('A spoken reply.'), findsNothing);
        expect(composer, findsNothing);
        expect(spokenReplies, ['A spoken reply.']);
        expect(
          jsonEncode(bodies.single['messages']),
          contains('Spoken question'),
        );
        expect(
          jsonEncode(bodies.single['messages']),
          isNot(contains('Unsent draft')),
        );

        await tester.runAsync(() async {
          playback.complete(true);
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pump();
        expect(listenIds, hasLength(2));
        expect(find.text('جارٍ الاستماع…'), findsOneWidget);

        if (temporary) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.byTooltip('العودة إلى المحادثة'));
        }
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(composer).controller!.text,
          'Unsent draft',
        );
        expect(
          find.descendant(
            of: find.byType(SelectableText),
            matching: find.text('Spoken question'),
          ),
          findsOneWidget,
        );
        expect(find.text('A spoken reply.'), findsOneWidget);
        if (temporary) {
          expect(store.messages, isEmpty);
          await tester.tap(find.byTooltip('الرئيسية'));
          await tester.pumpAndSettle();
          expect(find.text('Spoken question'), findsNothing);
          expect(store.items, isEmpty);
        } else {
          expect(store.messages.values.single.map((turn) => turn.text), [
            'Spoken question',
            'A spoken reply.',
          ]);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'missing Android voice offers setup and retries after installation',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('mwapi/voice');
      final calls = <String>[];
      var installed = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'speak':
            if (!installed) {
              throw PlatformException(
                code: 'language_missing',
                message: 'ملفات الصوت غير مثبتة.',
              );
            }
            return true;
          case 'openTtsSettings':
            return true;
          case 'installTtsData':
            installed = true;
            return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final ring = Keyring.empty.add('Claude', 'key');
      final store = MemoryHistory();
      final thread = await store.append(
        null,
        'claude-test',
        ring.active!.id,
        const Turn('user', 'مرحبا'),
      );
      await store.append(
        thread,
        'claude-test',
        ring.active!.id,
        const Turn('assistant', 'أهلاً وسهلاً'),
      );
      final client = MockClient(
        (_) async => http.Response('{"data":[{"id":"claude-test"}]}', 200),
      );
      await tester.pumpWidget(KeyHost(ring, client, store));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await openHistory(tester);
      await tester.tap(find.widgetWithText(ListTile, 'مرحبا'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('قراءة الرد صوتياً'));
      await tester.pumpAndSettle();
      final help = find.text('إعداد الصوت وتحميل اللغة');
      expect(help, findsOneWidget);
      await tester.tap(help);
      await tester.pumpAndSettle();
      expect(find.text('إعداد الصوت العربي'), findsOneWidget);
      await tester.ensureVisible(find.text('فتح إعدادات النطق'));
      await tester.tap(find.text('فتح إعدادات النطق'));
      await tester.pumpAndSettle();
      expect(calls, contains('openTtsSettings'));
      await tester.tap(help);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('تثبيت بيانات الصوت'));
      await tester.tap(find.text('تثبيت بيانات الصوت'));
      await tester.pumpAndSettle();
      expect(calls, contains('installTtsData'));
      await tester.tap(find.byTooltip('قراءة الرد صوتياً'));
      await tester.pumpAndSettle();
      expect(help, findsNothing);
      expect(calls.where((method) => method == 'speak').length, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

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
    await beginChat(tester);
    await openSettingsItem(tester, 'المفاتيح');
    expect(
      find.text('في المفتاح أحرف غير صالحة. احذفه وأضفه من جديد.'),
      findsOneWidget,
    );
  });
}
