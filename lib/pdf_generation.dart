import 'package:flutter/services.dart';

import 'chat.dart';

Future<Uint8List> generatePlatformPdf(
  List<({String text, bool heading})> blocks,
) async {
  try {
    final bytes = await const MethodChannel('mwapi/files')
        .invokeMethod<Uint8List>('generatePdf', [
          for (final block in blocks)
            {'text': block.text, 'heading': block.heading},
        ]);
    if (bytes != null && bytes.isNotEmpty) return bytes;
  } catch (_) {
    // The platform might not expose the document-generation bridge.
  }
  throw const ChatError('تعذّر إنشاء ملف PDF على هذا الجهاز.');
}
