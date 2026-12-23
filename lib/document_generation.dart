import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'chat.dart';

const maxGeneratedFileBytes = 5 * 1024 * 1024;
const maxDocumentInput = 160000;

const documentFormats = {
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'pdf': 'application/pdf',
  'csv': 'text/csv',
  'txt': 'text/plain',
  'md': 'text/markdown',
};

typedef PdfGenerator = Future<Uint8List> Function(
  List<({String text, bool heading})> blocks,
);

/// Generates real, self-contained files from validated data. No macros,
/// external connections, formulas or remote resources are included.
Future<Attachment> generateDocument(Json args, {PdfGenerator? pdf}) async {
  if (jsonEncode(args).length > maxDocumentInput) {
    throw const ChatError('The document input is too large.');
  }
  final format = args['format'];
  if (format is! String || !documentFormats.containsKey(format)) {
    throw const ChatError('Choose docx, xlsx, pptx, pdf, csv, txt or md.');
  }
  final title = _text(args['title'], 200, fallback: 'Document');
  final requested = _text(args['filename'], 120, fallback: title);
  final basename = requested
      .replaceAll(RegExp(r'\.[A-Za-z0-9]{1,8}$'), '')
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'^\.+|[. ]+$'), '')
      .trim();
  final name = '${basename.isEmpty ? 'document' : basename}.$format';
  final Uint8List bytes;
  switch (format) {
    case 'xlsx':
      bytes = _xlsx(_sheets(args));
    case 'csv':
      final rows = _sheets(args).first.rows;
      String cell(Object? v) {
        final text = v?.toString() ?? '';
        // Spreadsheet apps treat leading formula characters in CSV as code.
        final safe = v is String && RegExp(r'^\s*[=+\-@]').hasMatch(v)
            ? "'$text"
            : text;
        return '"${safe.replaceAll('"', '""')}"';
      }
      bytes = Uint8List.fromList(
        utf8.encode(
          '\ufeff${rows.map((row) => row.map(cell).join(',')).join('\r\n')}\r\n',
        ),
      );
    case 'pptx':
      bytes = _pptx(_slides(args, title));
    case 'docx':
      bytes = _docx(title, _sections(args));
    case 'pdf':
      if (pdf == null) {
        throw const ChatError('PDF generation is unavailable on this device.');
      }
      final sections = _sections(args);
      bytes = await pdf([
        (text: title, heading: true),
        for (final section in sections) ...[
          if (section.heading.isNotEmpty)
            (text: section.heading, heading: true),
          for (final paragraph in section.paragraphs)
            (text: paragraph, heading: false),
          for (final row in section.table)
            (
              text: row.map((v) => v?.toString() ?? '').join('  |  '),
              heading: false,
            ),
        ],
      ]);
    case 'txt':
    case 'md':
      final sections = _sections(args);
      bytes = Uint8List.fromList(
        utf8.encode(
          [
            format == 'md' ? '# $title' : title,
            for (final section in sections) ...[
              if (section.heading.isNotEmpty)
                format == 'md' ? '## ${section.heading}' : section.heading,
              ...section.paragraphs,
              if (section.table.isNotEmpty) ...[
                if (format == 'md') ...[
                  _markdownRow(section.table.first),
                  _markdownRow(List.filled(section.table.first.length, '---')),
                  for (final row in section.table.skip(1)) _markdownRow(row),
                ] else
                  for (final row in section.table)
                    row.map((v) => v?.toString() ?? '').join('\t'),
              ],
            ],
          ].join('\n\n'),
        ),
      );
    default:
      throw const ChatError('Unsupported document format.');
  }
  if (bytes.isEmpty || bytes.length > maxGeneratedFileBytes) {
    throw const ChatError('Generated file is empty or exceeds 5 MB.');
  }
  return Attachment(bytes, documentFormats[format]!, name: name);
}

