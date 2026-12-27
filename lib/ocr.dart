import 'dart:convert';

import 'package:flutter/services.dart';

import 'chat.dart';
import 'pdf_text.dart';
import 'localization.dart';

const ocrPageLimit = 6;

final ocrRequest = RegExp(
  r'\bocr\b|transcrib|extract (?:the )?text|scanned (?:pdf|document)|استخراج النص|استخرج النص|النص الموجود في الصورة|ممسوح ضوئ|مسح ضوئي',
  caseSensitive: false,
);

class OcrPages {
  const OcrPages(this.pages, this.total);
  final List<Uint8List> pages;
  final int total;
}

Future<OcrPages?> rasterizeOcrPdf(Attachment file) async {
  try {
    final result = await const MethodChannel('mwapi/files')
        .invokeMapMethod<String, dynamic>('renderOcrPages', file.bytes);
    if (result == null) return null;
    final pages = (result['pages'] as List).cast<Uint8List>();
    final total = result['total'] as int;
    if (pages.isEmpty || pages.length > ocrPageLimit || total < pages.length) {
      return null;
    }
    return OcrPages(pages, total);
  } catch (_) {
    return null;
  }
}

/// Converts an image or scanned PDF into a text attachment. The recognition
/// callback uses the user's selected vision model and gateway.
Future<Attachment> recognizeAttachment(
  Attachment file,
  Future<String> Function(Attachment image, int page, int total) recognize, {
  Future<OcrPages?> Function(Attachment) render = rasterizeOcrPdf,
}) async {
  final output = StringBuffer();
  if (file.isImage) {
    output.write(await recognize(file, 1, 1));
  } else if (file.isPdf) {
    final text = await extractPdfText(file);
    if (text?.allPagesReadable == true) {
      for (var index = 0; index < text!.pages.length; index++) {
        output.writeln('\n--- Page ${index + 1} ---\n${text.pages[index]}');
      }
    } else {
      final raster = await render(file);
      if (raster == null) {
        throw ChatError(appSource.couldNotRenderPdfPagesForOcr);
      }
      for (var index = 0; index < raster.pages.length; index++) {
        final image = Attachment(
          raster.pages[index],
          'image/jpeg',
          name: 'page-${index + 1}.jpg',
        );
        output.writeln('\n--- Page ${index + 1} ---');
        output.writeln(await recognize(image, index + 1, raster.total));
      }
      if (raster.total > raster.pages.length) {
        output.writeln(
          '\n[OCR: only the first ${raster.pages.length} of ${raster.total} pages were processed.]',
        );
      }
    }
  } else {
    throw ChatError(appSource.chooseAnImageOrPdfToExtract);
  }
  final text = output.toString().trim();
  if (text.isEmpty) throw ChatError(appSource.noReadableTextWasFound);
  return Attachment(
    Uint8List.fromList(utf8.encode(text)),
    'text/plain',
    name: '${file.name ?? 'image'}.ocr.txt',
  );
}
