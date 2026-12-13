import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:xml/xml.dart';

import 'chat.dart';

/// The largest picture the app sends.
const maxImageBytes = 5 * 1024 * 1024;

/// The largest PDF or Word file the app reads.
const maxFileBytes = 10 * 1024 * 1024;

/// The most text a file may add to a message, about 75,000 tokens.
const maxTextBytes = 300 * 1024;

const _unsupported =
    'لا يمكن إرسال هذا النوع من الملفات. أرسل PDF أو مستند Word (docx) أو ملفاً نصياً أو صورة.';

/// Opens the system file picker and reads the chosen file. Null when the
/// user cancels.
Future<Attachment?> pickAttachment() async {
  final file = await FilePicker.pickFile();
  if (file == null) return null;
  final size = await file.length();
  if (size != null && size > maxFileBytes) {
    throw const ChatError('اختر ملفاً حجمه 10 ميغابايت أو أقل.');
  }
  return readFile(file.name, await file.readAsBytes());
}

/// Turns a picked file into an attachment the model can read: a picture,
/// a PDF, or text. Word documents become their text.
Attachment readFile(String name, Uint8List bytes) {
  if (Attachment.imageMime(bytes) case final mime?) {
    if (bytes.length > maxImageBytes) {
      throw const ChatError('اختر صورة حجمها 5 ميغابايت أو أقل.');
    }
    return Attachment(bytes, mime, name: name);
  }
  if (bytes.length > maxFileBytes) {
    throw const ChatError('اختر ملفاً حجمه 10 ميغابايت أو أقل.');
  }
  if (_starts(bytes, ascii.encode('%PDF-'))) {
    return Attachment(bytes, 'application/pdf', name: name);
  }
  final extension = name.contains('.')
      ? name.split('.').last.toLowerCase()
      : '';
  final String text;
  if (_starts(bytes, const [0x50, 0x4b, 3, 4])) {
    // A zip: Word documents are zips of XML. Other Office files are not
    // read, so they are refused rather than sent as noise.
    if (extension != 'docx') throw const ChatError(_unsupported);
    text = wordText(bytes);
    if (text.trim().isEmpty) {
      throw const ChatError('لم أجد نصاً في مستند Word.');
    }
  } else {
    text = _plainText(bytes) ?? (throw const ChatError(_unsupported));
  }
  final encoded = utf8.encode(text);
  if (encoded.length > maxTextBytes) {
    throw const ChatError(
      'نص الملف أطول من 300 كيلوبايت. أرسل جزءاً منه أو لخّصه.',
    );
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
    if (entry == null) throw const ChatError('مستند Word تالف أو غير مدعوم.');
    document = XmlDocument.parse(utf8.decode(entry.content));
  } on ChatError {
    rethrow;
  } catch (_) {
    throw const ChatError('تعذّرت قراءة مستند Word.');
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
String sizeLabel(int bytes) => switch (bytes) {
  < 1024 => '$bytes بايت',
  < 1024 * 1024 => '${(bytes / 1024).toStringAsFixed(0)} كيلوبايت',
  _ => '${(bytes / 1024 / 1024).toStringAsFixed(1)} ميغابايت',
};

/// What kind of file this is, in a word: PDF, Word, CSV, TXT…
String kindLabel(Attachment file) {
  if (file.isPdf) return 'PDF';
  final name = file.name ?? '';
  final extension = name.contains('.') ? name.split('.').last : '';
  if (extension.toLowerCase() == 'docx') return 'Word';
  return extension.isEmpty ? 'نص' : extension.toUpperCase();
}

bool _starts(Uint8List bytes, List<int> signature) {
  if (bytes.length < signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  return true;
}
