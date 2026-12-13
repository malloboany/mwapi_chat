import 'dart:convert';
import 'dart:typed_data';

typedef Json = Map<String, dynamic>;

class Attachment {
  const Attachment(this.bytes, this.mime);
  final Uint8List bytes;
  final String mime;

  factory Attachment.fromBytes(Uint8List bytes) {
    bool starts(List<int> signature, [int offset = 0]) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    final mime = switch (bytes) {
      _ when starts([0xff, 0xd8, 0xff]) => 'image/jpeg',
      _ when starts([137, 80, 78, 71, 13, 10, 26, 10]) => 'image/png',
      _ when starts(ascii.encode('GIF87a')) || starts(ascii.encode('GIF89a')) =>
        'image/gif',
      _ when starts(ascii.encode('RIFF')) && starts(ascii.encode('WEBP'), 8) =>
        'image/webp',
      _ => throw const ChatError('اختر صورة JPEG أو PNG أو WebP أو GIF.'),
    };
    return Attachment(bytes, mime);
  }
}

class ChatError implements Exception {
  const ChatError(this.message, {this.status, this.reason});
  final String message;

  /// The HTTP status and the provider's own explanation, when it sent them.
  final int? status;
  final String? reason;
  @override
  String toString() => message;
}

class Turn {
  const Turn(this.role, this.text, {this.image, this.input, this.output});
  final String role;
  final String text;
  final Attachment? image;
  final int? input;
  final int? output;

  Json toApi() => {
    'role': role,
    'content': [
      if (image case final photo?)
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': photo.mime,
            'data': base64Encode(photo.bytes),
          },
        },
      if (text.isNotEmpty) {'type': 'text', 'text': text},
    ],
  };

  /// The same turn in the OpenAI Chat Completions format.
  Json toOpenAi() => {
    'role': role,
    'content': switch (image) {
      null => text,
      final photo => [
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:${photo.mime};base64,${base64Encode(photo.bytes)}',
          },
        },
        if (text.isNotEmpty) {'type': 'text', 'text': text},
      ],
    },
  };

  Map<String, Object?> toRow(int chat) => {
    'chat': chat,
    'role': role,
    'text': text,
    'image': image?.bytes,
    'mime': image?.mime,
    'input': input,
    'output': output,
  };

  factory Turn.fromRow(Map<String, Object?> row) => Turn(
    row['role'] as String,
    row['text'] as String,
    image: row['image'] == null
        ? null
        : Attachment(row['image'] as Uint8List, row['mime'] as String),
    input: row['input'] as int?,
    output: row['output'] as int?,
  );
}

class Thread {
  const Thread(this.id, this.title, this.model);
  final int id;
  final String title;
  final String model;
}
