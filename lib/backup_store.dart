import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'backup_merge.dart';

const maxBackupBytes = 32 * 1024 * 1024;

class BackupSnapshot {
  BackupSnapshot(this.bytes, {required this.empty});

  final Uint8List bytes;
  final bool empty;
  late final String digest = sha256.convert(bytes).toString();
}

class BackupStore {
  const BackupStore(this.db);
  final Database db;

  static Future<void> createSyncState(Database db) => db.execute(
    'CREATE TABLE backup_merge_rows(endpoint TEXT NOT NULL, row_key TEXT NOT NULL, '
    'digest TEXT NOT NULL, PRIMARY KEY(endpoint, row_key))',
  );

  // Order parents before children. Explicit columns keep secrets and
  // device-local state out of the portable format.
  static const _tables = <String, List<String>>{
    'projects': ['id', 'name', 'instructions'],
    'project_files': ['id', 'project', 'name', 'mime', 'bytes'],
    'threads': [
      'id',
      'title',
      'model',
      'updated',
      'key',
      'project',
      'assistant',
      'parent',
    ],
    'turns': [
      'id',
      'chat',
      'role',
      'text',
      'image',
      'mime',
      'input',
      'output',
      'name',
      'sources',
      'notice',
      'file_refs',
      'code_runs',
    ],
    'generated_files': ['id', 'turn', 'name', 'mime', 'bytes'],
    'artifact_versions': [
      'chat',
      'turn_index',
      'artifact_index',
      'revision',
      'code',
      'created',
    ],
    'memories': ['id', 'text'],
    'prompt_templates': ['id', 'title', 'body', 'updated'],
    'library_items': [
      'id',
      'kind',
      'title',
      'body',
      'tags',
      'updated',
      'thread_id',
      'turn_id',
    ],
    'settings': ['key', 'value'],
  };
  static const _blobs = {'bytes', 'image'};
  static const _orders = {
    'artifact_versions': 'chat, turn_index, artifact_index, revision',
    'settings': 'key',
  };

  Future<BackupSnapshot> snapshot() => db.transaction(_snapshot);

  Future<BackupSnapshot> _snapshot(Transaction tx) async {
    final tables = <String, List<Map<String, Object?>>>{};
    var budget = maxBackupBytes;
    var empty = true;
    for (final entry in _tables.entries) {
      final table = entry.key;
      final columns = entry.value;
      final where = table == 'settings' ? "WHERE key = 'memory_enabled'" : '';
      final lengths = columns
          .map(
            (column) =>
                'COALESCE(length(CAST("$column" AS BLOB)), 0)${_blobs.contains(column) ? ' * 4 / 3' : ''}',
          )
          .join(' + ');
      final cost = Sqflite.firstIntValue(
        await tx.rawQuery(
          'SELECT COALESCE(SUM($lengths + ${columns.length * 16}), 0) FROM $table $where',
        ),
      )!;
      budget -= cost;
      if (budget < 0) throw _tooLarge;
      final selected = columns
          .map(
            (column) => _blobs.contains(column)
                ? 'length("$column") AS "$column"'
                : '"$column"',
          )
          .join(', ');
      final rows = await tx.rawQuery(
        'SELECT $selected FROM $table $where ORDER BY ${_orders[table] ?? 'id'}',
      );
      final data = <Map<String, Object?>>[];
      for (final row in rows) {
        final encoded = Map<String, Object?>.of(row);
        // A pre-keyring chat has no portable gateway association. On a
        // receiving device it must go through the gateway change prompt.
        if (table == 'threads' && encoded['key'] == null) {
          encoded['key'] = 'backup:unbound';
        }
        for (final column in columns.where(_blobs.contains)) {
          if (row[column] case final int size) {
            final bytes = Uint8List(size);
            const chunk = 512 * 1024;
            for (var offset = 0; offset < size; offset += chunk) {
              final length = math.min(chunk, size - offset);
              final part =
                  (await tx.rawQuery(
                        'SELECT substr("$column", ?, ?) FROM $table WHERE id = ?',
                        [offset + 1, length, row['id']],
                      )).single.values.single
                      as Uint8List;
              bytes.setRange(offset, offset + length, part);
            }
            encoded[column] = base64Encode(bytes);
          }
        }
        data.add(encoded);
      }
      if (table == 'settings' && data.singleOrNull?['value'] == 'true') {
        data.clear();
      }
      tables[table] = data;
      empty = empty && data.isEmpty;
    }
    return _encode(tables, empty: empty);
  }

  static BackupSnapshot _encode(SnapshotRows tables, {required bool empty}) {
    final bytes = utf8.encode(jsonEncode({'version': 2, 'tables': tables}));
    if (bytes.length > maxBackupBytes) throw _tooLarge;
    return BackupSnapshot(bytes, empty: empty);
  }

