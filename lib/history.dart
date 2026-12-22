import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Characters;
import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'workspace.dart';

class History {
  History(this.db);
  final Database db;

  static Future<History> open() async {
    final db = await openDatabase(
      'mwapi_chat.db',
      version: 6,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE threads(id INTEGER PRIMARY KEY, title TEXT NOT NULL, model TEXT NOT NULL, updated INTEGER NOT NULL, key TEXT, project INTEGER)',
        );
        await db.execute(
          'CREATE TABLE turns(id INTEGER PRIMARY KEY, chat INTEGER NOT NULL, role TEXT NOT NULL, text TEXT NOT NULL, image BLOB, mime TEXT, input INTEGER, output INTEGER, name TEXT, sources TEXT, notice TEXT, file_refs TEXT)',
        );
        await db.execute('CREATE INDEX turns_by_chat ON turns(chat, id)');
        await _createWorkspace(db);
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
      },
    );
    return History(db);
  }

  Future<List<Thread>> threads() async =>
      (await db.query('threads', orderBy: 'updated DESC, id DESC'))
          .map(
            (r) => Thread(
              r['id'] as int,
              r['title'] as String,
              r['model'] as String,
              r['key'] as String?,
              r['project'] as int?,
            ),
          )
          .toList();

  Future<List<Turn>> turns(int id) async {
    final rows = await db.rawQuery(
      'SELECT id, role, text, mime, name, input, output, sources, notice, file_refs, length(image) AS size FROM turns WHERE chat = ? ORDER BY id',
      [id],
    );
    final messages = <Turn>[];
    for (final row in rows) {
      final size = row['size'] as int?;
      Uint8List? bytes;
      if (size != null) {
        bytes = await _readBlob('turns', 'image', row['id'] as int, size);
      }
      messages.add(Turn.fromRow({...row, 'image': bytes}));
    }
    return messages;
  }

  Future<void> deleteThread(int id) => db.transaction((tx) async {
    await tx.delete('turns', where: 'chat = ?', whereArgs: [id]);
    await tx.delete('threads', where: 'id = ?', whereArgs: [id]);
  });

  /// Delete conversations in every project and the general history atomically.
  Future<void> deleteAllThreads() => db.transaction((tx) async {
    await tx.delete('turns');
    await tx.delete('threads');
  });

  Future<Thread> append(
    Thread? current,
    String model,
    String keyId,
    Turn turn, {
    int? projectId,
  }) => db.transaction((tx) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final file = turn.attachment;
    final title =
        current?.title ??
        Characters(
          (turn.text.isNotEmpty
                  ? turn.text
                  : file == null || file.isImage
                  ? 'محادثة بصورة'
                  : 'ملف: ${file.name ?? 'بلا اسم'}')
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
        });
    final updated = await tx.update(
      'threads',
      {'updated': now, 'model': model, 'key': keyId},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) {
      throw const ChatError('تم حذف المحادثة. افتح محادثة جديدة.');
    }
    await tx.insert('turns', turn.toRow(id));
    return Thread(
      id,
      title,
      model,
      keyId,
      current == null ? projectId : current.projectId,
    );
  });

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
      throw const ChatError('اكتب معلومة تتراوح بين حرف واحد و600 حرف.');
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
      throw const ChatError('الذاكرة ممتلئة. احذف معلومة قديمة أولاً.');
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
      throw const ChatError('تعذّر الحفظ. ربما توجد معلومة مماثلة.');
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
      throw const ChatError('أدخل اسماً صالحاً وتعليمات لا تتجاوز 6000 حرف.');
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

  Future<void> addProjectFile(int project, Attachment file) => db.transaction((
    tx,
  ) async {
    final stats = (await tx.rawQuery(
      'SELECT COUNT(*) AS count, COALESCE(SUM(length(bytes)), 0) AS size FROM project_files WHERE project = ?',
      [project],
    )).single;
    if ((stats['count'] as int) >= 8 ||
        (stats['size'] as int) + file.bytes.length > 15 * 1024 * 1024) {
      throw const ChatError('الحد الأقصى للمشروع 8 ملفات بمجموع 15 ميغابايت.');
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
