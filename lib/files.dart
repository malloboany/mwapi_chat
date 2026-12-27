import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:xml/xml.dart';

import 'chat.dart';
import 'data_tables.dart';

import 'package:intl/intl.dart';

import 'localization.dart';

/// The largest picture the app sends.
const maxImageBytes = 5 * 1024 * 1024;

/// The largest PDF or Word file the app reads.
const maxFileBytes = 10 * 1024 * 1024;

/// The most extracted text stored locally. Large files are retrieved in chunks.
const maxTextBytes = 2 * 1024 * 1024;

final _unsupported = appSource.unsupportedFileTypeChoosePdfWordDocx;

/// Opens the system file picker and reads the chosen file. Null when the
/// user cancels.
Future<Attachment?> pickAttachment({bool imagesOnly = false}) async {
  try {
    final file = await FilePicker.pickFile(
      type: imagesOnly ? FileType.image : FileType.any,
    );
    if (file == null) return null;
    final size = await file.length();
    if (size != null && size > maxFileBytes) {
      throw ChatError(appSource.chooseAFileOf10MbOr);
    }
    final bytes = await file.readAsBytes();
    final input = (name: file.name, bytes: bytes);
    return bytes.length > 100000
        ? await compute(_readPicked, input)
        : _readPicked(input);
  } finally {
    // The attachment already owns its bytes. Clear copies made by the picker,
    // including copies of files selected in temporary conversations.
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {
      // Some platforms do not implement temporary-file cleanup.
    }
  }
}

Attachment _readPicked(({String name, Uint8List bytes}) input) =>
    readFile(input.name, input.bytes);

/// Turns a picked file into an attachment the model can read: a picture,
/// a PDF, or text. Word documents become their text.
Attachment readFile(String name, Uint8List bytes) {
  if (Attachment.imageMime(bytes) case final mime?) {
    if (bytes.length > maxImageBytes) {
      throw ChatError(appSource.chooseAnImageOf5MbOr);
    }
    return Attachment(bytes, mime, name: name);
  }
  if (bytes.length > maxFileBytes) {
    throw ChatError(appSource.chooseAFileOf10MbOr);
  }
  if (_starts(bytes, ascii.encode('%PDF-'))) {
    return Attachment(bytes, 'application/pdf', name: name);
  }
  final extension = name.contains('.')
      ? name.split('.').last.toLowerCase()
      : '';
  if (extension == 'xlsx' && !_starts(bytes, const [0x50, 0x4b, 3, 4])) {
    throw ChatError(appSource.couldNotReadExcelXlsxFile);
  }
  final String text;
  if (_starts(bytes, const [0x50, 0x4b, 3, 4])) {
    if (extension == 'xlsx') {
      final workbook = utf8.encode(encodeWorkbook(readWorkbook(bytes)));
      if (workbook.length > maxTextBytes) {
        throw ChatError(appSource.extractedExcelDataExceeds2Mb);
      }
      return Attachment(workbook, workbookMime, name: name);
    }
    if (extension != 'docx') throw ChatError(_unsupported);
    text = wordText(bytes);
    if (text.trim().isEmpty) {
      throw ChatError(appSource.noTextWasFoundInTheWord);
    }
  } else {
    text = _plainText(bytes) ?? (throw ChatError(_unsupported));
  }
  final encoded = utf8.encode(text);
  if (encoded.length > maxTextBytes) {
    throw ChatError(appSource.fileTextExceeds2MbSendAn);
  }
  if (extension == 'csv' || extension == 'tsv') {
    final rows = delimitedRows(
      text,
      delimiter: extension == 'tsv' ? '\t' : null,
    );
    if (rows.isEmpty) {
      throw ChatError(appSource.noReadableTableDataWasFound);
    }
  }
  return Attachment(encoded, 'text/plain', name: name);
}

/// UTF-8 text without its byte order mark, or null for binary data.
String? _plainText(Uint8List bytes) {
  try {
    var text = utf8.decode(bytes);
    if (text.startsWith('﻿')) text = text.substring(1);
    return text.contains('\u0000') ? null : text;
  } on FormatException {
    return null;
  }
}

/// The paragraphs of a Word (.docx) document, one per line.
String wordText(Uint8List bytes) {
  final XmlDocument document;
  try {
    final entry = ZipDecoder().decodeBytes(bytes).findFile('word/document.xml');
    if (entry == null) {
      throw ChatError(appSource.wordDocumentIsDamagedOrUnsupported);
    }
    document = XmlDocument.parse(utf8.decode(entry.content));
  } on ChatError {
    rethrow;
  } catch (_) {
    throw ChatError(appSource.couldNotReadWordDocument);
  }
  final lines = <String>[];
  for (final paragraph in document.findAllElements('w:p')) {
    final line = StringBuffer();
    for (final node in paragraph.descendantElements) {
      switch (node.name.qualified) {
        case 'w:t':
          line.write(node.innerText);
        case 'w:tab':
          line.write('\t');
        case 'w:br' || 'w:cr':
          line.write('\n');
      }
    }
    lines.add(line.toString());
  }
  return lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// A file's size in Arabic units.
String sizeLabel(int bytes, {AppLocalizations? strings}) {
  final labels = strings ?? appSource;
  String number(num value, int fractionDigits) => strings == null
      ? value.toStringAsFixed(fractionDigits)
      : NumberFormat.decimalPatternDigits(
          locale: labels.localeName,
          decimalDigits: fractionDigits,
        ).format(value);

  return switch (bytes) {
    < 1024 => labels.fileSizeBytes(number(bytes, 0)),
    < 1024 * 1024 => labels.fileSizeKilobytes(number(bytes / 1024, 0)),
    _ => labels.fileSizeMegabytes(number(bytes / (1024 * 1024), 1)),
  };
}

/// What kind of file this is, in a word: PDF, Word, CSV, TXT…
String kindLabel(Attachment file) {
  if (file.isPdf) return 'PDF';
  final name = file.name ?? '';
  final extension = name.contains('.') ? name.split('.').last : '';
  if (extension.toLowerCase() == 'docx') return 'Word';
  return extension.isEmpty ? appSource.text : extension.toUpperCase();
}

bool _starts(Uint8List bytes, List<int> signature) {
  if (bytes.length < signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  return true;
}
