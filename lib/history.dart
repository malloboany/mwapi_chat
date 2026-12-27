import 'dart:math' as math;
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Characters;
import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'advanced_models.dart';
import 'assistant_models.dart';
import 'workspace.dart';
import 'scheduled_tasks.dart';
import 'workspace_library.dart';
import 'usage_dashboard.dart';
import 'backup_store.dart';
import 'context_compaction.dart';
import 'localization.dart';

class History {
  History(this.db);
  final Database db;

  static Future<History> open() async {
    final db = await openDatabase(
      'mwapi_chat.db',
      version: 12,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE threads(id INTEGER PRIMARY KEY, title TEXT NOT NULL, model TEXT NOT NULL, updated INTEGER NOT NULL, key TEXT, project INTEGER, assistant TEXT, parent INTEGER)',
        );
        await db.execute(
          'CREATE TABLE turns(id INTEGER PRIMARY KEY, chat INTEGER NOT NULL, role TEXT NOT NULL, text TEXT NOT NULL, image BLOB, mime TEXT, input INTEGER, output INTEGER, name TEXT, sources TEXT, notice TEXT, file_refs TEXT, code_runs TEXT)',
        );
        await db.execute('CREATE INDEX turns_by_chat ON turns(chat, id)');
        await _createWorkspace(db);
        await _createGeneratedFiles(db);
        await _createAdvanced(db);
        await ScheduledTaskStore.create(db);
        await WorkspaceLibrary.create(db);
        await UsageLedger.create(db);
        await BackupStore.createSyncState(db);
        await _createConversationSummaries(db);
      },
      onUpgrade: (db, from, _) async {
        if (from < 2) {
          await db.execute('ALTER TABLE threads ADD COLUMN key TEXT');
        }
        if (from < 3) {
          await db.execute('ALTER TABLE turns ADD COLUMN name TEXT');
        }
        if (from < 4) {
          await db.execute('ALTER TABLE turns ADD COLUMN sources TEXT');
          await db.execute('ALTER TABLE turns ADD COLUMN notice TEXT');
        }
        if (from < 5) {
          await db.execute('ALTER TABLE threads ADD COLUMN project INTEGER');
          await _createWorkspace(db);
        }
        if (from < 6) {
          await db.execute('ALTER TABLE turns ADD COLUMN file_refs TEXT');
        }
        if (from < 7) {
          await db.execute('ALTER TABLE turns ADD COLUMN code_runs TEXT');
          await _createGeneratedFiles(db);
        }
        if (from < 8) await _createAdvanced(db);
        if (from < 9) {
          await db.execute('ALTER TABLE threads ADD COLUMN assistant TEXT');
          await db.execute('ALTER TABLE threads ADD COLUMN parent INTEGER');
        }
        if (from < 10) await ScheduledTaskStore.create(db);
        if (from < 11) {
          await WorkspaceLibrary.create(db);
          await UsageLedger.create(db);
          await BackupStore.createSyncState(db);
        }
        if (from < 12) await _createConversationSummaries(db);
      },
    );
    return History(db);
  }

  static Thread _thread(Map<String, Object?> row) => Thread(
    row['id'] as int,
    row['title'] as String,
    row['model'] as String,
    row['key'] as String?,
    row['project'] as int?,
    AssistantProfile.decode(row['assistant'] as String?),
    row['parent'] as int?,
  );

  Future<List<Thread>> threads() async => (await db.query(
    'threads',
    orderBy: 'updated DESC, id DESC',
  )).map(_thread).toList();

  /// Search saved titles and both roles' text across all projects without
  /// opening attachments. Take one matching excerpt per conversation.
  Future<List<ChatSearchHit>> search(
    String query, {
    ChatSearchFilter filter = const ChatSearchFilter(),
  }) async {
    final terms = _normalizeSearch(query)
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .toSet()
        .take(8)
        .toList();
    if (terms.isEmpty && !filter.active) return [];
    String normalized(String column) => _searchReplacements.entries.fold(
      'lower($column)',
      (sql, entry) => "replace($sql, '${entry.key}', '${entry.value}')",
    );
    String matches(String expression) =>
        List.filled(terms.length, 'instr($expression, ?) > 0').join(' AND ');
    final text = normalized('text');
    final title = normalized('threads.title');
    final conditions = <String>[
      if (filter.projectId == -1) 'threads.project IS NULL',
      if (filter.projectId != null && filter.projectId != -1)
        'threads.project = ?',
      if (filter.model.isNotEmpty) 'instr(lower(threads.model), ?) > 0',
      if (filter.from != null) 'threads.updated >= ?',
      if (filter.until != null) 'threads.updated < ?',
      if (terms.isNotEmpty) '(matched.id IS NOT NULL OR (${matches(title)}))',
    ];
    final rows = await db.rawQuery(
      'SELECT threads.*, matched.id AS match_id, '
      '${terms.isEmpty ? 'NULL' : 'substr(matched.text, max(1, instr($text, ?) - 90), 600)'} AS excerpt '
      'FROM threads LEFT JOIN turns AS matched ON matched.id = '
      '${terms.isEmpty ? 'NULL' : '(SELECT id FROM turns WHERE chat = threads.id AND ${matches(text)} ORDER BY id DESC LIMIT 1)'} '
      'WHERE ${conditions.join(' AND ')} ORDER BY threads.updated DESC, threads.id DESC LIMIT 100',
      [
        if (terms.isNotEmpty) ...[terms.first, ...terms],
        if (filter.projectId != null && filter.projectId != -1)
          filter.projectId,
        if (filter.model.isNotEmpty) filter.model.toLowerCase(),
        if (filter.from != null) filter.from!.microsecondsSinceEpoch,
        if (filter.until != null) filter.until!.microsecondsSinceEpoch,
        ...terms,
      ],
    );
    return rows.map((row) {
      final excerpt = row['excerpt'] as String? ?? row['title'] as String;
      return ChatSearchHit(
        _thread(row),
        terms.isEmpty ? excerpt : _searchExcerpt(excerpt, terms),
        turnId: row['match_id'] as int?,
      );
    }).toList();
  }

  static const _searchReplacements = {
    'أ': 'ا',
    'إ': 'ا',
    'آ': 'ا',
    'ٱ': 'ا',
    'ى': 'ي',
    'ـ': '',
    'َ': '',
    'ً': '',
    'ُ': '',
    'ٌ': '',
    'ِ': '',
    'ٍ': '',
    'ّ': '',
    'ْ': '',
  };

  static String _normalizeSearch(String text) =>
      _searchReplacements.entries.fold(
        text.toLowerCase(),
        (value, entry) => value.replaceAll(entry.key, entry.value),
      );

  static String _searchExcerpt(String text, List<String> terms) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final normalized = _normalizeSearch(compact);
    final match = terms
        .map(normalized.indexOf)
        .where((index) => index >= 0)
        .fold<int>(normalized.length, math.min);
    // Find the same offset in the original text before trimming the preview.
    var start = 0;
    var offset = 0;
    final characters = Characters(compact);
    for (final character in characters) {
      if (offset >= match) break;
      offset += _normalizeSearch(character).length;
      start++;
    }
    start = math.max(0, start - 45);
    final preview = characters.skip(start).take(200);
    return '${start > 0 ? '…' : ''}$preview${start + preview.length < characters.length ? '…' : ''}';
  }

  Future<List<Turn>> turns(int id) async {
    final rows = await db.rawQuery(
      'SELECT id, role, text, mime, name, input, output, sources, notice, file_refs, code_runs, length(image) AS size FROM turns WHERE chat = ? ORDER BY id',
      [id],
    );
    final messages = <Turn>[];
    for (final row in rows) {
      final size = row['size'] as int?;
      Uint8List? bytes;
      if (size != null) {
        bytes = await _readBlob('turns', 'image', row['id'] as int, size);
      }
      final documents = <Attachment>[];
      final files = await db.rawQuery(
        'SELECT id, name, mime, length(bytes) AS size FROM generated_files WHERE turn = ? ORDER BY id',
        [row['id']],
      );
      for (final file in files) {
        documents.add(
          Attachment(
            await _readBlob(
              'generated_files',
              'bytes',
              file['id'] as int,
              file['size'] as int,
            ),
            file['mime'] as String,
            name: file['name'] as String?,
          ),
        );
      }
      messages.add(
        Turn.fromRow({...row, 'image': bytes}, generatedFiles: documents),
      );
    }
    return messages;
  }

  static Future<void> _createConversationSummaries(Database db) async {
    await db.execute(
      'CREATE TABLE conversation_summaries(chat INTEGER PRIMARY KEY, '
      'covered_turns INTEGER NOT NULL, text TEXT NOT NULL)',
    );
    // Also clears this derived cache when backup restore replaces the history.
    await db.execute(
      'CREATE TRIGGER delete_conversation_summary AFTER DELETE ON threads '
      'BEGIN DELETE FROM conversation_summaries WHERE chat = OLD.id; END',
    );
  }

  Future<ConversationSummary?> conversationSummary(int id) async {
    final rows = await db.query(
      'conversation_summaries',
      where: 'chat = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return ConversationSummary(
      row['covered_turns'] as int,
      row['text'] as String,
    );
  }

  Future<void> saveConversationSummary(int id, ConversationSummary summary) =>
      db.transaction((tx) async {
        final count = Sqflite.firstIntValue(
          await tx.rawQuery('SELECT COUNT(*) FROM turns WHERE chat = ?', [id]),
        )!;
        if (summary.coveredTurns <= 0 || summary.coveredTurns >= count) return;
        final existing = await tx.query(
          'conversation_summaries',
          columns: ['covered_turns'],
          where: 'chat = ?',
          whereArgs: [id],
        );
        if (existing.isNotEmpty &&
            (existing.single['covered_turns'] as int) >= summary.coveredTurns) {
          return;
        }
        await tx.insert('conversation_summaries', {
          'chat': id,
          'covered_turns': summary.coveredTurns,
          'text': summary.text,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });

  Future<void> deleteThread(int id) => db.transaction((tx) async {
    await tx.delete('library_items', where: 'thread_id = ?', whereArgs: [id]);
    await tx.delete(
      'generated_files',
      where: 'turn IN (SELECT id FROM turns WHERE chat = ?)',
      whereArgs: [id],
    );
    await tx.delete('artifact_versions', where: 'chat = ?', whereArgs: [id]);
    await tx.delete('turns', where: 'chat = ?', whereArgs: [id]);
    await tx.delete('threads', where: 'id = ?', whereArgs: [id]);
  });

  /// Delete conversations in every project and the general history atomically.
  Future<void> deleteAllThreads() => db.transaction((tx) async {
    await tx.delete('library_items', where: 'thread_id IS NOT NULL');
    await tx.delete('generated_files');
    await tx.delete('artifact_versions');
    await tx.delete('turns');
    await tx.delete('threads');
  });

  Future<Thread> append(
    Thread? current,
    String model,
    String keyId,
    Turn turn, {
    int? projectId,
    AssistantProfile? assistant,
  }) => db.transaction(
    (tx) => _append(
      tx,
      current,
      model,
      keyId,
      turn,
      projectId: projectId,
      assistant: assistant,
    ),
  );

  Future<Thread> _append(
    Transaction tx,
    Thread? current,
    String model,
    String keyId,
    Turn turn, {
    int? projectId,
    AssistantProfile? assistant,
  }) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final file = turn.attachment;
    final title =
        current?.title ??
        Characters(
          (turn.text.isNotEmpty
                  ? turn.text
                  : file == null || file.isImage
                  ? appSource.imageConversation
                  : appSource.fileNameLabel(file.name ?? appSource.untitled))
              .replaceAll(RegExp(r'\s+'), ' '),
        ).take(48).toString();
    final id =
        current?.id ??
        await tx.insert('threads', {
          'title': title,
          'model': model,
          'updated': now,
          'key': keyId,
          'project': projectId,
          'assistant': assistant == null
              ? null
              : jsonEncode(assistant.toJson()),
        });
    final updated = await tx.update(
      'threads',
      {'updated': now, 'model': model, 'key': keyId},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) {
      throw ChatError(appSource.thisConversationWasDeletedOpenANew);
    }
    final turnId = await tx.insert('turns', turn.toRow(id));
    for (final file in turn.generatedFiles) {
      await tx.insert('generated_files', {
        'turn': turnId,
        'name': file.name,
        'mime': file.mime,
        'bytes': file.bytes,
      });
    }
    return Thread(
      id,
      title,
      model,
      keyId,
      current == null ? projectId : current.projectId,
      current?.assistant ?? assistant,
      current?.parentId,
    );
  }

  Future<Thread> continueComparison(
    String question,
    Turn reply,
    String keyId,
    String model,
  ) => db.transaction((tx) async {
    final thread = await _append(
      tx,
      null,
      model,
      keyId,
      Turn('user', question),
    );
    return _append(tx, thread, model, keyId, reply);
  });

  /// Fork a prefix in one transaction, including original attachments, generated files and Artifact revisions.
  Future<Thread> branch(Thread source, int count) => db.transaction((tx) async {
    final rows = await tx.query(
      'threads',
      where: 'id = ?',
      whereArgs: [source.id],
    );
    if (rows.isEmpty || count < 0) {
      throw ChatError(appSource.conversationUnavailable);
    }
    final turnIds = await tx.query(
      'turns',
      columns: ['id'],
      where: 'chat = ?',
      whereArgs: [source.id],
      orderBy: 'id',
      limit: count,
    );
    if (turnIds.length != count) {
      throw ChatError(appSource.conversationUnavailable);
    }
    final original = rows.single;
    final title = '↳ ${source.title}';
    final id = await tx.insert('threads', {
      'title': title,
      'model': original['model'],
      'updated': DateTime.now().microsecondsSinceEpoch,
      'key': original['key'],
      'project': original['project'],
      'assistant': original['assistant'],
      'parent': source.id,
    });
    for (final row in turnIds) {
      final turn = await tx.rawInsert(
        'INSERT INTO turns(chat, role, text, image, mime, input, output, name, sources, notice, file_refs, code_runs) SELECT ?, role, text, image, mime, input, output, name, sources, notice, file_refs, code_runs FROM turns WHERE id = ?',
        [id, row['id']],
      );
      await tx.rawInsert(
        'INSERT INTO generated_files(turn, name, mime, bytes) SELECT ?, name, mime, bytes FROM generated_files WHERE turn = ?',
        [turn, row['id']],
      );
    }
    await tx.rawInsert(
      'INSERT INTO artifact_versions(chat, turn_index, artifact_index, revision, code, created) SELECT ?, turn_index, artifact_index, revision, code, created FROM artifact_versions WHERE chat = ? AND turn_index < ?',
      [id, source.id, count],
    );
    await tx.execute(
      'INSERT INTO conversation_summaries(chat, covered_turns, text) '
      'SELECT ?, covered_turns, text FROM conversation_summaries '
      'WHERE chat = ? AND covered_turns <= ?',
      [id, source.id, count],
    );
    return Thread(
      id,
      title,
      original['model'] as String,
      original['key'] as String?,
      original['project'] as int?,
      AssistantProfile.decode(original['assistant'] as String?),
      source.id,
    );
  });

  static Future<void> _createAdvanced(Database db) async {
    await db.execute(
      'CREATE TABLE prompt_templates(id INTEGER PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL, updated INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE artifact_versions(chat INTEGER NOT NULL, turn_index INTEGER NOT NULL, artifact_index INTEGER NOT NULL, revision INTEGER NOT NULL, code TEXT NOT NULL, created INTEGER NOT NULL, PRIMARY KEY(chat, turn_index, artifact_index, revision))',
    );
  }

  Future<List<PromptTemplate>> prompts() async =>
      (await db.query('prompt_templates', orderBy: 'updated DESC, id DESC'))
          .map(
            (row) => PromptTemplate(
              row['id'] as int,
              row['title'] as String,
              row['body'] as String,
            ),
          )
          .toList();

  Future<PromptTemplate> savePrompt(int? id, String title, String body) async {
    title = title.trim();
    body = body.trim();
    if (title.isEmpty ||
        body.isEmpty ||
        title.length > 120 ||
        body.length > 20000) {
      throw ChatError(appSource.invalidTemplateTitleOrText);
    }
    final values = {
      'title': title,
      'body': body,
      'updated': DateTime.now().microsecondsSinceEpoch,
    };
    if (id == null) {
      id = await db.insert('prompt_templates', values);
    } else if (await db.update(
          'prompt_templates',
          values,
          where: 'id = ?',
          whereArgs: [id],
        ) ==
        0) {
      throw ChatError(appSource.theTemplateWasDeleted);
    }
    return PromptTemplate(id, title, body);
  }

  Future<void> deletePrompt(int id) async {
    await db.delete('prompt_templates', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ArtifactRevision>> artifactVersions(
    int chat,
    int turn,
    int block,
  ) async =>
      (await db.query(
            'artifact_versions',
            where: 'chat = ? AND turn_index = ? AND artifact_index = ?',
            whereArgs: [chat, turn, block],
            orderBy: 'revision',
          ))
          .map(
            (row) => ArtifactRevision(
              row['revision'] as int,
              row['code'] as String,
              row['created'] as int,
            ),
          )
          .toList();

  Future<ArtifactRevision> saveArtifactVersion(
    int chat,
    int turn,
    int block,
    String code,
  ) => db.transaction((tx) async {
    if (code.length > 500000) throw ChatError(appSource.codeIsTooLarge);
    if ((await tx.query(
      'threads',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [chat],
    )).isEmpty) {
      throw ChatError(appSource.thisConversationWasDeletedOpenANew);
    }
    final rows = await tx.query(
      'artifact_versions',
      columns: ['revision'],
      where: 'chat = ? AND turn_index = ? AND artifact_index = ?',
      whereArgs: [chat, turn, block],
      orderBy: 'revision DESC',
      limit: 1,
    );
    final number = (rows.firstOrNull?['revision'] as int? ?? 1) + 1;
    final created = DateTime.now().microsecondsSinceEpoch;
    await tx.insert('artifact_versions', {
      'chat': chat,
      'turn_index': turn,
      'artifact_index': block,
      'revision': number,
      'code': code,
      'created': created,
    });
    return ArtifactRevision(number, code, created);
  });

  static Future<void> _createGeneratedFiles(Database db) async {
    await db.execute(
      'CREATE TABLE generated_files(id INTEGER PRIMARY KEY, turn INTEGER NOT NULL, name TEXT, mime TEXT NOT NULL, bytes BLOB NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX generated_files_by_turn ON generated_files(turn, id)',
    );
  }

  static Future<void> _createWorkspace(Database db) async {
    await db.execute(
      'CREATE TABLE projects(id INTEGER PRIMARY KEY, name TEXT NOT NULL, instructions TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE project_files(id INTEGER PRIMARY KEY, project INTEGER NOT NULL, name TEXT, mime TEXT NOT NULL, bytes BLOB NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX project_files_by_project ON project_files(project)',
    );
    await db.execute(
      'CREATE TABLE memories(id INTEGER PRIMARY KEY, text TEXT NOT NULL COLLATE NOCASE UNIQUE)',
    );
    await db.execute(
      'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    await db.execute('CREATE INDEX threads_by_project ON threads(project)');
  }

  Future<bool> memoryEnabled() async {
    final rows = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: ['memory_enabled'],
    );
    return rows.firstOrNull?['value'] != 'false';
  }

  Future<void> setMemoryEnabled(bool enabled) async {
    await db.insert('settings', {
      'key': 'memory_enabled',
      'value': enabled.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<MemoryEntry>> memories() async => (await db.query(
    'memories',
    orderBy: 'id',
  )).map((r) => MemoryEntry(r['id'] as int, r['text'] as String)).toList();

  static String _memoryText(String text) {
    final value = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.isEmpty || value.length > 600) {
      throw ChatError(appSource.enterAMemoryBetween1And600);
    }
    return value;
  }

  Future<MemoryEntry> remember(String text) => db.transaction((tx) async {
    final value = _memoryText(text);
    final existing = await tx.query(
      'memories',
      where: 'text = ?',
      whereArgs: [value],
    );
    if (existing.isNotEmpty) {
      return MemoryEntry(
        existing.single['id'] as int,
        existing.single['text'] as String,
      );
    }
    final count =
        Sqflite.firstIntValue(
          await tx.rawQuery('SELECT COUNT(*) FROM memories'),
        ) ??
        0;
    if (count >= 50) {
      throw ChatError(appSource.memoryIsFullDeleteAnOldMemory);
    }
    return MemoryEntry(await tx.insert('memories', {'text': value}), value);
  });

  Future<void> editMemory(int id, String text) async {
    final value = _memoryText(text);
    try {
      await db.update(
        'memories',
        {'text': value},
        where: 'id = ?',
        whereArgs: [id],
      );
    } on DatabaseException catch (_) {
      throw ChatError(appSource.couldNotSaveASimilarMemoryMay);
    }
  }

  Future<bool> forget(int id) async =>
      (await db.delete('memories', where: 'id = ?', whereArgs: [id])) > 0;

  Future<List<ChatProject>> projects() async =>
      (await db.query('projects', orderBy: 'id DESC'))
          .map(
            (r) => ChatProject(
              r['id'] as int,
              r['name'] as String,
              r['instructions'] as String,
            ),
          )
          .toList();

  Future<ChatProject> saveProject(
    int? id,
    String name,
    String instructions,
  ) async {
    final title = name.trim();
    if (title.isEmpty || title.length > 80 || instructions.length > 6000) {
      throw ChatError(appSource.enterAValidNameAndInstructionsOf);
    }
    final values = {'name': title, 'instructions': instructions.trim()};
    if (id != null) {
      await db.update('projects', values, where: 'id = ?', whereArgs: [id]);
    } else {
      id = await db.insert('projects', values);
    }
    return ChatProject(id, title, instructions.trim());
  }

  /// Removing a project returns its conversations to the general list.
  Future<void> deleteProject(int id) => db.transaction((tx) async {
    await tx.update(
      'threads',
      {'project': null},
      where: 'project = ?',
      whereArgs: [id],
    );
    await tx.delete('project_files', where: 'project = ?', whereArgs: [id]);
    await tx.delete('projects', where: 'id = ?', whereArgs: [id]);
  });

  Future<void> moveThread(int id, int? projectId) async {
    await db.update(
      'threads',
      {'project': projectId},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// A large BLOB can exceed an Android SQLite cursor window.
  Future<Uint8List> _readBlob(
    String table,
    String column,
    int id,
    int size,
  ) async {
    final bytes = Uint8List(size);
    const chunkSize = 512 * 1024;
    for (var offset = 0; offset < size; offset += chunkSize) {
      final length = math.min(chunkSize, size - offset);
      final part = await db.rawQuery(
        'SELECT substr($column, ?, ?) AS part FROM $table WHERE id = ?',
        [offset + 1, length, id],
      );
      bytes.setRange(offset, offset + length, part.single['part'] as Uint8List);
    }
    return bytes;
  }

  Future<List<ProjectFile>> projectFiles(int project) async {
    final rows = await db.rawQuery(
      'SELECT id, name, mime, length(bytes) AS size FROM project_files WHERE project = ? ORDER BY id',
      [project],
    );
    final files = <ProjectFile>[];
    for (final row in rows) {
      final id = row['id'] as int;
      final bytes = await _readBlob(
        'project_files',
        'bytes',
        id,
        row['size'] as int,
      );
      files.add(
        ProjectFile(
          id,
          Attachment(
            bytes,
            row['mime'] as String,
            name: row['name'] as String?,
          ),
        ),
      );
    }
    return files;
  }

  Future<void> addProjectFile(int project, Attachment file) =>
      db.transaction((tx) async {
        final stats = (await tx.rawQuery(
          'SELECT COUNT(*) AS count, COALESCE(SUM(length(bytes)), 0) AS size FROM project_files WHERE project = ?',
          [project],
        )).single;
        if ((stats['count'] as int) >= 8 ||
            (stats['size'] as int) + file.bytes.length > 15 * 1024 * 1024) {
          throw ChatError(appSource.projectsSupportUpTo8FilesTotalling);
        }
        await tx.insert('project_files', {
          'project': project,
          'name': file.name,
          'mime': file.mime,
          'bytes': file.bytes,
        });
      });

  Future<void> removeProjectFile(int id) async {
    await db.delete('project_files', where: 'id = ?', whereArgs: [id]);
  }
}

class ChatSearchHit {
  const ChatSearchHit(this.thread, this.excerpt, {this.turnId});
  final Thread thread;
  final String excerpt;
  final int? turnId;
}

class ChatSearchFilter {
  const ChatSearchFilter({
    this.projectId,
    this.model = '',
    this.from,
    this.until,
  });
  final int? projectId;
  final String model;
  final DateTime? from, until;
  bool get active =>
      projectId != null || model.isNotEmpty || from != null || until != null;
}
