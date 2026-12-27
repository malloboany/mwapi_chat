import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/context_compaction.dart';
import 'package:mwapi_chat/gateway.dart';
import 'package:mwapi_chat/mwapi.dart';

final _filler = List.filled(175, 'تفاصيل').join(' ');
const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

List<Turn> _longHistory() => [
  Turn(
    'user',
    'Original request: LedgerCode is Q-427. $_filler',
    attachment: Attachment(
      utf8.encode('ArchiveMarker: 3817.'),
      'text/plain',
      name: 'archive.txt',
    ),
  ),
  Turn('assistant', 'Original response. $_filler'),
  Turn(
    'user',
    'An old illustration.',
    attachment: Attachment(
      base64Decode(_pixel),
      'image/png',
      name: 'reference.png',
    ),
  ),
  const Turn('assistant', 'Illustration noted.'),
  for (var i = 1; i <= 8; i++) ...[
    Turn('user', 'Question $i. $_filler'),
    Turn('assistant', 'Answer $i. $_filler'),
  ],
  const Turn('user', 'What were LedgerCode and ArchiveMarker?'),
];

String _messageText(Json message) {
  final content = message['content'];
  return content is String
      ? content
      : (content as List)
            .whereType<Json>()
            .map((block) => block['text'])
            .whereType<String>()
            .join('\n');
}

List<String> _messages(Json body) =>
    (body['messages'] as List).cast<Json>().map(_messageText).toList();