String _markdownRow(List<Object?> row) =>
    '| ${row.map((v) => (v?.toString() ?? '').replaceAll('|', r'\|').replaceAll('\n', ' ')).join(' | ')} |';

String _text(Object? value, int max, {String fallback = ''}) {
  if (value == null) return fallback;
  if (value is! String || value.length > max) {
    throw const ChatError('Invalid or oversized document text.');
  }
  return value.replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '');
}

List<String> _paragraphs(
  Object? value, {
  int limit = 200,
  int maxLength = 20000,
}) {
  if (value == null) return [];
  if (value is! List || value.length > limit) {
    throw const ChatError('Too many paragraphs or bullets.');
  }
  return [for (final p in value) _text(p, maxLength)];
}

List<List<Object?>> _rows(Object? value) {
  if (value == null) return [];
  if (value is! List || value.length > 5000) {
    throw const ChatError('Invalid table rows.');
  }
  var cells = 0;
  return [
    for (final row in value)
      if (row is List && row.length <= 100 && (cells += row.length) <= 20000)
        [
          for (final cell in row)
            if (cell == null || cell is bool || (cell is num && cell.isFinite))
              cell
            else
              _text(cell, 10000),
        ]
      else
        throw const ChatError('A table exceeds the row, column or cell limit.'),
  ];
}

typedef _Section = ({
  String heading,
  List<String> paragraphs,
  List<List<Object?>> table,
});
List<_Section> _sections(Json args) {
  final supplied = args['sections'];
  if (supplied != null && (supplied is! List || supplied.length > 50)) {
    throw const ChatError('Invalid sections.');
  }
  final sections = <_Section>[
    if (args['content'] != null)
      (heading: '', paragraphs: [_text(args['content'], 60000)], table: []),
    if (supplied is List)
      for (final section in supplied)
        if (section is Map)
          (
            heading: _text(section['heading'], 300),
            paragraphs: _paragraphs(section['paragraphs']),
            table: _rows(section['table']),
          )
        else
          throw const ChatError('Invalid document section.'),
  ];
  if (sections.isEmpty) {
    throw const ChatError('Supply document content or sections.');
  }
  return sections;
}

typedef _Sheet = ({String name, List<List<Object?>> rows});
List<_Sheet> _sheets(Json args) {
  final input = args['sheets'];
  if (input == null) {
    final rows = _rows(args['rows']);
    if (rows.isEmpty) throw const ChatError('Supply spreadsheet rows.');
    return [(name: 'Sheet1', rows: rows)];
  }
  if (input is! List || input.isEmpty || input.length > 10) {
    throw const ChatError('Supply one to ten sheets.');
  }
  final seen = <String>{};
  return [
    for (final (i, raw) in input.indexed)
      if (raw is Map)
        (() {
          final name = _text(raw['name'], 31, fallback: 'Sheet${i + 1}')
              .replaceAll(RegExp(r'[\\/?:*\[\]]'), '_')
              .trim()
              .replaceAll(RegExp(r"^'+|'+$"), '');
          if (name.isEmpty || !seen.add(name.toLowerCase())) {
            throw const ChatError('Sheet names must be unique and nonempty.');
          }
          final rows = _rows(raw['rows']);
          if (rows.isEmpty) throw const ChatError('Supply spreadsheet rows.');
          return (name: name, rows: rows);
        })()
      else
        throw const ChatError('Invalid worksheet.'),
  ];
}

typedef _Slide = ({String title, List<String> bullets});
List<_Slide> _slides(Json args, String title) {
  final data = args['slides'];
  if (data is! List || data.isEmpty || data.length > 30) {
    throw const ChatError('Supply one to thirty slides.');
  }
  return [
    for (final raw in data)
      if (raw is Map)
        (
          title: _text(raw['title'], 180, fallback: title),
          bullets: _paragraphs(raw['bullets'], limit: 10, maxLength: 500),
        )
      else
        throw const ChatError('Invalid presentation slide.'),
  ];
}

