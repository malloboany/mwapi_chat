import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;

import 'chat.dart';
import 'code_interpreter.dart';
import 'document_generation.dart';
import 'file_knowledge.dart';
import 'pdf_generation.dart';
import 'web_tools.dart';

/// All outputs are retained only in the current reply until the conversation
/// saves it. Temporary conversations use the same in-memory results.
class ProductivityTools {
  ProductivityTools(this.knowledge);
  final FileKnowledge knowledge;
  final files = <Attachment>[];
  final runs = <CodeRun>[];

  static const cell = {
    'anyOf': [
      {'type': 'string'},
      {'type': 'number'},
      {'type': 'boolean'},
      {'type': 'null'},
    ],
  };

  static const definitions = <Json>[
    {
      'name': 'run_code',
      'description': 'Execute a bounded local Python subset for calculations. Supports assignments, print, lists/indexing, list comprehensions, for/while/if/else, arithmetic and comparisons, range, sum, len, sorted, min/max, int/float/str, round, math and statistics. No other imports, functions/classes, filesystem, packages, networking or OS access. With table_file_id and optional sheet, two variables headers and rows (cell strings) are supplied from the file manifest. Use float(row[i]) for numeric cells. Print results and use the actual tool output in the answer.',
      'input_schema': {
        'type': 'object',
        'properties': {
          'code': {
            'type': 'string',
            'description': 'Python subset code, up to 12000 characters.',
          },
          'table_file_id': {
            'type': 'string',
            'description': 'Optional table file ID from local manifest.',
          },
          'sheet': {
            'type': 'string',
            'description': 'Worksheet name if the file has multiple sheets.',
          },
        },
        'required': ['code'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'create_document',
      'description': 'Generate a real downloadable document in the app. Choose docx, pdf, xlsx, pptx, csv, txt or md. For docx/pdf/txt/md supply sections (heading, paragraphs, optional table) or content. For xlsx/csv supply rows or sheets (name, rows); CSV uses the first sheet. For pptx supply slides (title, bullets). Use numeric JSON cells for numbers. The tool returns the filename and size; the app displays the file download below the reply. Never invent a download URL. Use only when the user wants a file.',
      'input_schema': {
        'type': 'object',
        'properties': {
          'format': {
            'type': 'string',
            'enum': ['docx', 'pdf', 'xlsx', 'pptx', 'csv', 'txt', 'md'],
          },
          'filename': {'type': 'string'},
          'title': {'type': 'string'},
          'content': {'type': 'string'},
          'sections': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'heading': {'type': 'string'},
                'paragraphs': {
                  'type': 'array',
                  'items': {'type': 'string'},
                },
                'table': {
                  'type': 'array',
                  'items': {'type': 'array', 'items': cell},
                },
              },
              'additionalProperties': false,
            },
          },
          'rows': {
            'type': 'array',
            'items': {'type': 'array', 'items': cell},
          },
          'sheets': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'name': {'type': 'string'},
                'rows': {
                  'type': 'array',
                  'items': {'type': 'array', 'items': cell},
                },
              },
              'required': ['rows'],
              'additionalProperties': false,
            },
          },
          'slides': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'title': {'type': 'string'},
                'bullets': {
                  'type': 'array',
                  'items': {'type': 'string'},
                },
              },
              'required': ['title', 'bullets'],
              'additionalProperties': false,
            },
          },
        },
        'required': ['format'],
        'additionalProperties': false,
      },
    },
  ];

  static const instructions =
      'Use run_code for calculations that benefit from actual execution. Its local Python subset is bounded and has no third-party libraries or OS access. Use create_document for requested downloadable files. Use the actual outputs and do not fabricate results or file links. For generated files, the user can download the attachment below the answer.';
  static const fallbackInstructions =
      'Local tool calls are unavailable. For a requested downloadable file, emit a fenced code block with language mwapi-document containing a single valid JSON object with format, title, filename and either sections (heading, paragraphs, table), content, rows, sheets (name, rows), or slides (title, bullets), as appropriate. The app generates files from this JSON. For Python code, return a python fenced code block, which the user can run locally. Do not claim it was executed.';

  Future<ToolResult> run(String name, Json args) async {
    try {
      if (name == 'run_code') {
        final code = args['code'];
        if (code is! String ||
            code.trim().isEmpty ||
            code.length > maxCodeLength) {
          return ToolResult.error(
            'Supply valid Python code (up to 12000 characters).',
          );
        }
        if (runs.length >= 4) {
          return ToolResult.error('Code run limit reached.');
        }
        final fileId = args['table_file_id'];
        final sheet = args['sheet'];
        if ((fileId != null && fileId is! String) ||
            (sheet != null && sheet is! String)) {
          return ToolResult.error('Invalid table selection.');
        }
        final table = fileId == null
            ? null
            : knowledge.codeTable(fileId as String, sheet as String?);
        final result = await compute(executePython, (
          code: code,
          headers: table?.headers ?? const <String>[],
          rows: table?.rows ?? const <List<String>>[],
        ));
        runs.add(result);
        return ToolResult({
          ...result.evidence,
          if (table != null) 'reference': table.reference,
        }, failed: !result.succeeded);
      }
      if (name == 'create_document') {
        if (files.length >= 4) {
          return ToolResult.error('Generated file limit reached.');
        }
        if (jsonEncode(args).length > maxDocumentInput) {
          return ToolResult.error('Document input exceeds the size limit.');
        }
        final file = args['format'] == 'pdf'
            ? await generateDocument(args, pdf: generatePlatformPdf)
            : await compute(generateDocument, args);
        if (files.any((other) => other.name == file.name)) {
          return ToolResult.error(
            'A file with that name has already been generated. Choose another filename.',
          );
        }
        if (files.fold(
              file.bytes.length,
              (size, other) => size + other.bytes.length,
            ) >
            10 * 1024 * 1024) {
          return ToolResult.error('Total generated file size limit reached.');
        }
        files.add(file);
        return ToolResult({
          'filename': file.name,
          'mime_type': file.mime,
          'bytes': file.bytes.length,
          'available_for_download': true,
        });
      }
      return ToolResult.error('Unknown productivity tool.');
    } on ChatError catch (e) {
      return ToolResult.error(e.message);
    } catch (_) {
      return ToolResult.error('Local tool could not complete the operation.');
    }
  }

  /// Models without tool support can provide a structured document directly.
  /// Only this explicit artifact format is processed, never arbitrary code.
  Future<String> fallbackDocuments(String answer) async {
    final pattern = RegExp(
      r'```mwapi-document\s*\n([\s\S]*?)\n```',
      caseSensitive: false,
    );
    final out = StringBuffer();
    var end = 0;
    for (final match in pattern.allMatches(answer)) {
      out.write(answer.substring(end, match.start));
      try {
        final parsed = jsonDecode(match[1]!);
        if (parsed is Json) {
          final result = await run('create_document', parsed);
          if (!result.failed) {
            out.write('**${result.data['filename']}**');
          } else {
            out.write('Document generation failed: ${result.data['error']}');
          }
        } else {
          out.write('Document generation failed: invalid document JSON.');
        }
      } catch (_) {
        out.write('Document generation failed: invalid document JSON.');
      }
      end = match.end;
    }
    out.write(answer.substring(end));
    return out.toString();
  }
}
