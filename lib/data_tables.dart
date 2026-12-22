import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'chat.dart';

const workbookMime = 'text/x-mwapi-workbook';
const maxTableCells = 200000;

/// A header row and the original cell values. Empty cells remain empty.
class DataTableFile {
  factory DataTableFile(
    String name,
    List<List<String>> rows, {
    List<int>? sourceRows,
  }) {
    final first = rows.indexWhere(
      (row) => row.any((cell) => cell.trim().isNotEmpty),
    );
    if (first == -1) return DataTableFile._(name, const [], const [], const []);
    final data = rows.sublist(first);
    final numbers = sourceRows ?? List.generate(rows.length, (i) => i + 1);
    return DataTableFile._(
      name,
      _headers(data),
      data.sublist(1),
      numbers.sublist(first),
    );
  }

  DataTableFile._(this.name, this.headers, this.rows, this.sourceRows);

  final String name;
  final List<String> headers;
  final List<List<String>> rows;
  final List<int> sourceRows;

  static List<String> _headers(List<List<String>> rows) {
    if (rows.isEmpty) return [];
    final width = rows.fold(0, (width, row) => math.max(width, row.length));
    final used = <String>{};
    return List.generate(width, (i) {
      final label = i < rows.first.length ? rows.first[i].trim() : '';
      final base = label.isEmpty ? 'Column ${i + 1}' : label;
      var name = base;
      for (var suffix = 2; !used.add(name); suffix++) {
        name = '$base ($suffix)';
      }
      return name;
    });
  }

  int column(String? name) {
    if (name == null) throw const ChatError('Specify a column name.');
    final index = headers.indexWhere(
      (header) => header.toLowerCase() == name.trim().toLowerCase(),
    );
    if (index < 0) {
      throw const ChatError(
        'Unknown column. Use a header from the table description.',
      );
    }
    return index;
  }

  static String cell(List<String> row, int index) =>
      index < row.length ? row[index] : '';

  Json describe() => {
    'sheet': name,
    'rows': rows.length,
    'columns': headers.take(60).toList(),
    'column_count': headers.length,
    'profiles': [
      for (var i = 0; i < math.min(headers.length, 40); i++)
        {'column': headers[i], ..._profile(rows, i)},
    ],
    'profiled_columns': math.min(headers.length, 40),
  };

  Json analyze(Json args) {
    final operation = args['operation'];
    final filterColumn = args['filter_column'];
    final filterValue = args['filter_value'];
    final List<List<String>> selected;
    if (filterColumn != null || filterValue != null) {
      if (filterColumn is! String || filterValue is! String) {
        throw const ChatError('Provide both filter_column and filter_value.');
      }
      final index = column(filterColumn);
      selected = rows
          .where((row) => cell(row, index).trim() == filterValue.trim())
          .toList();
    } else {
      selected = rows;
    }
    final group = args['group_by'];
    final target = args['column'];
    if (operation == 'summary' && group == null) {
      if (target == null) {
        return {
          'sheet': name,
          'rows': selected.length,
          'columns': headers.take(60).toList(),
          'column_count': headers.length,
          'profiles': [
            for (var i = 0; i < math.min(headers.length, 40); i++)
              {'column': headers[i], ..._profile(selected, i)},
          ],
        };
      }
      return {
        'sheet': name,
        'column': target,
        ..._profile(selected, column(target as String)),
      };
    }
    if (!const {'count', 'sum', 'average', 'min', 'max'}.contains(operation)) {
      throw const ChatError('Unsupported analysis operation.');
    }
    final targetIndex = target == null ? null : column(target as String);
    if (operation != 'count' && targetIndex == null) {
      throw const ChatError('Choose a numeric column.');
    }
    Json aggregate(List<List<String>> records) {
      if (targetIndex == null) return {'count': records.length};
      final profile = _profile(records, targetIndex);
      final value = operation == 'count'
          ? profile['non_empty']
          : profile[operation];
      return {
        'value': value,
        'rows': records.length,
        'numeric': profile['numeric'],
        'non_numeric': profile['non_numeric'],
        'empty': profile['empty'],
      };
    }

    if (group == null) {
      return {
        'sheet': name,
        'operation': operation,
        'column': target,
        ...aggregate(selected),
      };
    }
    final groupIndex = column(group as String);
    final groups = <String, List<List<String>>>{};
    for (final row in selected) {
      groups.putIfAbsent(cell(row, groupIndex).trim(), () => []).add(row);
    }
    final values = <Json>[];
    var size = 0;
    for (final entry in groups.entries) {
      final value = {'group': entry.key, ...aggregate(entry.value)};
      final bytes = jsonEncode(value).length;
      if (size + bytes > 18000 || values.length >= 100) break;
      values.add(value);
      size += bytes;
    }
    return {
      'sheet': name,
      'operation': operation,
      'column': target,
      'group_by': group,
      'group_count': groups.length,
      'rows': selected.length,
      'groups': values,
      'truncated': values.length < groups.length,
    };
  }