String _x(Object? value) => (value?.toString() ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
bool _rtl(String text) => RegExp(r'[\u0590-\u08ff]').hasMatch(text);

const _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const _relNs = 'http://schemas.openxmlformats.org/package/2006/relationships';
const _odRel =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _ctNs = 'http://schemas.openxmlformats.org/package/2006/content-types';

String _relationships(List<({String id, String type, String target})> rels) =>
    '$_xml<Relationships xmlns="$_relNs">${rels.map((r) => '<Relationship Id="${r.id}" Type="$_odRel/${r.type}" Target="${_x(r.target)}"/>').join()}</Relationships>';

String _types(Map<String, String> overrides) =>
    '$_xml<Types xmlns="$_ctNs"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>${overrides.entries.map((e) => '<Override PartName="/${e.key}" ContentType="${e.value}"/>').join()}</Types>';

Uint8List _zip(Map<String, String> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
String _wordParagraph(String text, {int size = 22, bool bold = false}) {
  final rtl = _rtl(text);
  return '<w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}<w:spacing w:after="140"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>${bold ? '<w:b/>' : ''}<w:sz w:val="$size"/><w:szCs w:val="$size"/>${rtl ? '<w:rtl/>' : ''}</w:rPr><w:t xml:space="preserve">${_x(text)}</w:t></w:r></w:p>';
}

String _wordTable(List<List<Object?>> rows) {
  if (rows.isEmpty) return '';
  final width = rows.fold(0, (n, row) => row.length > n ? row.length : n);
  if (width == 0) return '';
  final borders = [
    'top',
    'left',
    'bottom',
    'right',
    'insideH',
    'insideV',
  ].map((edge) => '<w:$edge w:val="single" w:sz="4" w:color="CBD5E1"/>').join();
  return '<w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/><w:tblBorders>$borders</w:tblBorders></w:tblPr><w:tblGrid>${List.filled(width, '<w:gridCol w:w="${9000 ~/ width}"/>').join()}</w:tblGrid>${[for (final (i, row) in rows.indexed) '<w:tr>${List.generate(width, (j) => '<w:tc><w:tcPr><w:tcW w:w="${9000 ~/ width}" w:type="dxa"/>${i == 0 ? '<w:shd w:fill="E2E8F0"/>' : ''}</w:tcPr>${_wordParagraph(j < row.length ? row[j]?.toString() ?? '' : '', bold: i == 0)}</w:tc>').join()}</w:tr>'].join()}</w:tbl>';
}

Uint8List _docx(String title, List<_Section> sections) => _zip({
  '[Content_Types].xml': _types({
    'word/document.xml': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml',
  }),
  '_rels/.rels': _relationships([
    (id: 'rId1', type: 'officeDocument', target: 'word/document.xml'),
  ]),
  'word/document.xml':
      '$_xml<w:document xmlns:w="$_w"><w:body>${_wordParagraph(title, size: 44, bold: true)}${[
        for (final section in sections) ...[if (section.heading.isNotEmpty) _wordParagraph(section.heading, size: 30, bold: true), for (final paragraph in section.paragraphs)
          for (final line in paragraph.split('\n')) _wordParagraph(line), _wordTable(section.table)],
      ].join()}<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1120" w:bottom="1440" w:left="1120" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr></w:body></w:document>',
});

const _s = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
String _cellRef(int column, int row) {
  var n = column + 1;
  var letters = '';
  while (n > 0) {
    n--;
    letters = String.fromCharCode(65 + n % 26) + letters;
    n ~/= 26;
  }
  return '$letters$row';
}