http.Response _answer(
  bool anthropic,
  String answer, {
  bool truncated = false,
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode(
      anthropic
          ? {
              'content': [
                {'type': 'text', 'text': answer},
              ],
              'stop_reason': truncated ? 'max_tokens' : 'end_turn',
              'usage': {'input_tokens': 20, 'output_tokens': 4},
            }
          : {
              'choices': [
                {
                  'message': {'content': answer},
                  'finish_reason': truncated ? 'length' : 'stop',
                },
              ],
              'usage': {'prompt_tokens': 20, 'completion_tokens': 4},
            },
    ),
  ),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final protocol in [GatewayProtocol.openai, GatewayProtocol.anthropic]) {
    final anthropic = protocol == GatewayProtocol.anthropic;
    final path = anthropic ? '/v1/messages' : '/v1/chat/completions';
    final gateway = Gateway('Test', 'https://example.invalid/v1', protocol);

    test(
      '${protocol.label} compacts, retrieves evidence and reuses the summary',
      () async {
        const memory = 'The user is tracking LedgerCode Q-427.';
        final prompts = <String>[];
        final answers = <Json>[];
        final api = Mwapi(
          MockClient((request) async {
            if (request.url.path == '/v1/models') {
              return http.Response(
                '{"data":[{"id":"test-model","context_length":16000}]}',
                200,
              );
            }
            expect(request.url.path, path);
            final body = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
            final messages = _messages(body);
            if (messages.first.startsWith(
              'Summarize the earlier conversation',
            )) {
              prompts.add(messages.single);
              expect(body.containsKey('tools'), isFalse);
              expect(body.containsKey('stream'), isFalse);
              return _answer(anthropic, memory);
            }
            answers.add(body);
            return _answer(anthropic, 'The answer.');
          }),
          'example-key',
          gateway: gateway,
        );
        await api.models();
        final turns = _longHistory();
        final original = List<Turn>.of(turns);
        final session = ContextCompaction();
        final answer = await api.reply(
          'test-model',
          turns,
          compaction: session,
          streaming: false,
        );
        expect(answer.text, 'The answer.');
        expect(answer.notice ?? '', isNot(contains('سياق مختصر')));
        expect(answer.input, (prompts.length + 1) * 20);
        expect(prompts, isNotEmpty);
        expect(
          prompts.first,
          contains('Original request: LedgerCode is Q-427'),
        );
        expect(prompts.join(), isNot(contains(turns.last.text)));
        expect(prompts.join(), isNot(contains('ArchiveMarker: 3817')));
        expect(_messages(answers.single).join(), contains(memory));
        expect(
          _messages(answers.single).join(),
          contains('Earlier transcript excerpt'),
        );
        expect(_messages(answers.single).last, contains('ArchiveMarker: 3817'));
        expect(_messages(answers.single).last, contains(turns.last.text));
        expect(
          _messages(answers.single),
          contains(turns[turns.length - 2].text),
        );
        expect(_messages(answers.single), isNot(contains(turns.first.text)));
        expect(jsonEncode(answers.single), isNot(contains(_pixel)));
        expect(turns, original);
        expect(turns.first.attachment!.name, 'archive.txt');
        final initialCalls = prompts.length;
        final saved = session.summary!;

        final reopened = ContextCompaction(saved);
        await api.reply(
          'test-model',
          [...turns, answer, const Turn('user', 'What is in reference.png?')],
          compaction: reopened,
          streaming: false,
        );
        expect(prompts.length, initialCalls);
        expect(_messages(answers.last).join(), contains(memory));
        expect(jsonEncode(answers.last['messages']), contains(_pixel));

        await api.reply(
          'test-model',
          [
            ...turns,
            answer,
            for (var i = 0; i < 5; i++) ...[
              Turn('user', 'New follow-up $i. $_filler'),
              Turn('assistant', 'New answer $i. $_filler'),
            ],
            const Turn('user', 'Continue please.'),
          ],
          compaction: reopened,
          streaming: false,
        );
        expect(prompts.length, greaterThan(initialCalls));
        expect(prompts[initialCalls], contains('Previous summary:'));
        expect(
          prompts.skip(initialCalls).join(),
          isNot(contains('Original request')),
        );
        expect(reopened.summary!.coveredTurns, greaterThan(saved.coveredTurns));
      },
    );

    test(
      '${protocol.label} keeps recent turns when the summary is truncated',
      () async {
        final answers = <Json>[];
        final api = Mwapi(
          MockClient((request) async {
            expect(request.url.path, path);
            final body = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
            if (_messages(body).first
                .startsWith('Summarize the earlier conversation')) {
              return _answer(anthropic, 'Unfinished summary', truncated: true);
            }
            answers.add(body);
            return _answer(anthropic, 'Fallback answer.');
          }),
          'example-key',
          gateway: gateway,
        );
        final turns = _longHistory();
        final session = ContextCompaction();
        final answer = await api.reply(
          'test-model',
          turns,
          compaction: session,
          streaming: false,
        );
        expect(answer.text, 'Fallback answer.');
        expect(answer.notice, contains('سياق مختصر'));
        expect(session.summary, isNull);
        expect(
          _messages(answers.single).join(),
          isNot(contains('Unfinished summary')),
        );
        expect(_messages(answers.single).last, contains(turns.last.text));
        expect(
          _messages(answers.single),
          contains(turns[turns.length - 2].text),
        );
        expect(_messages(answers.single), isNot(contains(turns.first.text)));
      },
    );

    test('${protocol.label} leaves a short transcript intact', () async {
      final api = Mwapi(
        MockClient((request) async {
          expect(request.url.path, path);
          final body = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
          expect(_messages(body), [
            'First question.',
            'First answer.',
            'Follow-up.',
          ]);
          return _answer(anthropic, 'Reply.');
        }),
        'example-key',
        gateway: gateway,
      );
      final session = ContextCompaction();
      await api.reply(
        'test-model',
        const [
          Turn('user', 'First question.'),
          Turn('assistant', 'First answer.'),
          Turn('user', 'Follow-up.'),
        ],
        compaction: session,
        streaming: false,
      );
      expect(session.summary, isNull);
    });
  }

  test('an explicit context rejection triggers one tighter retry', () async {
    final requests = <List<String>>[];
    final api = Mwapi(
      MockClient((request) async {
        final body = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
        requests.add(_messages(body));
        return switch (requests.length) {
          1 => http.Response(
            '{"error":{"message":"Maximum context length exceeded"}}',
            400,
            headers: {'content-type': 'application/json'},
          ),
          2 => _answer(false, 'The previous question was answered.'),
          _ => _answer(false, 'Reply.'),
        };
      }),
      'example-key',
      gateway: Gateway.presets[2],
    );
    final answer = await api.reply(
      'test-model',
      const [
        Turn('user', 'First question.'),
        Turn('assistant', 'First answer.'),
        Turn('user', 'Follow-up.'),
      ],
      compaction: ContextCompaction(),
      streaming: false,
    );
    expect(answer.text, 'Reply.');
    expect(requests, hasLength(3));
    expect(requests.last.single, contains('Earlier conversation summary'));
    expect(requests.last.single, contains('Follow-up.'));
  });
}
