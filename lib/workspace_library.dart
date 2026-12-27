import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'localization.dart';

class LibraryItem {
  const LibraryItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.tags = const [],
    this.threadId,
    this.turnId,
  });

  factory LibraryItem.fromRow(Map<String, Object?> row) => LibraryItem(
    id: row['id'] as String,
    kind: row['kind'] as String,
    title: row['title'] as String,
    body: row['body'] as String,
    tags: (jsonDecode(row['tags'] as String) as List).cast<String>(),
    threadId: row['thread_id'] as int?,
    turnId: row['turn_id'] as int?,
  );

  final String id, kind, title, body;
  final List<String> tags;
  final int? threadId, turnId;
}

class WorkspaceLibrary {
  const WorkspaceLibrary(this.db);
  final Database db;

  static Future<void> create(Database db) async {
    await db.execute(
      'CREATE TABLE library_items(id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, '
      'title TEXT NOT NULL, body TEXT NOT NULL, tags TEXT NOT NULL, updated INTEGER NOT NULL, '
      'thread_id INTEGER, turn_id INTEGER)',
    );
    await db.execute(
      'CREATE INDEX library_by_thread ON library_items(thread_id)',
    );
  }

  static String newId() {
    final random = Random.secure();
    return base64UrlEncode(List.generate(18, (_) => random.nextInt(256)));
  }

  Future<List<LibraryItem>> list(String kind) async => (await db.query(
    'library_items',
    where: 'kind = ?',
    whereArgs: [kind],
    orderBy: 'updated DESC, id',
    limit: 200,
  )).map(LibraryItem.fromRow).toList();

  Future<LibraryItem?> linkedFavorite(int threadId, int? turnId) =>
      _linked(db, threadId, turnId);

  Future<LibraryItem?> _linked(
    DatabaseExecutor executor,
    int threadId,
    int? turnId,
  ) async {
    final row = (await executor.query(
      'library_items',
      where: 'kind = ? AND thread_id = ? AND turn_id IS ?',
      whereArgs: ['favorite', threadId, turnId],
      limit: 1,
    )).firstOrNull;
    return row == null ? null : LibraryItem.fromRow(row);
  }

  Future<void> save({
    String? id,
    required String kind,
    required String title,
    required String body,
    List<String> tags = const [],
    int? threadId,
    int? turnId,
  }) async {
    if (title.isEmpty ||
        title.length > 20000 ||
        utf8.encode(body).length > 512 * 1024 ||
        tags.length > 12 ||
        tags.any((tag) => tag.length > 40)) {
      throw ChatError(appSource.theItemExceedsTheStorageLimits);
    }
    await db.transaction((tx) async {
      if (threadId != null) {
        final matches = await tx.query(
          turnId == null ? 'threads' : 'turns',
          columns: ['id'],
          where: turnId == null ? 'id = ?' : 'id = ? AND chat = ?',
          whereArgs: turnId == null ? [threadId] : [turnId, threadId],
        );
        if (matches.isEmpty) throw ChatError(appSource.conversationUnavailable);
      }
      final existing = kind == 'favorite' && threadId != null
          ? (await _linked(tx, threadId, turnId))?.id
          : null;
      await tx.insert('library_items', {
        'id': id ?? existing ?? newId(),
        'kind': kind,
        'title': title,
        'body': body,
        'tags': jsonEncode(tags),
        'updated': DateTime.now().microsecondsSinceEpoch,
        'thread_id': threadId,
        'turn_id': turnId,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> remove(String id) async {
    await db.delete('library_items', where: 'id = ?', whereArgs: [id]);
  }
}
