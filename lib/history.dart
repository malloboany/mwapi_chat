import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Characters;
import 'package:sqflite/sqflite.dart';

import 'chat.dart';

class History {
  History(this.db);
  final Database db;

  static Future<History> open() async {
    final db = await openDatabase(
      'mwapi_chat.db',
      version: 3,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE threads(id INTEGER PRIMARY KEY, title TEXT NOT NULL, model TEXT NOT NULL, updated INTEGER NOT NULL, key TEXT)',
        );
        await db.execute(
          'CREATE TABLE turns(id INTEGER PRIMARY KEY, chat INTEGER NOT NULL, role TEXT NOT NULL, text TEXT NOT NULL, image BLOB, mime TEXT, input INTEGER, output INTEGER, name TEXT)',
        );
        await db.execute('CREATE INDEX turns_by_chat ON turns(chat, id)');
      },
      onUpgrade: (db, from, _) async {
        if (from < 2) {
          await db.execute('ALTER TABLE threads ADD COLUMN key TEXT');
        }
        if (from < 3) {
          await db.execute('ALTER TABLE turns ADD COLUMN name TEXT');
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
            ),
          )
          .toList();

  Future<List<Turn>> turns(int id) async {
    final rows = await db.rawQuery(
      'SELECT id, role, text, mime, name, input, output, length(image) AS size FROM turns WHERE chat = ? ORDER BY id',
      [id],
    );
    final messages = <Turn>[];
    for (final row in rows) {
      final size = row['size'] as int?;
      Uint8List? bytes;
      if (size != null) {
        // A large file can exceed the Android SQLite cursor window.
        bytes = Uint8List(size);
        const chunkSize = 512 * 1024;
        for (var offset = 0; offset < size; offset += chunkSize) {
          final length = math.min(chunkSize, size - offset);
          final chunk = await db.rawQuery(
            'SELECT substr(image, ?, ?) AS part FROM turns WHERE id = ?',
            [offset + 1, length, row['id']],
          );
          bytes.setRange(
            offset,
            offset + length,
            chunk.single['part'] as Uint8List,
          );
        }
      }
      messages.add(Turn.fromRow({...row, 'image': bytes}));
    }
    return messages;
  }

  Future<Thread> append(
    Thread? current,
    String model,
    String keyId,
    Turn turn,
  ) => db.transaction((tx) async {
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
        });
    await tx.insert('turns', turn.toRow(id));
    await tx.update(
      'threads',
      {'updated': now, 'model': model, 'key': keyId},
      where: 'id = ?',
      whereArgs: [id],
    );
    return Thread(id, title, model, keyId);
  });
}
