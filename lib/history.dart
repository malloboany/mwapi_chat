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
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE threads(id INTEGER PRIMARY KEY, title TEXT NOT NULL, model TEXT NOT NULL, updated INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE turns(id INTEGER PRIMARY KEY, chat INTEGER NOT NULL, role TEXT NOT NULL, text TEXT NOT NULL, image BLOB, mime TEXT, input INTEGER, output INTEGER)',
        );
        await db.execute('CREATE INDEX turns_by_chat ON turns(chat, id)');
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
            ),
          )
          .toList();

  Future<List<Turn>> turns(int id) async {
    final rows = await db.rawQuery(
      'SELECT id, role, text, mime, input, output, length(image) AS size FROM turns WHERE chat = ? ORDER BY id',
      [id],
    );
    final messages = <Turn>[];
    for (final row in rows) {
      final size = row['size'] as int?;
      Uint8List? bytes;
      if (size != null) {
        // A full-size image can exceed the Android SQLite cursor window.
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

  Future<Thread> append(Thread? current, String model, Turn turn) =>
      db.transaction((tx) async {
        final now = DateTime.now().microsecondsSinceEpoch;
        final title =
            current?.title ??
            (turn.text.isEmpty
                ? 'محادثة بصورة'
                : Characters(turn.text.replaceAll(RegExp(r'\s+'), ' '))
                      .take(48)
                      .toString());
        final id =
            current?.id ??
            await tx.insert('threads', {
              'title': title,
              'model': model,
              'updated': now,
            });
        await tx.insert('turns', turn.toRow(id));
        await tx.update(
          'threads',
          {'updated': now, 'model': model},
          where: 'id = ?',
          whereArgs: [id],
        );
        return Thread(id, title, model);
      });
}