  List<List<String>> get allRows => [headers, ...rows];
}

Json _profile(List<List<String>> rows, int index) {
  var empty = 0, numeric = 0;
  var sum = 0.0;
  var compensation = 0.0;
  double? min, max;
  for (final row in rows) {
    final value = DataTableFile.cell(row, index).trim();
    if (value.isEmpty) {
      empty++;
      continue;
    }
    final number = tableNumber(value);
    if (number == null) continue;
    numeric++;
    final adjusted = number - compensation;
    final next = sum + adjusted;
    compensation = (next - sum) - adjusted;
    sum = next;
    min = min == null ? number : math.min(min, number);
    max = max == null ? number : math.max(max, number);
  }
  return {
    'non_empty': rows.length - empty,
    'empty': empty,
    'numeric': numeric,
    'non_numeric': rows.length - empty - numeric,
    'sum': numeric == 0 || !sum.isFinite ? null : sum,
    'average': numeric == 0 || !sum.isFinite ? null : sum / numeric,
    'min': min,
    'max': max,
  };
}

double? tableNumber(String text) {
  var value = text
      .trim()
      .replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
        final code = m[0]!.codeUnitAt(0);
        return (code - (code >= 0x06f0 ? 0x06f0 : 0x0660)).toString();
      })
      .replaceAll('٫', '.')
      .replaceAll('٬', ',');
  if (RegExp(r'^[+-]?\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(value)) {
    value = value.replaceAll(',', '');
  } else if (RegExp(r'^[+-]?\d+,\d+$').hasMatch(value)) {
    value = value.replaceAll(',', '.');
  }
  if (!RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$')
      .hasMatch(value)) {
    return null;
  }
  final number = double.tryParse(value);
  return number != null && number.isFinite ? number : null;
}

/// Parse CSV/TSV including quoted delimiters, doubled quotes and multiline cells.
List<List<String>> delimitedRows(String text, {String? delimiter}) {
  if (text.startsWith('\ufeff')) text = text.substring(1);
  delimiter ??= _detectDelimiter(text);
  final rows = <List<String>>[];
  var row = <String>[];
  var cell = StringBuffer();
  var quoted = false;
  var cells = 0;
  void finishCell() {
    if (++cells > maxTableCells) {
      throw const ChatError('الملف الجدولي يتجاوز 200 ألف خلية.');
    }
    row.add(cell.toString());
    cell = StringBuffer();
  }

  void finishRow() {
    finishCell();
    if (row.any((value) => value.isNotEmpty) || row.length > 1) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else if (quoted || cell.isEmpty) {
        quoted = !quoted;
      } else {
        cell.write(char);
      }
    } else if (!quoted && char == delimiter) {
      finishCell();
    } else if (!quoted && (char == '\n' || char == '\r')) {
      if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      finishRow();
    } else {
      cell.write(char);
    }
  }
  if (quoted) throw const ChatError('هناك حقل CSV غير مغلق بعلامة اقتباس.');
  if (row.isNotEmpty || cell.isNotEmpty) finishRow();
  return rows;
}

