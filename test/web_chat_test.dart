import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/web_tools.dart';
import 'package:mwapi_chat/workspace.dart';

http.StreamedResponse sse(List<Object> events) {
  final bytes = utf8.encode(
    events
        .map(
          (event) => 'data: ${event is String ? event : jsonEncode(event)}\n\n',
        )
        .join(),
  );
  return http.StreamedResponse(
    Stream.fromIterable([
      for (var i = 0; i < bytes.length; i += 7)
        bytes.sublist(i, min(i + 7, bytes.length)),
    ]),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

const sourceUrl = 'https://example.com/article';

WebTools webReader(List<Uri> visited) => WebTools(
  clientFactory: () => MockClient((request) async {
    visited.add(request.url);
    expect(request.headers['Authorization'], isNull);
    if (request.url.host == 'html.duckduckgo.com') {
      expect(request.url.queryParameters['q'], 'flutter');
      return http.Response(
        '''<div class="result"><a class="result__a"
      href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Farticle">Flutter update</a>
      <a class="result__snippet">Version news</a></div>''',
        200,
        headers: {'content-type': 'text/html'},
      );
    }
    expect(request.url.toString(), sourceUrl);
    return http.Response(
      '''<title>Flutter release</title><article>New release!
    <script>hidden script</script></article>''',
      200,
      headers: {'content-type': 'text/html'},
    );
  }),
);

void main() {
  test('Claude streams tool arguments, searches, reads the URL and streams the final answer', () async {
    final visited = <Uri>[];
    final bodies = <Json>[];
    final texts = <String>[];
    final api = Mwapi(
      MockClient.streaming((request, body) async {
        expect(request.url.path, '/v1/messages');
        final json = jsonDecode(await body.bytesToString()) as Json;
        bodies.add(json);
        expect(json['stream'], true);
        final round = bodies.length;
        if (round <= 2) {
          final message = json['messages'] as List;
          if (round == 2) {
            final assistant = message[message.length - 2]['content'] as List;
            expect(assistant.single['input'], {'query': 'flutter'});
            final result = message.last['content'][0];
            expect(result['tool_use_id'], 'call1');
            expect(result['content'], contains(sourceUrl));
          }
          return sse([
            {
              'type': 'message_start',
              'message': {
                'usage': {'input_tokens': 10},
              },
            },
            {
              'type': 'content_block_start',
              'index': 0,
              'content_block': {
                'type': 'tool_use',
                'id': 'call$round',
                'name': round == 1 ? 'web_search' : 'web_fetch',
                'input': {},
              },
            },
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {
                'type': 'input_json_delta',
                'partial_json': round == 1
                    ? '{"query":"flut'
                    : '{"url":"https://example.com/',
              },
            },
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {
                'type': 'input_json_delta',
                'partial_json': round == 1 ? 'ter"}' : 'article"}',
              },
            },
            {'type': 'content_block_stop', 'index': 0},
            {
              'type': 'message_delta',
              'delta': {'stop_reason': 'tool_use'},
              'usage': {'output_tokens': 2},
            },
            {'type': 'message_stop'},
          ]);
        }
        final result = json['messages'].last['content'][0]['content'] as String;
        expect(result, contains('New release!'));
        expect(result, isNot(contains('hidden script')));
        return sse([
          {
            'type': 'message_start',
            'message': {
              'usage': {'input_tokens': 12},
            },
          },
          {
            'type': 'content_block_start',
            'index': 0,
            'content_block': {'type': 'text', 'text': ''},
          },
          {
            'type': 'content_block_delta',
            'index': 0,
            'delta': {'type': 'text_delta', 'text': 'أحدث '},
          },
          {
            'type': 'content_block_delta',
            'index': 0,
            'delta': {'type': 'text_delta', 'text': 'إصدار'},
          },
          {'type': 'content_block_stop', 'index': 0},
          {
            'type': 'message_delta',
            'delta': {'stop_reason': 'end_turn'},
            'usage': {'output_tokens': 3},
          },
          {'type': 'message_stop'},
        ]);
      }),
      'test-key',
      webTools: webReader(visited),
    );
    final turn = await api.reply(
      'claude-test',
      [const Turn('user', 'latest Flutter?')],
      webMode: WebMode.auto,
      onText: texts.add,
    );
    expect(turn.text, 'أحدث إصدار');
    expect(texts, containsAllInOrder(['أحدث ', 'أحدث إصدار']));
    expect(turn.input, 32);
    expect(turn.output, 7);
    expect(turn.sources.single.url, sourceUrl);
    expect(turn.sources.single.read, true);
    expect(Turn.fromRow(turn.toRow(1)).sources.single.title, 'Flutter release');
    expect(visited, hasLength(2));
  });

  test('OpenAI streams tool calls and sends matching tool results', () async {
    final seen = <Uri>[];
    var calls = 0;
    final api = Mwapi(
      MockClient.streaming((request, stream) async {
        final body = jsonDecode(await stream.bytesToString()) as Json;
        if (request.url.path == '/v1/messages') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                '{"error":{"message":"This group does not allow /v1/messages dispatch"}}',
              ),
            ),
            403,
          );
        }
        calls++;
        if (calls == 1) {
          expect(body['tools'][0]['type'], 'function');
          return sse([
            {
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      {
                        'index': 0,
                        'id': 'call_1',
                        'type': 'function',
                        'function': {
                          'name': 'web_search',
                          'arguments': '{"query":"flu',
                        },
                      },
                    ],
                  },
                },
              ],
            },
            {
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      {
                        'index': 0,
                        'function': {'arguments': 'tter"}'},
                      },
                    ],
                  },
                  'finish_reason': 'tool_calls',
                },
              ],
            },
            {
              'choices': [],
              'usage': {'prompt_tokens': 5, 'completion_tokens': 2},
            },
            '[DONE]',
          ]);
        }
        final messages = body['messages'] as List;
        expect(
          messages[messages.length -
              2]['tool_calls'][0]['function']['arguments'],
          '{"query":"flutter"}',
        );
        expect(messages.last['role'], 'tool');
        expect(messages.last['tool_call_id'], 'call_1');
        expect(messages.last['content'], contains(sourceUrl));
        return sse([
          {
            'choices': [
              {
                'delta': {'content': 'Found '},
              },
            ],
          },
          {
            'choices': [
              {
                'delta': {'content': 'it'},
                'finish_reason': 'stop',
              },
            ],
          },
          {
            'choices': [],
            'usage': {'prompt_tokens': 11, 'completion_tokens': 3},
          },
          '[DONE]',
        ]);
      }),
      'test-key',
      webTools: webReader(seen),
    );
    final reply = await api.reply('gpt-test', [
      const Turn('user', 'latest Flutter'),
    ], webMode: WebMode.auto);
    expect(reply.text, 'Found it');
    expect(reply.input, 16);
    expect(reply.output, 5);
    expect(reply.sources.single.url, sourceUrl);
  });

  test(
    'unsupported streaming and tools fall back without losing the user turn',
    () async {
      final bodies = <Json>[];
      final api = Mwapi(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Json;
          bodies.add(body);
          if (body['stream'] == true) {
            return http.Response(
              '{"error":{"message":"stream is not supported"}}',
              400,
            );
          }
          if (body.containsKey('tools')) {
            return http.Response(
              '{"error":{"message":"tools are not supported"}}',
              400,
            );
          }
          expect(body['messages'].single['content'][0]['text'], 'hello');
          return http.Response(
            '{"content":[{"type":"text","text":"hi"}]}',
            200,
          );
        }),
        'test-key',
      );
      final turn = await api.reply('model', [
        const Turn('user', 'hello'),
      ], webMode: WebMode.auto);
      expect(turn.text, 'hi');
      expect(turn.notice, contains('غير مدعوم'));
      expect(bodies, hasLength(3));
      await api.reply('model', [
        const Turn('user', 'hello'),
      ], webMode: WebMode.auto);
      expect(bodies, hasLength(4));
    },
  );

  test(
    'forced search works for text-only models and web off sends no tools',
    () async {
      final visited = <Uri>[];
      final api = Mwapi(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Json;
          if (body.containsKey('tools')) {
            return http.Response(
              '{"error":{"message":"tools are not supported"}}',
              400,
            );
          }
          final content = body['messages'].last['content'] as List;
          if (body.containsKey('system')) {
            expect(content.last['text'], contains(sourceUrl));
          }
          return http.Response(
            '{"content":[{"type":"text","text":"ok"}]}',
            200,
          );
        }),
        'test-key',
        webTools: webReader(visited),
      );
      final reply = await api.reply('model', [
        const Turn('user', 'flutter'),
      ], webMode: WebMode.always);
      expect(reply.sources.single.url, sourceUrl);
      await api.reply('model', [
        const Turn('user', 'flutter'),
      ], webMode: WebMode.off);
      expect(visited, hasLength(1));
    },
  );

  test('web reader refuses local URLs and redirects and sends Brave key to Brave only', () async {
    final requests = <http.Request>[];
    final reader = WebTools(
      braveKey: 'brave-key',
      clientFactory: () => MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'api.search.brave.com') {
          expect(request.headers['X-Subscription-Token'], 'brave-key');
          return http.Response(
            '{"web":{"results":[{"title":"A","url":"$sourceUrl","description":"A result"}]}}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.headers['X-Subscription-Token'], isNull);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://127.0.0.1/private'},
        );
      }),
    );
    final search = await reader.run('web_search', {'query': 'flutter'});
    expect(search.sources.single.url, sourceUrl);
    final local = await reader.run('web_fetch', {
      'url': 'https://192.168.1.1/test',
    });
    expect(local.failed, true);
    final redirected = await reader.run('web_fetch', {'url': sourceUrl});
    expect(redirected.failed, true);
    expect(requests, hasLength(2));
  });

  test('search automatically falls back from a blocked search engine', () async {
    final hosts = <String>[];
    final tools = WebTools(
      clientFactory: () => MockClient((request) async {
        hosts.add(request.url.host);
        expect(request.headers['Authorization'], isNull);
        if (request.url.host == 'html.duckduckgo.com') {
          return http.Response('search verification', 202);
        }
        expect(request.url.host, 'www.bing.com');
        expect(request.url.queryParameters['format'], 'rss');
        return http.Response(
          '<rss><channel><item><title>Flutter release</title><link>$sourceUrl</link><description>Release news</description></item></channel></rss>',
          200,
          headers: {'content-type': 'application/rss+xml'},
        );
      }),
    );
    final result = await tools.run('web_search', {'query': 'flutter'});
    expect(result.failed, false);
    expect(result.data['provider'], 'Bing RSS');
    expect(result.sources.single.url, sourceUrl);
    expect(hosts, ['html.duckduckgo.com', 'www.bing.com']);
  });

  test(
    'search reports real provider failures instead of fabricated results',
    () async {
      final tools = WebTools(
        clientFactory: () =>
            MockClient((request) async => http.Response('unavailable', 503)),
      );
      final result = await tools.run('web_search', {'query': 'flutter'});
      expect(result.searchUnavailable, true);
      expect(result.sources, isEmpty);
      expect(
        result.data['error'],
        allOf(contains('DuckDuckGo'), contains('Bing RSS'), contains('503')),
      );
    },
  );

  test(
    'memory tools work with web disabled and saved facts enter later context',
    () async {
      final saved = <MemoryEntry>[];
      final bodies = <Json>[];
      final api = Mwapi(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Json;
          bodies.add(body);
          expect((body['tools'] as List).map((tool) => tool['name']), [
            'remember_memory',
            'forget_memory',
          ]);
          if (bodies.length == 1) {
            return http.Response(
              '{"content":[{"type":"tool_use","id":"m1","name":"remember_memory","input":{"text":"Prefers Arabic examples"}}],"stop_reason":"tool_use"}',
              200,
            );
          }
          if (bodies.length == 2) {
            expect(body['messages'].last['content'][0]['tool_use_id'], 'm1');
            expect(
              body['messages'].last['content'][0]['content'],
              contains('Prefers Arabic examples'),
            );
          } else {
            expect(body['system'], contains('Prefers Arabic examples'));
          }
          return http.Response(
            '{"content":[{"type":"text","text":"ok"}]}',
            200,
          );
        }),
        'test-key',
      );
      ChatContext context() => ChatContext(
        memories: [...saved],
        remember: (value) async {
          final memory = MemoryEntry(1, value);
          saved.add(memory);
          return memory;
        },
        forget: (_) async => false,
      );
      final reply = await api.reply('claude-test', [
        const Turn('user', 'Remember I prefer Arabic examples'),
      ], context: context());
      expect(reply.notice, contains('الذاكرة'));
      expect(saved.single.text, 'Prefers Arabic examples');
      await api.reply('claude-test', [
        const Turn('user', 'Hello'),
      ], context: context());
      expect(bodies, hasLength(3));
    },
  );

  test('a project contributes its instructions and attachments without altering saved turns', () async {
    final message = const Turn('user', 'Summarize');
    final pdf = Attachment(
      Uint8List.fromList(utf8.encode('%PDF-1.7 sample')),
      'application/pdf',
      name: 'project.pdf',
    );
    final note = Attachment(
      Uint8List.fromList(utf8.encode('shared reference')),
      'text/plain',
      name: 'notes.txt',
    );
    final paths = <String>[];
    final api = Mwapi(
      MockClient((request) async {
        paths.add(request.url.path);
        final body = jsonDecode(request.body) as Json;
        if (paths.length == 1) {
          final messages = body['messages'] as List;
          expect(messages.first['content'], contains('Use concise Arabic.'));
          final content = messages.last['content'] as List;
          expect(content.any((block) => block['type'] == 'file'), true);
          expect(
            content.any(
              (block) =>
                  block['text']?.toString().contains('shared reference') ==
                  true,
            ),
            true,
          );
          expect(content.last['text'], 'Summarize');
          return http.Response(
            '{"choices":[{"message":{"content":"ok"}}]}',
            200,
          );
        }
        expect(body.containsKey('system'), false);
        expect(body['messages'].single['content'][0]['text'], 'Summarize');
        return http.Response('{"content":[{"type":"text","text":"ok"}]}', 200);
      }),
      'test-key',
    );
    await api.reply(
      'gpt-test',
      [message],
      context: ChatContext(
        project: const ChatProject(1, 'Support', 'Use concise Arabic.'),
        files: [pdf, note],
      ),
    );
    await api.reply('gpt-test', [message]);
    expect(paths, ['/v1/chat/completions', '/v1/messages']);
    expect(message.attachment, isNull);
  });

  test('abort cancels a stream and an incomplete stream is rejected', () async {
    final abort = Completer<void>();
    final api = Mwapi(
      MockClient.streaming(
        (_, _) async => sse([
          {
            'type': 'content_block_start',
            'index': 0,
            'content_block': {'type': 'text', 'text': 'partial'},
          },
          {'type': 'message_stop'},
        ]),
      ),
      'test-key',
    );
    await expectLater(
      api.reply(
        'model',
        [const Turn('user', 'hello')],
        abort: abort.future,
        onText: (_) => abort.complete(),
      ),
      throwsA(isA<http.RequestAbortedException>()),
    );
    final partial = Mwapi(
      MockClient.streaming(
        (_, _) async => sse([
          {
            'type': 'content_block_start',
            'index': 0,
            'content_block': {'type': 'text', 'text': 'partial'},
          },
        ]),
      ),
      'test-key',
    );
    await expectLater(
      partial.reply('model', [const Turn('user', 'hello')]),
      throwsA(isA<ChatError>()),
    );
  });

  test(
    'explicit retry without streaming keeps future replies streaming',
    () async {
      final requests = <Json>[];
      final api = Mwapi(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Json;
          requests.add(body);
          return http.Response(
            jsonEncode({
              'content': [
                {'type': 'text', 'text': 'hello'},
              ],
              'stop_reason': 'end_turn',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
        'test-key',
      );
      const turns = [Turn('user', 'hello')];
      expect((await api.reply('model', turns, streaming: false)).text, 'hello');
      expect((await api.reply('model', turns)).text, 'hello');
      expect(requests.first['stream'], isNot(true));
      expect(requests.last['stream'], true);
    },
  );

  testWidgets('keepalive-only streams time out without a model reply', (
    tester,
  ) async {
    final controller = StreamController<List<int>>();
    final api = Mwapi(
      MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          controller.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      ),
      'test-key',
    );
    final failure = expectLater(
      api.reply('model', [const Turn('user', 'hello')]),
      throwsA(
        isA<ChatError>().having(
          (error) => error.message,
          'message',
          contains('لم ترسل الخدمة أي محتوى'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      controller.add(utf8.encode('data: {"type":"ping"}\n\n'));
      await tester.pump(const Duration(seconds: 15));
    }
    await failure;
    await controller.close();
  });
}