String _sheetXml(_Sheet sheet) {
  final rtl = sheet.rows
      .take(5)
      .expand((r) => r)
      .any((v) => v is String && _rtl(v));
  return '$_xml<worksheet xmlns="$_s"><sheetViews><sheetView workbookViewId="0"${rtl ? ' rightToLeft="1"' : ''}/></sheetViews><sheetData>${[
    for (final (i, row) in sheet.rows.indexed) '<row r="${i + 1}">${[for (final (j, value) in row.indexed)
        if (value != null) switch (value) {
            num v => '<c r="${_cellRef(j, i + 1)}"><v>$v</v></c>',
            bool v => '<c r="${_cellRef(j, i + 1)}" t="b"><v>${v ? 1 : 0}</v></c>',
            _ => '<c r="${_cellRef(j, i + 1)}" t="inlineStr"><is><t xml:space="preserve">${_x(value)}</t></is></c>',
          }].join()}</row>',
  ].join()}</sheetData></worksheet>';
}

Uint8List _xlsx(List<_Sheet> sheets) => _zip({
  '[Content_Types].xml': _types({
    'xl/workbook.xml': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml',
    for (var i = 0; i < sheets.length; i++) 'xl/worksheets/sheet${i + 1}.xml': 'application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml',
  }),
  '_rels/.rels': _relationships([
    (id: 'rId1', type: 'officeDocument', target: 'xl/workbook.xml'),
  ]),
  'xl/workbook.xml':
      '$_xml<workbook xmlns="$_s" xmlns:r="$_odRel"><sheets>${[for (final (i, sheet) in sheets.indexed) '<sheet name="${_x(sheet.name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}</sheets></workbook>',
  'xl/_rels/workbook.xml.rels': _relationships([
    for (var i = 0; i < sheets.length; i++)
      (
        id: 'rId${i + 1}',
        type: 'worksheet',
        target: 'worksheets/sheet${i + 1}.xml',
      ),
  ]),
  for (final (i, sheet) in sheets.indexed)
    'xl/worksheets/sheet${i + 1}.xml': _sheetXml(sheet),
});

const _p = 'http://schemas.openxmlformats.org/presentationml/2006/main';
const _a = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const _pNamespaces = 'xmlns:p="$_p" xmlns:a="$_a" xmlns:r="$_odRel"';
const _group =
    '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>';
const _map =
    '<p:clrMap accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" bg1="lt1" bg2="lt2" folHlink="folHlink" hlink="hlink" tx1="dk1" tx2="dk2"/>';
String _drawingParagraph(String text, {required bool title}) =>
    '<a:p><a:pPr algn="${_rtl(text) ? 'r' : 'l'}" rtl="${_rtl(text) ? 1 : 0}">${title ? '' : '<a:buChar char="•"/>'}</a:pPr><a:r><a:rPr lang="${_rtl(text) ? 'ar-SA' : 'en-US'}" sz="${title ? 3600 : 2400}" b="${title ? 1 : 0}"><a:solidFill><a:srgbClr val="${title ? '0F766E' : '0F172A'}"/></a:solidFill><a:latin typeface="Arial"/><a:cs typeface="Arial"/></a:rPr><a:t>${_x(text)}</a:t></a:r></a:p>';
String _shape(int id, String name, List<String> text, {required bool title}) =>
    '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$name"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="${title ? 457200 : 1800000}"/><a:ext cx="10820400" cy="${title ? 1100000 : 4500000}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap="square"><a:normAutofit/></a:bodyPr><a:lstStyle/>${(text.isEmpty ? [''] : text).map((t) => _drawingParagraph(t, title: title)).join()}</p:txBody></p:sp>';
String _slideXml(_Slide slide) =>
    '$_xml<p:sld $_pNamespaces><p:cSld><p:spTree>$_group${_shape(2, 'Title', [slide.title], title: true)}${_shape(3, 'Content', slide.bullets, title: false)}</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>';
