import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/data_tables.dart';
import 'package:mwapi_chat/deep_research.dart';
import 'package:mwapi_chat/file_knowledge.dart';
import 'package:mwapi_chat/files.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/web_tools.dart';
import 'package:mwapi_chat/workspace.dart';

Attachment textFile(String name, String text) =>
    Attachment(Uint8List.fromList(utf8.encode(text)), 'text/plain', name: name);

Uint8List workbookFixture() {
  final archive = Archive();
  void xml(String path, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  xml(
    'xl/workbook.xml',
    '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sales" r:id="rId1"/><sheet name="Other" r:id="rId2"/></sheets></workbook>',
  );
  xml(
    'xl/_rels/workbook.xml.rels',
    '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>',
  );
  xml(
    'xl/sharedStrings.xml',
    '<sst><si><t>Category</t></si><si><t>Value</t></si><si><t>Food</t></si><si><t>Date</t></si></sst>',
  );
  xml(
    'xl/styles.xml',
    '<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>',
  );
  xml(
    'xl/worksheets/sheet1.xml',
    '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>3</v></c></row><row r="4"><c r="A4" t="s"><v>2</v></c><c r="B4"><v>125</v></c><c r="C4" s="1"><v>45292</v></c></row><row r="9"><c r="A9" t="inlineStr"><is><t>Food</t></is></c><c r="B9"><f>25+50</f><v>75</v></c></row></sheetData></worksheet>',
  );
  xml(
    'xl/worksheets/sheet2.xml',
    '<worksheet><sheetData><row><c r="A1" t="inlineStr"><is><t>Metric</t></is></c></row><row><c r="A2"><v>10</v></c></row></sheetData></worksheet>',
  );
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  test(
    'CSV handles embedded delimiters, multiline values and Arabic numbers',
    () {
      final rows = delimitedRows(
        'Category,Amount,Note\r\nFood,١٢٥,"a,b"\r\nFood,75,"first\nsecond"\r\nOther,10,ok\r\nOther,,blank\r\nOther,n/a,unknown',
      );
      final table = DataTableFile('Sheet 1', rows);
      expect(rows[1][2], 'a,b');
      expect(rows[2][2], 'first\nsecond');
      final summary = table.analyze({
        'operation': 'summary',
        'column': 'Amount',
      });
      expect(summary['sum'], 210);
      expect(summary['numeric'], 3);
      expect(summary['empty'], 1);
      expect(summary['non_numeric'], 1);
      final grouped = table.analyze({
        'operation': 'sum',
        'column': 'Amount',
        'group_by': 'Category',
      });
      expect(grouped['groups'][0]['value'], 200);
      final filtered = table.analyze({
        'operation': 'average',
        'column': 'Amount',
        'filter_column': 'Category',
        'filter_value': 'Food',
      });
      expect(filtered['value'], 100);
      expect(delimitedRows('a\tb\n1\t2', delimiter: '\t'), [
        ['a', 'b'],
        ['1', '2'],
      ]);
      expect(tableNumber('١٬٢٣٤٫٥'), 1234.5);
    },
  );

  test(
    'Excel parsing preserves sheets, dates, shared strings and cached formulas',
    () {
      final attachment = readFile('sales.xlsx', workbookFixture());
      expect(attachment.mime, workbookMime);
      final tables = attachmentTables(attachment);
      expect(tables.map((table) => table.name), ['Sales', 'Other']);
      expect(tables.first.sourceRows, [1, 4, 9]);
      expect(tables.first.rows.first[2], contains('2024-01-01'));
      expect(
        tables.first.analyze({'operation': 'sum', 'column': 'Value'})['value'],
        200,
      );
      expect(
        tables.last.analyze({'operation': 'sum', 'column': 'Metric'})['value'],
        10,
      );
    },
  );

  test('RAG finds a relevant passage in a long document and persists the reference', () {
    final file = textFile(
      'policy.txt',
      '${List.filled(700, 'معلومات عامة عن النظام وطريقة العمل.').join('\n')}\nموازنة المشروع أطلس هي 73650 دولار.',
    );
    final knowledge = FileKnowledge([file]);
    expect(knowledge.inlineFile(file), false);
    final matches = knowledge.search('ما موازنة مشروع أطلس؟');
    expect(matches.any((ref) => ref.text.contains('73650')), true);
    final saved = Turn.fromRow(
      Turn('assistant', 'answer', fileReferences: matches).toRow(1),
    );
    expect(saved.fileReferences.first.name, 'policy.txt');
    expect(saved.fileReferences.first.location, contains('lines'));
    final pdf = Attachment(
      Uint8List.fromList([1]),
      'application/pdf',
      name: 'manual.pdf',
    );
    final full = PdfText([
      'Reading material',
      'Important calibration 72',
    ], complete: true);
    final index = FileKnowledge([pdf], pdfs: {pdf: full});
    expect(index.inlineFile(pdf), false);
    expect(index.search('calibration').first.location, contains('Page 2'));
    expect(FileKnowledge([pdf]).inlineFile(pdf), true);
  });

  test('file tool calculates with all rows and exposes its reference', () {
    final index = FileKnowledge([
      textFile('sales.csv', 'Month,Sales\nJan,50\nJan,70\nFeb,40'),
    ]);
    final initial = index.initialEvidence('Sales');
    expect(initial['table_profiles'][0]['profiles'][1]['sum'], 160);
    final result = index.run('analyze_table', {
      'file_id': 'F1',
      'operation': 'sum',
      'column': 'Sales',
      'group_by': 'Month',
    });
    expect(result.failed, false);
    expect(result.data['groups'][0]['value'], 120);
    expect(index.used[result.data['reference']], isNotNull);
    expect(
      index.run('search_files', {
        'query': 'Sales',
        'file_id': 'unknown',
      }).failed,
      true,
    );
  });

  test('the model can call local analysis tools with web disabled', () async {
    var round = 0;
    final api = Mwapi(
      MockClient((request) async {
        final body = jsonDecode(request.body) as Json;
        round++;
        expect(
          (body['tools'] as List).map((tool) => tool['name']),
          contains('analyze_table'),
        );
        expect(
          (body['tools'] as List).map((tool) => tool['name']),
          isNot(contains('web_search')),
        );
        if (round == 1) {
          return http.Response(
            jsonEncode({
              'content': [
                {
                  'type': 'tool_use',
                  'id': 'table-call',
                  'name': 'analyze_table',
                  'input': {
                    'file_id': 'F1',
                    'operation': 'sum',
                    'column': 'Sales',
                    'group_by': 'Month',
                  },
                },
              ],
              'stop_reason': 'tool_use',
            }),
            200,
          );
        }
        final messages = body['messages'] as List;
        final result = messages.last['content'][0];
        expect(result['tool_use_id'], 'table-call');
        final data = jsonDecode(result['content'] as String) as Json;
        expect(data['groups'][0]['value'], 120);
        expect(data['groups'][1]['value'], 40);
        expect(data['reference'], isNotNull);
        return http.Response(
          '{"content":[{"type":"text","text":"Jan 120, Feb 40"}]}',
          200,
        );
      }),
      'test-key',
    );
    final reply = await api.reply('claude-test', [
      Turn(
        'user',
        'Group total by Month',
        attachment: textFile(
          'sales.csv',
          'Month,Sales\nJan,50\nJan,70\nFeb,40',
        ),
      ),
    ]);
    expect(round, 2);
    expect(reply.text, 'Jan 120, Feb 40');
    expect(reply.fileReferences.any((ref) => ref.id.contains(':A')), true);
  });

  test('deep research plans, searches multiple queries, reads sources and synthesizes', () async {
    var modelCalls = 0;
    final requested = <String>[];
    final web = WebTools(
      clientFactory: () => MockClient((request) async {
        expect(request.headers['authorization'], isNull);
        if (request.url.host == 'html.duckduckgo.com') {
          final query = request.url.queryParameters['q']!;
          requested.add(query);
          final slug = query.replaceAll(' ', '-');
          return http.Response(
            '<div class="result"><a class="result__a" href="https://$slug.example.com/report">$query report</a><a class="result__snippet">Relevant evidence</a></div>',
            200,
            headers: {'content-type': 'text/html'},
          );
        }
        return http.Response(
          '<article>Primary evidence for ${request.url.host}</article>',
          200,
          headers: {'content-type': 'text/html'},
        );
      }),
    );
    final api = Mwapi(
      MockClient((request) async {
        final body = jsonDecode(request.body) as Json;
        modelCalls++;
        if (modelCalls == 1) {
          expect(jsonEncode(body), contains('research plan'));
          expect(body['tools'], isNull);
          return http.Response(
            jsonEncode({
              'content': [
                {
                  'type': 'text',
                  'text': '["solar costs","solar reliability","solar policy"]',
                },
              ],
              'usage': {'input_tokens': 10, 'output_tokens': 20},
            }),
            200,
          );
        }
        expect(jsonEncode(body), contains('Primary evidence'));
        expect(jsonEncode(body), contains('Deep Research evidence'));
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'Research report'},
            ],
            'usage': {'input_tokens': 40, 'output_tokens': 60},
          }),
          200,
        );
      }),
      'test-key',
      webTools: web,
    );
    final answer = await api.reply('claude-test', [
      const Turn('user', 'Research solar energy'),
    ], webMode: WebMode.research);
    expect(modelCalls, 2);
    expect(requested.toSet(), {
      'solar costs',
      'solar reliability',
      'solar policy',
    });
    expect(answer.sources.where((source) => source.read).length, 3);
    expect(answer.input, 50);
    expect(answer.output, 80);
    expect(answer.notice, contains('3 محاور'));
    expect(
      () => DeepResearch(
        web,
        isPrivate: (text) => text.contains('secret'),
      ).parsePlan('["secret", "valid"]'),
      throwsA(isA<ChatError>()),
    );
  });

  test('models without tools still receive relevant local excerpts and computed profiles', () async {
    final note = textFile(
      'manual.txt',
      '${List.filled(6000, 'General documentation.').join('\n')}\nCalibration code 7654.',
    );
    final table = textFile(
      'sales.csv',
      'Month,Sales\nJanuary,100\nFebruary,200',
    );
    var requests = 0;
    final api = Mwapi(
      MockClient((request) async {
        final body = jsonDecode(request.body) as Json;
        final content = jsonEncode(body['messages']);
        requests++;
        expect(content, contains('Calibration code 7654'));
        expect(content, contains('300.0'));
        expect(content.length, lessThan(20000));
        if (requests == 1) {
          return http.Response(
            '{"error":{"message":"tools not supported"}}',
            400,
          );
        }
        expect(body['tools'], isNull);
        return http.Response(
          '{"content":[{"type":"text","text":"The code is 7654; sales total 300."}]}',
          200,
        );
      }),
      'test-key',
    );
    final result = await api.reply('claude-test', [
      const Turn('user', 'Calibration code and sales total?'),
    ], context: ChatContext(files: [note, table]));
    expect(requests, 2);
    expect(result.fileReferences.any((ref) => ref.name == 'manual.txt'), true);
    expect(result.fileReferences.any((ref) => ref.name == 'sales.csv'), true);
  });
}
