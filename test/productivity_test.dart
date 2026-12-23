import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/code_interpreter.dart';
import 'package:mwapi_chat/document_generation.dart';
import 'package:mwapi_chat/gateway.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/workspace.dart';
import 'package:xml/xml.dart';

CodeRun run(String code) => executePython((
  code: code,
  headers: const ['Month', 'Sales'],
  rows: const [
    ['Jan', '50'],
    ['Jan', '70'],
    ['Feb', '40'],
  ],
));

void main() {
  test('bounded Python executes calculations over supplied table rows', () {
    final result = run('''
total = 0
for row in rows:
    if row[0] == "Jan":
        total += float(row[1])
print(total)
print(sum([x*x for x in range(1, 11)]))
''');
    expect(result.error, isNull);
    expect(result.stdout, '120.0\n385\n');
    expect(
      run('import statistics\nprint(statistics.median([8, 2, 4]))').stdout,
      '4\n',
    );
    expect(run('print(-3 // 2)').stdout, '-2\n');
    expect(run('print(2**10)').stdout, '1024\n');
    expect(run('print([1, 2] == [1, 2])').stdout, 'True\n');
  });

  test('interpreter rejects host access and bounded resource exhaustion', () {
    for (final code in [
      'import os',
      'open("private.txt")',
      'print(math.__dict__)',
      'while True:\n    pass',
      'print([1] * 999999999)',
      'print(10**9999)',
      'print(9007199254740991 + 1)',
    ]) {
      expect(run(code).error, isNotNull, reason: code);
    }
  });

  test(
    'Office files contain valid XML, Arabic content and typed Excel cells',
    () async {
      final sections = [
        {
          'heading': 'تقرير المبيعات',
          'paragraphs': ['Revenue & sales'],
          'table': [
            ['Month', 'Sales'],
            ['Jan', 120],
          ],
        },
      ];
      final expected = {
        'docx': 'word/document.xml',
        'xlsx': 'xl/worksheets/sheet1.xml',
        'pptx': 'ppt/slides/slide1.xml',
      };
      for (final entry in expected.entries) {
        final file = await generateDocument({
          'format': entry.key,
          'title': 'تقرير',
          'filename': '../report',
          'sections': sections,
          'rows': [
            ['Month', 'Sales'],
            ['Jan', 120],
            ['=1+1', true],
          ],
          'slides': [
            {
              'title': 'تقرير',
              'bullets': ['Jan 120'],
            },
          ],
        });
        expect(file.name, isNot(contains('/')));
        final archive = ZipDecoder().decodeBytes(file.bytes);
        for (final part in archive.files.where(
          (p) => p.name.endsWith('.xml') || p.name.endsWith('.rels'),
        )) {
          XmlDocument.parse(utf8.decode(part.content));
        }
        final xml = utf8.decode(archive.findFile(entry.value)!.content);
        if (entry.key == 'xlsx') {
          expect(xml, contains('<v>120</v>'));
          expect(xml, contains('t="inlineStr"'));
          expect(xml, isNot(contains('<f>')));
        } else {
          expect(xml, contains('تقرير'));
        }
      }
      final csv = await generateDocument({
        'format': 'csv',
        'rows': [
          ['Amount'],
          ['=1+1'],
        ],
      });
      expect(utf8.decode(csv.bytes), contains('"\'=1+1"'));
      final pdf = await generateDocument(
        {'format': 'pdf', 'title': 'Proof', 'content': 'Text'},
        pdf: (blocks) async {
          expect(blocks.first.text, 'Proof');
          expect(blocks.last.text, 'Text');
          return Uint8List.fromList(utf8.encode('%PDF-test'));
        },
      );
      expect(pdf.mime, 'application/pdf');
    },
  );

  test(
    'Anthropic code and document tool round trips retain local results',
    () async {
      var round = 0;
      final api = Mwapi(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Json;
          round++;
          if (round == 1) {
            final names = (body['tools'] as List).map((tool) => tool['name']);
            expect(names, containsAll(['run_code', 'create_document']));
            expect(names, isNot(contains('web_search')));
            return http.Response(
              jsonEncode({
                'content': [
                  {
                    'type': 'tool_use',
                    'id': 'run',
                    'name': 'run_code',
                    'input': {
                      'code': 'print(sum([float(row[1]) for row in rows]))',
                      'table_file_id': 'F1',
                    },
                  },
                ],
                'stop_reason': 'tool_use',
              }),
              200,
            );
          }
          final result = jsonDecode(
            body['messages'].last['content'][0]['content'],
          ) as Json;
          if (round == 2) {
            expect(result['stdout'], '160.0\n');
            expect(result['reference'], isNotNull);
            return http.Response(
              jsonEncode({
                'content': [
                  {
                    'type': 'tool_use',
                    'id': 'file',
                    'name': 'create_document',
                    'input': {
                      'format': 'xlsx',
                      'filename': 'totals',
                      'rows': [
                        ['Total'],
                        [160],
                      ],
                    },
                  },
                ],
                'stop_reason': 'tool_use',
              }),
              200,
            );
          }
          expect(result['filename'], 'totals.xlsx');
          expect(result['available_for_download'], true);
          expect(result.containsKey('data'), false);
          return http.Response(
            '{"content":[{"type":"text","text":"Total is 160."}]}',
            200,
          );
        }),
        'sample-key',
      );
      final turn = await api.reply('claude-test', [
        Turn(
          'user',
          'Calculate and export the total',
          attachment: Attachment(
            Uint8List.fromList(
              utf8.encode('Month,Sales\nJan,50\nJan,70\nFeb,40'),
            ),
            'text/plain',
            name: 'sales.csv',
          ),
        ),
      ], context: const ChatContext(productivity: true));
      expect(round, 3);
      expect(turn.codeRuns.single.stdout, '160.0\n');
      expect(turn.generatedFiles.single.name, 'totals.xlsx');
      expect(turn.fileReferences.any((ref) => ref.id.contains(':C')), true);
      final loaded = Turn.fromRow(
        turn.toRow(1),
        generatedFiles: turn.generatedFiles,
      );
      expect(loaded.codeRuns.single.stdout, '160.0\n');
      expect(loaded.generatedFiles.single.name, 'totals.xlsx');
      expect(jsonEncode(loaded.toApi()), contains('Files generated locally'));
    },
  );

  test('OpenAI tool rejection falls back to a local structured document', () async {
    var calls = 0;
    final api = Mwapi(
      MockClient((request) async {
        calls++;
        final body = jsonDecode(request.body) as Json;
        if (calls == 1) {
          return http.Response(
            '{"error":{"message":"tools are not supported"}}',
            400,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(body.containsKey('tools'), false);
        final content =
            'Here is the document.\n```mwapi-document\n${jsonEncode({'format': 'docx', 'title': 'Report', 'content': 'Hello'})}\n```';
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': content},
                'finish_reason': 'stop',
              },
            ],
          }),
          200,
        );
      }),
      'sample-key',
      gateway: const Gateway(
        'Example',
        'https://example.com/v1',
        GatewayProtocol.openai,
      ),
    );
    final result = await api.reply('test-model', [
      const Turn('user', 'Generate a Word report'),
    ], context: const ChatContext(productivity: true, temporary: true));
    expect(calls, 2);
    expect(result.generatedFiles.single.name, 'Report.docx');
    expect(result.text, isNot(contains('mwapi-document')));
    expect(result.text, contains('Report.docx'));
  });
  test('generated document remains downloadable when the synthesis request is rate limited', () async {
    var calls = 0;
    final api = Mwapi(
      MockClient((request) async {
        if (++calls == 1) {
          return http.Response(
            jsonEncode({
              'content': [
                {
                  'type': 'tool_use',
                  'id': 'report',
                  'name': 'create_document',
                  'input': {
                    'format': 'docx',
                    'filename': 'report',
                    'content': 'Local report',
                  },
                },
              ],
              'stop_reason': 'tool_use',
            }),
            200,
          );
        }
        return http.Response(
          '{"error":{"message":"rate limited"}}',
          429,
          headers: {'content-type': 'application/json'},
        );
      }),
      'sample-key',
    );
    final reply = await api.reply('claude-test', [
      const Turn('user', 'Generate Word'),
    ], context: const ChatContext(productivity: true));
    expect(calls, 2);
    expect(reply.generatedFiles.single.name, 'report.docx');
    expect(reply.notice, contains('429'));
  });
}
