import 'package:flutter/services.dart';

import 'chat.dart';
import 'file_knowledge.dart';

/// The platform may not offer a PDF text layer (older Android or scanned PDFs).
/// In that case the original document is still sent using the existing API path.
Future<PdfText?> extractPdfText(Attachment file) async {
  try {
    const channel = MethodChannel('mwapi/files');
    final response = await channel.invokeMapMethod<String, dynamic>(
      'extractPdfText',
      file.bytes,
    );
    if (response == null || response['pages'] is! List) return null;
    final pages = (response['pages'] as List).cast<String>();
    if (pages.every((page) => page.trim().isEmpty)) return null;
    return PdfText(pages, complete: response['complete'] == true);
  } catch (_) {
    return null;
  }
}