  Future<void> restore(
    Uint8List clear, {
    ({Uri endpoint, String remoteDigest, String expectedLocal})? sync,
  }) async {
    if (clear.length > maxBackupBytes) throw _tooLarge;
    final raw = _rows(clear);
    final SnapshotRows tables;
    try {
      tables = _decode(raw);
    } on FormatException {
      throw _invalid;
    }
    await db.transaction((tx) async {
      if (sync != null && (await _snapshot(tx)).digest != sync.expectedLocal) {
        throw const ChatError(
          'تغيّرت البيانات المحلية أثناء المزامنة. أعد المحاولة.',
        );
      }
      for (final table in _tables.keys.toList().reversed) {
        await tx.delete(
          table,
          where: table == 'settings' ? "key = 'memory_enabled'" : null,
        );
      }
      for (final table in _tables.keys) {
        for (final row in tables[table]!) {
          await tx.insert(table, row);
        }
      }
      if (sync != null) {
        await _writeSyncBase(tx, sync.endpoint, sync.remoteDigest);
        await _writeManifest(tx, sync.endpoint, snapshotManifest(raw));
      }
    });
  }

  static SnapshotRows _rows(Uint8List clear) {
    try {
      final document = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
      final tables = document['tables'] as Map<String, dynamic>;
      final legacy = document['version'] == 1;
      if ((!legacy && document['version'] != 2) ||
          tables.length != _tables.length - (legacy ? 1 : 0)) {
        throw const FormatException();
      }
      return {
        for (final entry in _tables.entries)
          entry.key: [
            for (final item
                in (legacy && entry.key == 'library_items'
                    ? const []
                    : tables[entry.key] as List))
              _validatedRow(
                entry.key,
                item as Map<String, dynamic>,
                entry.value,
              ),
          ],
      };
    } on FormatException {
      throw _invalid;
    } on TypeError {
      throw _invalid;
    }
  }

  static SnapshotRows _decode(SnapshotRows tables) => {
    for (final entry in tables.entries)
      entry.key: [
        for (final row in entry.value)
          {
            for (final column in row.entries)
              column.key: _blobs.contains(column.key) && column.value is String
                  ? base64Decode(column.value as String)
                  : column.value,
          },
      ],
  };

  static Map<String, Object?> _validatedRow(
    String table,
    Map<String, dynamic> row,
    List<String> columns,
  ) {
    if (row.length != columns.length ||
        !columns.every(row.containsKey) ||
        (table == 'settings' &&
            (row['key'] != 'memory_enabled' ||
                !const ['true', 'false'].contains(row['value'])))) {
      throw const FormatException();
    }
    return {
      for (final column in columns)
        column: switch (row[column]) {
          final String value => value,
          final int value when !_blobs.contains(column) => value,
          null => null,
          _ => throw const FormatException(),
        },
    };
  }

  static const _tooLarge = ChatError('النسخة الاحتياطية تتجاوز 32 ميغابايت.');
  static const _invalid = ChatError('تنسيق النسخة الاحتياطية غير صالح.');

  String _syncKey(Uri endpoint) => 'backup_sync|${endpoint.toString()}';

  Future<String?> syncBase(Uri endpoint) async =>
      (await db.query(
            'settings',
            columns: ['value'],
            where: 'key = ?',
            whereArgs: [_syncKey(endpoint)],
          )).firstOrNull?['value']
          as String?;

  Future<void> rememberSnapshot(Uri endpoint, BackupSnapshot snapshot) async {
    final manifest = snapshotManifest(_rows(snapshot.bytes));
    await db.transaction((tx) async {
      await _writeSyncBase(tx, endpoint, snapshot.digest);
      await _writeManifest(tx, endpoint, manifest);
    });
  }

  Future<BackupSnapshot?> merge(
    Uri endpoint,
    String commonDigest,
    BackupSnapshot local,
    Uint8List remote,
  ) async {
    final manifest = await db.transaction((tx) async {
      final url = endpoint.toString();
      final rows = await tx.query(
        'backup_merge_rows',
        where: 'endpoint = ?',
        whereArgs: [url],
      );
      final values = <String, String>{
        for (final row in rows)
          row['row_key'] as String: row['digest'] as String,
      };
      return values.remove('!base') == commonDigest ? values : null;
    });
    if (manifest == null) return null;
    final merged = mergeWorkspaceSnapshots(
      _rows(local.bytes),
      _rows(remote),
      manifest,
    );
    return merged == null ? null : _encode(merged, empty: false);
  }

  Future<void> _writeManifest(
    Transaction tx,
    Uri endpoint,
    Map<String, String> manifest,
  ) async {
    final url = endpoint.toString();
    final batch = tx.batch();
    batch.delete('backup_merge_rows', where: 'endpoint = ?', whereArgs: [url]);
    for (final entry in manifest.entries) {
      batch.insert('backup_merge_rows', {
        'endpoint': url,
        'row_key': entry.key,
        'digest': entry.value,
      });
    }
    final base = await tx.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_syncKey(endpoint)],
    );
    batch.insert('backup_merge_rows', {
      'endpoint': url,
      'row_key': '!base',
      'digest': base.single['value'],
    });
    await batch.commit(noResult: true);
  }

  Future<void> _writeSyncBase(
    DatabaseExecutor executor,
    Uri endpoint,
    String digest,
  ) async {
    await executor.insert('settings', {
      'key': _syncKey(endpoint),
      'value': digest,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