String _theme() {
  const colors = {
    'dk1': '0F172A',
    'lt1': 'FFFFFF',
    'dk2': '1E293B',
    'lt2': 'F1F5F9',
    'accent1': '0F766E',
    'accent2': '0EA5E9',
    'accent3': 'F59E0B',
    'accent4': '6366F1',
    'accent5': '10B981',
    'accent6': 'EC4899',
    'hlink': '2563EB',
    'folHlink': '7C3AED',
  };
  const font =
      '<a:latin typeface="Arial"/><a:ea typeface="Arial"/><a:cs typeface="Arial"/>';
  const fill = '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>';
  const line =
      '<a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>';
  return '$_xml<a:theme xmlns:a="$_a" name="MWAPI"><a:themeElements><a:clrScheme name="MWAPI">${colors.entries.map((e) => '<a:${e.key}><a:srgbClr val="${e.value}"/></a:${e.key}>').join()}</a:clrScheme><a:fontScheme name="Arial"><a:majorFont>$font</a:majorFont><a:minorFont>$font</a:minorFont></a:fontScheme><a:fmtScheme name="MWAPI"><a:fillStyleLst>$fill$fill$fill</a:fillStyleLst><a:lnStyleLst>$line$line$line</a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst>$fill$fill$fill</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>';
}

Uint8List _pptx(List<_Slide> slides) => _zip({
  '[Content_Types].xml': _types({
    'ppt/presentation.xml': 'application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml',
    'ppt/slideMasters/slideMaster1.xml': 'application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml',
    'ppt/slideLayouts/slideLayout1.xml': 'application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml',
    'ppt/theme/theme1.xml':
        'application/vnd.openxmlformats-officedocument.theme+xml',
    for (var i = 0; i < slides.length; i++) 'ppt/slides/slide${i + 1}.xml': 'application/vnd.openxmlformats-officedocument.presentationml.slide+xml',
  }),
  '_rels/.rels': _relationships([
    (id: 'rId1', type: 'officeDocument', target: 'ppt/presentation.xml'),
  ]),
  'ppt/presentation.xml':
      '$_xml<p:presentation $_pNamespaces><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>${[for (var i = 0; i < slides.length; i++) '<p:sldId id="${256 + i}" r:id="rId${i + 2}"/>'].join()}</p:sldIdLst><p:sldSz cx="12192000" cy="6858000" type="screen16x9"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>',
  'ppt/_rels/presentation.xml.rels': _relationships([
    (id: 'rId1', type: 'slideMaster', target: 'slideMasters/slideMaster1.xml'),
    for (var i = 0; i < slides.length; i++)
      (id: 'rId${i + 2}', type: 'slide', target: 'slides/slide${i + 1}.xml'),
  ]),
  'ppt/slideMasters/slideMaster1.xml':
      '$_xml<p:sldMaster $_pNamespaces><p:cSld><p:spTree>$_group</p:spTree></p:cSld>$_map<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>',
  'ppt/slideMasters/_rels/slideMaster1.xml.rels': _relationships([
    (
      id: 'rId1',
      type: 'slideLayout',
      target: '../slideLayouts/slideLayout1.xml',
    ),
    (id: 'rId2', type: 'theme', target: '../theme/theme1.xml'),
  ]),
  'ppt/slideLayouts/slideLayout1.xml':
      '$_xml<p:sldLayout $_pNamespaces type="blank" preserve="1"><p:cSld name="Blank"><p:spTree>$_group</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>',
  'ppt/slideLayouts/_rels/slideLayout1.xml.rels': _relationships([
    (
      id: 'rId1',
      type: 'slideMaster',
      target: '../slideMasters/slideMaster1.xml',
    ),
  ]),
  'ppt/theme/theme1.xml': _theme(),
  for (final (i, slide) in slides.indexed) ...{
    'ppt/slides/slide${i + 1}.xml': _slideXml(slide),
    'ppt/slides/_rels/slide${i + 1}.xml.rels': _relationships([
      (
        id: 'rId1',
        type: 'slideLayout',
        target: '../slideLayouts/slideLayout1.xml',
      ),
    ]),
  },
});
