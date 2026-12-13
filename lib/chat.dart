import 'dart:convert';
import 'dart:typed_data';

typedef Json = Map<String, dynamic>;

/// A picture or a file sent with a message, or a generated picture.
class Attachment {
  const Attachment(this.bytes, this.mime, {this.name});
  final Uint8List bytes;
  final String mime;

  /// The file's name. Pictures from the gallery have none.
  final String? name;

  bool get isImage => mime.startsWith('image/');
  bool get isPdf => mime == 'application/pdf';

  /// Text files and the text of Word documents. The model reads them
  /// inside the message, which every model and API format accepts.
  bool get isText => mime.startsWith('text/');

  /// A text file as the model sees it: its name, then its contents.
  String get inline =>
      '<file name="${name ?? 'file.txt'}">\n'
      '${utf8.decode(bytes, allowMalformed: true)}\n</file>';

  /// The type of a JPEG, PNG, GIF or WebP picture, or null.
  static String? imageMime(Uint8List bytes) {
    bool starts(List<int> signature, [int offset = 0]) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    return switch (bytes) {
      _ when starts([0xff, 0xd8, 0xff]) => 'image/jpeg',
      _ when starts([137, 80, 78, 71, 13, 10, 26, 10]) => 'image/png',
      _ when starts(ascii.encode('GIF87a')) || starts(ascii.encode('GIF89a')) =>
        'image/gif',
      _ when starts(ascii.encode('RIFF')) && starts(ascii.encode('WEBP'), 8) =>
        'image/webp',
      _ => null,
    };
  }

  factory Attachment.fromBytes(Uint8List bytes) => Attachment(
    bytes,
    imageMime(bytes) ??
        (throw const ChatError('اختر صورة JPEG أو PNG أو WebP أو GIF.')),
  );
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
  const Turn(this.role, this.text, {this.attachment, this.input, this.output});
  final String role;
  final String text;

  /// The user's picture or file, or the picture an image model made.
  final Attachment? attachment;
  final int? input;
  final int? output;

  /// What the APIs receive: only the user's attachments. A generated
  /// picture stays on the device and is described in [_text] instead.
  Attachment? get _sent => role == 'user' ? attachment : null;

  String get _text => role == 'assistant' && text.isEmpty
      ? (attachment == null ? '…' : '[صورة مولّدة]')
      : text;

  Json toApi() => {
    'role': role,
    'content': [
      if (_sent case final file?) _anthropic(file),
      if (_text.isNotEmpty) {'type': 'text', 'text': _text},
    ],
  };

  static Json _anthropic(Attachment file) => switch (file) {
    _ when file.isImage => {
      'type': 'image',
      'source': {
        'type': 'base64',
        'media_type': file.mime,
        'data': base64Encode(file.bytes),
      },
    },
    _ when file.isPdf => {
      'type': 'document',
      'source': {
        'type': 'base64',
        'media_type': 'application/pdf',
        'data': base64Encode(file.bytes),
      },
      if (file.name != null) 'title': file.name,
    },
    _ => {'type': 'text', 'text': file.inline},
  };

  /// The same turn in the OpenAI Chat Completions format.
  Json toOpenAi() => {
    'role': role,
    'content': switch (_sent) {
      null => _text,
      final file => [
        _openAi(file),
        if (_text.isNotEmpty) {'type': 'text', 'text': _text},
      ],
    },
  };

  static Json _openAi(Attachment file) => switch (file) {
    _ when file.isImage => {
      'type': 'image_url',
      'image_url': {
        'url': 'data:${file.mime};base64,${base64Encode(file.bytes)}',
      },
    },
    _ when file.isPdf => {
      'type': 'file',
      'file': {
        'filename': file.name ?? 'document.pdf',
        'file_data': 'data:application/pdf;base64,${base64Encode(file.bytes)}',
      },
    },
    _ => {'type': 'text', 'text': file.inline},
  };

  Map<String, Object?> toRow(int chat) => {
    'chat': chat,
    'role': role,
    'text': text,
    // The column keeps its first name, image, for any attachment.
    'image': attachment?.bytes,
    'mime': attachment?.mime,
    'name': attachment?.name,
    'input': input,
    'output': output,
  };

  factory Turn.fromRow(Map<String, Object?> row) => Turn(
    row['role'] as String,
    row['text'] as String,
    attachment: row['image'] == null
        ? null
        : Attachment(
            row['image'] as Uint8List,
            row['mime'] as String,
            name: row['name'] as String?,
          ),
    input: row['input'] as int?,
    output: row['output'] as int?,
  );
}

class Thread {
  const Thread(this.id, this.title, this.model, [this.keyId]);
  final int id;
  final String title;
  final String model;

  /// The key last used in this chat, null for chats from before named keys.
  final String? keyId;
}