String _detectDelimiter(String text) {
  final counts = {',': 0, ';': 0, '\t': 0};
  var quoted = false;
  var hasContent = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '"') quoted = !quoted;
    if (quoted) continue;
    if ((char == '\n' || char == '\r') && hasContent) break;
    if (char.trim().isNotEmpty) hasContent = true;
    if (counts.containsKey(char)) counts[char] = counts[char]! + 1;
  }
  return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
}

/// Read OOXML worksheets without evaluating formulas. Cached formula values
/// are used when present, and styled dates are retained as ISO dates.
List<DataTableFile> readWorkbook(Uint8List bytes) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes, throwOnError: true);
    var xmlBytes = 0;
    XmlDocument xml(String path) {
      final file = archive.findFile(path);
      if (file == null || file.size > 20 * 1024 * 1024) {
        throw const FormatException('missing or oversized workbook part');
      }
      xmlBytes += file.size;
      if (xmlBytes > 32 * 1024 * 1024) {
        throw const ChatError(
          'حجم بيانات Excel غير المضغوطة يتجاوز 32 ميغابايت.',
        );
      }
      return XmlDocument.parse(utf8.decode(file.content));
    }

    final workbook = xml('xl/workbook.xml');
    final relationships = xml('xl/_rels/workbook.xml.rels');
    final targets = {
      for (final relation in relationships.descendantElements.where(
        (e) => e.name.local == 'Relationship',
      ))
        relation.getAttribute('Id'): relation.getAttribute('Target'),
    };
    final strings = archive.findFile('xl/sharedStrings.xml') == null
        ? <String>[]
        : xml('xl/sharedStrings.xml').descendantElements
              .where((e) => e.name.local == 'si')
              .map(
                (e) => e.descendantElements
                    .where((e) => e.name.local == 't')
                    .map((e) => e.innerText)
                    .join(),
              )
              .toList();
    final dateStyles = <int>{};
    if (archive.findFile('xl/styles.xml') != null) {
      final styles = xml('xl/styles.xml');
      final dateFormats = <int>{14, 15, 16, 17, 18, 19, 20, 21, 22, 45, 46, 47};
      for (final format in styles.descendantElements.where(
        (e) => e.name.local == 'numFmt',
      )) {
        final id = int.tryParse(format.getAttribute('numFmtId') ?? '');
        final code = (format.getAttribute('formatCode') ?? '')
            .replaceAll(
              RegExp(
                r'"[^"]*"|\\.|\[(?![hms]+\])[^\]]+\]',
                caseSensitive: false,
              ),
              '',
            )
            .toLowerCase();
        if (id != null && RegExp(r'[ydhs]|m{2,}').hasMatch(code)) {
          dateFormats.add(id);
        }
      }
      final xfs = styles.descendantElements
          .where((e) => e.name.local == 'cellXfs')
          .firstOrNull;
      if (xfs != null) {
        for (final (i, xf) in xfs.childElements.indexed) {
          if (dateFormats.contains(
            int.tryParse(xf.getAttribute('numFmtId') ?? ''),
          )) {
            dateStyles.add(i);
          }
        }
      }
    }
    final uses1904 = const {'1', 'true'}.contains(
      workbook.descendantElements
          .where((e) => e.name.local == 'workbookPr')
          .firstOrNull
          ?.getAttribute('date1904'),
    );
    final tables = <DataTableFile>[];
    var cells = 0;
    for (final sheet in workbook.descendantElements.where(
      (e) => e.name.local == 'sheet',
    )) {
      final id = sheet.attributes
          .where((a) => a.name.local == 'id')
          .firstOrNull
          ?.value;
      final target = targets[id];
      if (target == null) continue;
      final path = target.startsWith('/')
          ? target.substring(1)
          : Uri.parse('xl/').resolve(target).toString();
      if (!path.startsWith('xl/worksheets/')) continue;
      final rows = <List<String>>[];
      final rowNumbers = <int>[];
      var lastRow = 0;
      for (final element in xml(
        path,
      ).descendantElements.where((e) => e.name.local == 'row')) {
        final number =
            int.tryParse(element.getAttribute('r') ?? '') ?? lastRow + 1;
        lastRow = number;
        final row = <String>[];
        for (final c in element.childElements.where(
          (e) => e.name.local == 'c',
        )) {
          final address = c.getAttribute('r') ?? '';
          final letters = RegExp(r'^[A-Z]+').stringMatch(address) ?? '';
          var index = 0;
          for (final letter in letters.codeUnits) {
            index = index * 26 + letter - 64;
          }
          index = index == 0 ? row.length : index - 1;
          if (index >= 16384) throw const FormatException('invalid column');
          while (row.length <= index) {
            row.add('');
            if (++cells > maxTableCells) {
              throw const ChatError('ملف Excel يتجاوز 200 ألف خلية.');
            }
          }
          final type = c.getAttribute('t');
          final value =
              c.childElements
                  .where((e) => e.name.local == 'v')
                  .firstOrNull
                  ?.innerText ??
              '';
          row[index] = switch (type) {
            's' => strings[int.parse(value)],
            'inlineStr' =>
              c.descendantElements
                  .where((e) => e.name.local == 't')
                  .map((e) => e.innerText)
                  .join(),
            'b' => value == '1' ? 'true' : 'false',
            'e' => '',
            _
                when dateStyles.contains(
                  int.tryParse(c.getAttribute('s') ?? ''),
                ) =>
              _excelDate(value, uses1904),
            _ => value,
          };
        }
        if (row.any((value) => value.isNotEmpty)) {
          rows.add(row);
          rowNumbers.add(number);
        }
      }
      if (rows.isNotEmpty) {
        tables.add(
          DataTableFile(
            sheet.getAttribute('name') ?? 'Sheet ${tables.length + 1}',
            rows,
            sourceRows: rowNumbers,
          ),
        );
      }
    }
    if (tables.isEmpty) {
      throw const ChatError('لم أجد خلايا قابلة للقراءة في ملف Excel.');
    }
    return tables;
  } on ChatError {
    rethrow;
  } catch (_) {
    throw const ChatError('تعذّرت قراءة ملف Excel (xlsx).');
  }
}

