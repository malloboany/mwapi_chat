import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/ocr.dart';
import 'package:mwapi_chat/voice.dart';

void main() {
  test('speech streams complete sentences without repeating final text', () {
    final buffer = SpeechStreamBuffer();
    expect(buffer.update('مرحباً'), isEmpty);
    expect(buffer.update('مرحباً! '), ['مرحباً!']);
    expect(buffer.update('مرحباً! كيف حالك؟ الآن'), ['كيف حالك؟']);
    expect(buffer.update('مرحباً! كيف حالك؟ الآن', complete: true), ['الآن']);
    expect(buffer.update('مرحباً! كيف حالك؟ الآن', complete: true), isEmpty);
  });

  test(
    'speech skips code across streaming chunks and resets for tool rounds',
    () {
      final buffer = SpeechStreamBuffer();
      expect(buffer.update('Here is code.\n```python\nprint('), [
        'Here is code.',
      ]);
      expect(
        buffer.update('Here is code.\n```python\nprint(1)\n```\nNext.'),
        isEmpty,
      );
      expect(
        buffer.update(
          'Here is code.\n```python\nprint(1)\n```\nNext.',
          complete: true,
        ),
        ['Next.'],
      );
      expect(buffer.update(''), isEmpty);
      expect(buffer.update('New round.', complete: true), ['New round.']);
    },
  );

  test('OCR creates a UTF-8 text attachment from image recognition', () async {
    final image = Attachment(
      Uint8List.fromList([1, 2, 3]),
      'image/jpeg',
      name: 'scan.jpg',
    );
    final result = await recognizeAttachment(image, (file, page, total) async {
      expect(file, image);
      expect(page, 1);
      expect(total, 1);
      return 'نص عربي\nEnglish';
    });
    expect(result.name, 'scan.jpg.ocr.txt');
    expect(result.isText, true);
    expect(utf8.decode(result.bytes), 'نص عربي\nEnglish');
  });

  test(
    'OCR transcribes raster pages in order and reports partial coverage',
    () async {
      final pdf = Attachment(
        Uint8List.fromList([1, 2]),
        'application/pdf',
        name: 'scan.pdf',
      );
      final result = await recognizeAttachment(
        pdf,
        (_, page, total) async {
          expect(total, 8);
          return 'text $page';
        },
        render: (_) async => OcrPages(List.generate(6, (_) => Uint8List(1)), 8),
      );
      final text = utf8.decode(result.bytes);
      expect(text.contains('--- Page 1 ---\ntext 1'), true);
      expect(text.contains('--- Page 6 ---\ntext 6'), true);
      expect(text.contains('only the first 6 of 8 pages'), true);
    },
  );
}
