import 'dart:convert';
import 'dart:typed_data';

import 'assistant_models.dart';
import 'localization.dart';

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
    imageMime(bytes) ?? (throw ChatError(appSource.chooseAJpegPngWebpOrGif)),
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

class WebSource {
  const WebSource(this.title, this.url, {this.read = false});
  final String title;
  final String url;
  final bool read;

  Json toJson() => {'title': title, 'url': url, 'read': read};

  factory WebSource.fromJson(Json json) => WebSource(
    json['title'] as String,
    json['url'] as String,
    read: json['read'] == true,
  );
}

/// A local source used to ground a reply. Its excerpt is retained with the chat.
class FileReference {
  const FileReference(this.id, this.name, this.location, this.text);
  final String id;
  final String name;
  final String location;
  final String text;

  Json toJson() => {'id': id, 'file': name, 'location': location, 'text': text};

  factory FileReference.fromJson(Json json) => FileReference(
    json['id'] as String,
    json['file'] as String,
    json['location'] as String,
    json['text'] as String,
  );
}

class CodeRun {
  const CodeRun(this.code, this.stdout, {this.result, this.error});
  final String code;
  final String stdout;
  final String? result;
  final String? error;
  bool get succeeded => error == null;

  Json toJson() => {
    'code': code,
    'stdout': stdout,
    if (result != null) 'result': result,
    if (error != null) 'error': error,
  };

  factory CodeRun.fromJson(Json json) => CodeRun(
    json['code'] as String,
    json['stdout'] as String,
    result: json['result'] as String?,
    error: json['error'] as String?,
  );

  Json get evidence => {
    'stdout': stdout,
    if (result != null) 'result': result,
    if (error != null) 'error': error,
  };
}

class Turn {
  const Turn(
    this.role,
    this.text, {
    this.id,
    this.attachment,
    this.input,
    this.output,
    this.sources = const [],
    this.fileReferences = const [],
    this.notice,
    this.generatedFiles = const [],
    this.codeRuns = const [],
  });
  final int? id;
  final String role;
  final String text;

  /// The user's picture or file, or the picture an image model made.
  final Attachment? attachment;
  final int? input;
  final int? output;
  final List<WebSource> sources;
  final List<FileReference> fileReferences;
  final String? notice;
  final List<Attachment> generatedFiles;
  final List<CodeRun> codeRuns;

  /// What the APIs receive: only the user's attachments. A generated
  /// picture stays on the device and is described in [_text] instead.
  Attachment? get _sent => role == 'user' ? attachment : null;

  String get _text => [
    if (role == 'assistant' &&
        text.isEmpty &&
        generatedFiles.isEmpty &&
        codeRuns.isEmpty)
      attachment == null ? '…' : '[صورة مولّدة]'
    else
      text,
    if (generatedFiles.isNotEmpty)
      'Files generated locally: ${generatedFiles.map((file) => file.name).join(', ')}',
    if (codeRuns.isNotEmpty)
      'Local code execution results: ${jsonEncode(codeRuns.map((run) => run.evidence).toList())}',
  ].where((text) => text.isNotEmpty).join('\n\n');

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
    'sources': sources.isEmpty
        ? null
        : jsonEncode(sources.map((source) => source.toJson()).toList()),
    'notice': notice,
    'code_runs': codeRuns.isEmpty
        ? null
        : jsonEncode(codeRuns.map((run) => run.toJson()).toList()),
    'file_refs': fileReferences.isEmpty
        ? null
        : jsonEncode(
            fileReferences.map((reference) => reference.toJson()).toList(),
          ),
  };

  factory Turn.fromRow(
    Map<String, Object?> row, {
    List<Attachment> generatedFiles = const [],
  }) => Turn(
    row['role'] as String,
    row['text'] as String,
    id: row['id'] as int?,
    attachment: row['image'] == null
        ? null
        : Attachment(
            row['image'] as Uint8List,
            row['mime'] as String,
            name: row['name'] as String?,
          ),
    input: row['input'] as int?,
    output: row['output'] as int?,
    sources: row['sources'] == null
        ? const []
        : (jsonDecode(row['sources'] as String) as List)
              .whereType<Json>()
              .map(WebSource.fromJson)
              .toList(),
    notice: row['notice'] as String?,
    generatedFiles: generatedFiles,
    codeRuns: row['code_runs'] == null
        ? const []
        : (jsonDecode(row['code_runs'] as String) as List)
              .whereType<Json>()
              .map(CodeRun.fromJson)
              .toList(),
    fileReferences: row['file_refs'] == null
        ? const []
        : (jsonDecode(row['file_refs'] as String) as List)
              .whereType<Json>()
              .map(FileReference.fromJson)
              .toList(),
  );
}

class Thread {
  const Thread(
    this.id,
    this.title,
    this.model, [
    this.keyId,
    this.projectId,
    this.assistant,
    this.parentId,
  ]);
  final int id;
  final String title;
  final String model;

  /// The key last used in this chat, null for chats from before named keys.
  final String? keyId;
  final int? projectId;
  final AssistantProfile? assistant;
  final int? parentId;
}