String _excelDate(String value, bool uses1904) {
  final days = double.tryParse(value);
  if (days == null || !days.isFinite || days.abs() > 3000000) return value;
  // Excel's 1900 system includes a fictitious leap day (serial 60).
  if (!uses1904 && days.floor() == 60) return '1900-02-29 (Excel)';
  final base = uses1904
      ? DateTime.utc(1904)
      : DateTime.utc(1899, 12, days < 60 ? 31 : 30);
  return base
      .add(Duration(milliseconds: (days * Duration.millisecondsPerDay).round()))
      .toIso8601String();
}

String encodeWorkbook(List<DataTableFile> tables) => jsonEncode([
  for (final table in tables)
    {
      'name': table.name,
      'rows': table.allRows,
      'source_rows': table.sourceRows,
    },
]);

List<DataTableFile> attachmentTables(Attachment file) {
  final extension = file.name?.split('.').last.toLowerCase();
  if (file.mime == workbookMime) {
    try {
      final data = jsonDecode(utf8.decode(file.bytes)) as List;
      return [
        for (final sheet in data.cast<Json>())
          DataTableFile(
            sheet['name'] as String,
            (sheet['rows'] as List)
                .map((row) => (row as List).cast<String>())
                .toList(),
            sourceRows: (sheet['source_rows'] as List?)?.cast<int>(),
          ),
      ];
    } catch (_) {
      throw const ChatError('تعذّرت قراءة بيانات المصنف المحفوظ.');
    }
  }
  if (file.isText && (extension == 'csv' || extension == 'tsv')) {
    return [
      DataTableFile(
        'Sheet 1',
        delimitedRows(
          utf8.decode(file.bytes),
          delimiter: extension == 'tsv' ? '\t' : null,
        ),
      ),
    ];
  }
  return const [];
}
