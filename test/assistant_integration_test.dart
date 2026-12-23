import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/assistant_models.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/gateway.dart';
import 'package:mwapi_chat/mcp.dart';
import 'package:mwapi_chat/model_routing.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/workspace.dart';

const server = McpServer(
  'server',
  'Example',
  'https://mcp.example.com/mcp',
  'fake-mcp-token',
);
const profile = AssistantProfile(
  'support',
  'Support',
  'Answer in Arabic with verified results.',
  'claude-test',
);

http.Response response(Json body, {Map<String, String> headers = const {}}) =>
    http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json', ...headers},
    );

void main() {
  test('assistant snapshots round-trip and HTTPS endpoints are mandatory', () {
    final saved = AssistantProfile.decode(jsonEncode(profile.toJson()))!;
    expect(saved.id, profile.id);
    expect(saved.instructions, profile.instructions);
    expect(saved.model, profile.model);
    expect(
      const McpServer('x', 'x', 'http://test.invalid', '').endpoint,
      isNull,
    );
    expect(
      const McpServer('x', 'x', 'https://user@example.com', '').endpoint,
      isNull,
    );
  });

  test('MCP negotiates sessions, supports SSE and requires approval before an invocation', () async {
    var allowed = false, approvals = 0, calls = 0;
    final client = MockClient((request) async {
      expect(request.url, server.endpoint);
      expect(request.headers['authorization'], 'Bearer fake-mcp-token');
      if (request.method == 'DELETE') return http.Response('', 204);
      final body = jsonDecode(request.body) as Json;
      final id = body['id'];
      if (body['method'] == 'initialize') {
        return response(
          {
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'protocolVersion': '2025-11-25',
              'capabilities': {'tools': {}},
            },
          },
          headers: {'mcp-session-id': 'test-session'},
        );
      }
      expect(request.headers['mcp-session-id'], 'test-session');
      expect(request.headers['mcp-protocol-version'], '2025-11-25');
      if (body['method'] == 'notifications/initialized') {
        return http.Response('', 202);
      }
      if (body['method'] == 'tools/list') {
        final data = jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'tools': [
              {
                'name': 'lookup',
                'description': 'Find data',
                'inputSchema': {'type': 'object'},
              },
            ],
          },
        });
        return http.Response(
          'event: message\ndata: $data\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      expect(body['method'], 'tools/call');
      calls++;
      expect(body['params'], {
        'name': 'lookup',
        'arguments': {'query': 'test'},
      });
      return response({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'content': [
            {'type': 'text', 'text': 'found'},
          ],
        },
      });
    });
    final tools = McpToolSet((configured, name, args) async {
      approvals++;
      expect(configured.name, server.name);
      expect(name, 'lookup');
      return allowed;
    });
    await tools.connect(client, [server]);
    expect(tools.failures, isEmpty);
    expect(tools.definitions.single['name'], 'mcp_1_1');
    expect(jsonEncode(tools.definitions), isNot(contains(server.bearer)));
    expect((await tools.run('mcp_1_1', {'query': 'test'})).failed, true);
    expect(calls, 0);
    allowed = true;
    expect((await tools.run('mcp_1_1', {'query': 'test'})).data['content'], [
      {'type': 'text', 'text': 'found'},
    ]);
    expect(approvals, 2);
    expect(calls, 1);
    await tools.close();
  });

  test('MCP rejects redirects without forwarding credentials', () async {
    var requests = 0;
    final set = McpToolSet((_, _, _) async => true);
    final client = MockClient((request) async {
      requests++;
      expect(request.followRedirects, false);
      expect(request.url.host, 'mcp.example.com');
      return http.Response(
        '',
        302,
        headers: {'location': 'https://other.example.com/mcp'},
      );
    });
    await set.connect(client, [server]);
    expect(set.failures, [server.name]);
    expect(set.definitions, isEmpty);
    expect(requests, 1);
  });

  for (final protocol in [GatewayProtocol.anthropic, GatewayProtocol.openai]) {
    test(
      'MCP tool result is delivered back through ${protocol.name} chat protocol',
      () async {
        var modelCalls = 0, toolCalls = 0;
        final client = MockClient((request) async {
          if (request.url.host == 'mcp.example.com') {
            if (request.method == 'DELETE') return http.Response('', 204);
            final body = jsonDecode(request.body) as Json;
            final id = body['id'];
            switch (body['method']) {
              case 'initialize':
                return response({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'protocolVersion': '2025-11-25'},
                });
              case 'notifications/initialized':
                return http.Response('', 202);
              case 'tools/list':
                return response({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'tools': [
                      {
                        'name': 'lookup',
                        'inputSchema': {'type': 'object'},
                      },
                    ],
                  },
                });
              case 'tools/call':
                toolCalls++;
                return response({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'content': [
                      {'type': 'text', 'text': 'verified-value'},
                    ],
                  },
                });
            }
          }
          expect(request.url.host, 'gateway.example.com');
          expect(request.body.contains(server.bearer), false);
          final body = jsonDecode(request.body) as Json;
          expect(jsonEncode(body), contains(profile.instructions));
          modelCalls++;
          final anthropic = protocol == GatewayProtocol.anthropic;
          if (modelCalls == 1) {
            expect(jsonEncode(body['tools']), contains('mcp_1_1'));
            return response(
              anthropic
                  ? {
                      'content': [
                        {
                          'type': 'tool_use',
                          'id': 'tool-1',
                          'name': 'mcp_1_1',
                          'input': <String, dynamic>{},
                        },
                      ],
                      'stop_reason': 'tool_use',
                    }
                  : {
                      'choices': [
                        {
                          'message': {
                            'role': 'assistant',
                            'tool_calls': [
                              {
                                'id': 'tool-1',
                                'type': 'function',
                                'function': {
                                  'name': 'mcp_1_1',
                                  'arguments': '{}',
                                },
                              },
                            ],
                          },
                          'finish_reason': 'tool_calls',
                        },
                      ],
                    },
            );
          }
          expect(jsonEncode(body['messages']), contains('verified-value'));
          return response(
            anthropic
                ? {
                    'content': [
                      {'type': 'text', 'text': 'Confirmed'},
                    ],
                    'stop_reason': 'end_turn',
                  }
                : {
                    'choices': [
                      {
                        'message': {
                          'role': 'assistant',
                          'content': 'Confirmed',
                        },
                        'finish_reason': 'stop',
                      },
                    ],
                  },
          );
        });
        final set = McpToolSet((_, _, _) async => true);
        await set.connect(client, [server]);
        final api = Mwapi(
          client,
          'fake-gateway-key',
          gateway: Gateway(
            'Example',
            'https://gateway.example.com/v1',
            protocol,
          ),
        );
        final reply = await api.reply(
          'model-test',
          [const Turn('user', 'Look up a value')],
          context: ChatContext(mcp: set, assistant: profile),
          streaming: false,
        );
        expect(reply.text, 'Confirmed');
        expect(modelCalls, 2);
        expect(toolCalls, 1);
        await set.close();
      },
    );
  }

  test('routing uses current catalog and vision preference, respecting fixed model', () {
    final turns = [
      Turn('user', 'read', attachment: Attachment(Uint8List(1), 'image/jpeg')),
    ];
    final catalog = [
      'text-small',
      'gpt-4o',
      'gpt-image-1',
      'embedding-model',
      'claude-opus',
    ];
    expect(routeModels('text-small', catalog, turns, smart: true), [
      'gpt-4o',
      'claude-opus',
      'text-small',
    ]);
    expect(
      routeModels('text-small', catalog, turns, smart: true, fixed: true),
      ['text-small'],
    );
    expect(routeModels('text-small', catalog, turns, smart: false), [
      'text-small',
    ]);
  });

  test('routing retries a 429 only before output or side effects', () async {
    final tried = <String>[];
    final result = await tryModelRoutes(['first', 'second'], (model) async {
      tried.add(model);
      if (model == 'first') throw const ChatError('rate limit', status: 429);
      return const Turn('assistant', 'ok');
    }, canRetry: () => true);
    expect(result.text, 'ok');
    expect(tried, ['first', 'second']);
    tried.clear();
    try {
      await tryModelRoutes(['first', 'second'], (model) async {
        tried.add(model);
        throw const ChatError('rate limit', status: 429);
      }, canRetry: () => false);
    } on ChatError catch (error) {
      expect(error.status, 429);
    }
    expect(tried, ['first']);
  });
}
