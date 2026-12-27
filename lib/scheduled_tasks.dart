import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'keys.dart';
import 'model_target.dart';
import 'mwapi.dart';
import 'localization.dart';

enum TaskRepeat {
  once(0),
  daily(1),
  weekly(7);

  const TaskRepeat(this.days);
  final int days;

  String get label => switch (this) {
    once => appSource.once,
    daily => appSource.daily,
    weekly => appSource.weekly,
  };

  DateTime after(DateTime date, int occurrences) => DateTime(
    date.year,
    date.month,
    date.day + days * occurrences,
    date.hour,
    date.minute,
  );

  DateTime? nextAfter(DateTime scheduled, DateTime now) {
    if (this == once) return null;
    final firstDay = DateTime.utc(
      scheduled.year,
      scheduled.month,
      scheduled.day,
    );
    final today = DateTime.utc(now.year, now.month, now.day);
    final elapsed = today.difference(firstDay).inDays;
    final occurrence = elapsed > 0 ? elapsed ~/ days : 0;
    final candidate = after(scheduled, occurrence);
    return candidate.isAfter(now)
        ? candidate
        : after(scheduled, occurrence + 1);
  }
}

class ScheduledTask {
  const ScheduledTask({
    this.id,
    required this.title,
    required this.prompt,
    required this.next,
    required this.repeat,
    this.target,
    this.enabled = true,
    this.revision = 0,
    this.lastRun,
    this.report,
    this.error,
  });

  factory ScheduledTask.fromRow(Map<String, Object?> row) => ScheduledTask(
    id: row['id'] as int,
    title: row['title'] as String,
    prompt: row['prompt'] as String,
    next: DateTime.fromMillisecondsSinceEpoch(row['next'] as int),
    repeat: TaskRepeat.values.byName(row['repeat'] as String),
    target: row['key_id'] == null
        ? null
        : (keyId: row['key_id'] as String, model: row['model'] as String),
    enabled: row['enabled'] == 1,
    revision: row['revision'] as int,
    lastRun: row['last_run'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['last_run'] as int),
    report: row['report'] as String?,
    error: row['error'] as String?,
  );

  final int? id;
  final String title;
  final String prompt;
  final DateTime next;
  final TaskRepeat repeat;
  final ModelTarget? target;
  final bool enabled;
  final int revision;
  final DateTime? lastRun;
  final String? report;
  final String? error;
}

class ScheduledTaskStore {
  const ScheduledTaskStore(this.db);
  final Database db;

  static Future<void> create(Database db) => db.execute(
    'CREATE TABLE scheduled_tasks(id INTEGER PRIMARY KEY AUTOINCREMENT, '
    'title TEXT NOT NULL, prompt TEXT NOT NULL, next INTEGER NOT NULL, repeat TEXT NOT NULL, '
    'key_id TEXT, model TEXT, enabled INTEGER NOT NULL, last_run INTEGER, report TEXT, error TEXT, '
    'revision INTEGER NOT NULL DEFAULT 0)',
  );

  Future<List<ScheduledTask>> list() async => (await db.query(
    'scheduled_tasks',
    orderBy: 'enabled DESC, next, id',
  )).map(ScheduledTask.fromRow).toList();

  Future<int> save(ScheduledTask task) => db.transaction((tx) async {
    final row = {
      'title': task.title,
      'prompt': task.prompt,
      'next': task.next.millisecondsSinceEpoch,
      'repeat': task.repeat.name,
      'key_id': task.target?.keyId,
      'model': task.target?.model,
      'enabled': task.enabled ? 1 : 0,
    };
    if (task.id case final id?) {
      final changed = await tx.update(
        'scheduled_tasks',
        {...row, 'revision': task.revision + 1},
        where: 'id = ? AND revision = ?',
        whereArgs: [id, task.revision],
      );
      if (changed != 1) {
        throw ChatError(appSource.theScheduledTaskChangedReopenItTo);
      }
      return id;
    }
    final count = Sqflite.firstIntValue(
      await tx.rawQuery('SELECT COUNT(*) FROM scheduled_tasks'),
    );
    if ((count ?? 0) >= 12) {
      throw ChatError(appSource.youCanSaveUpTo12Scheduled);
    }
    return tx.insert('scheduled_tasks', row);
  });

  Future<void> remove(int id) async {
    await db.delete('scheduled_tasks', where: 'id = ?', whereArgs: [id]);
  }

  Future<bool> claim(
    ScheduledTask task,
    DateTime now, {
    required bool manual,
  }) async {
    if (!manual && (!task.enabled || task.next.isAfter(now))) return false;
    final due = task.enabled && !task.next.isAfter(now);
    final following = due ? task.repeat.nextAfter(task.next, now) : task.next;
    return await db.update(
          'scheduled_tasks',
          {
            'enabled': task.enabled && following != null ? 1 : 0,
            'next': (following ?? task.next).millisecondsSinceEpoch,
            'last_run': now.millisecondsSinceEpoch,
            'error': appSource.theLastRunDidNotComplete,
            'revision': task.revision + 1,
          },
          where: 'id = ? AND revision = ?',
          whereArgs: [task.id, task.revision],
        ) ==
        1;
  }

  Future<bool> complete(
    ScheduledTask task, {
    String? report,
    String? error,
  }) async =>
      await db.update(
        'scheduled_tasks',
        {'report': ?report, 'error': error},
        where: 'id = ? AND revision = ?',
        whereArgs: [task.id, task.revision + 1],
      ) ==
      1;
}

class ScheduledRunner extends ChangeNotifier {
  ScheduledRunner(
    this.store,
    this.client,
    this.keys,
    this.onFinished, {
    this.onUsage,
  });

  final Future<ScheduledTaskStore> Function() store;
  final http.Client client;
  final Keyring Function() keys;
  final void Function(ScheduledTask task, bool success) onFinished;
  final void Function(ModelTarget, Turn)? onUsage;
  int? running;
  Completer<void>? _checking;
  bool _disposed = false;
  bool foreground = true;
  final _abort = Completer<void>();

  Future<void> check({int? runNow}) async {
    if (runNow != null) await _checking?.future;
    if (_checking != null || _disposed || !foreground) return;
    final check = _checking = Completer<void>();
    var changed = false;
    try {
      final repository = await store();
      final tasks = await repository.list();
      for (final task in tasks) {
        if (_disposed || !foreground) break;
        if (runNow != null && (task.id != runNow || task.target == null)) {
          continue;
        }
        final now = DateTime.now();
        if (!await repository.claim(task, now, manual: runNow != null)) {
          continue;
        }
        if (_disposed) break;
        changed = true;
        running = task.id;
        notifyListeners();
        String? report;
        String? error;
        if (task.target case final target?) {
          final key = keys().byId(target.keyId);
          if (key == null) {
            error = appSource.theTaskKeyIsUnavailableEditThe;
          } else {
            try {
              final answer =
                  await Mwapi(client, key.secret, gateway: key.gateway).reply(
                    target.model,
                    [Turn('user', task.prompt)],
                    streaming: false,
                    abort: _abort.future,
                  );
              report = String.fromCharCodes(answer.text.runes.take(100000));
              if (!_disposed) onUsage?.call(target, answer);
            } catch (_) {
              error = appSource.couldNotGenerateTheScheduledReport;
            }
          }
        }
        final saved = await repository.complete(
          task,
          report: report,
          error: error,
        );
        if (saved && !_disposed) onFinished(task, error == null);
      }
    } finally {
      _checking = null;
      check.complete();
      running = null;
      if (!_disposed && changed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _abort.complete();
    super.dispose();
  }
}

class TaskNotifications {
  static const _channel = MethodChannel('mwapi/tasks');

  static Future<bool> request() async =>
      await _channel.invokeMethod<bool>('permission') ?? false;

  static Future<void> schedule(
    ScheduledTask task,
    String title,
    String body,
  ) async {
    final times = <int>[];
    if (task.enabled) {
      final now = DateTime.now();
      var occurrence = !task.next.isAfter(now) && task.repeat != TaskRepeat.once
          ? task.repeat.nextAfter(task.next, now)!
          : task.next;
      // Stay below Apple's application-wide pending notification limit.
      for (var i = 0; i < 4 && occurrence.isAfter(now); i++) {
        times.add(occurrence.millisecondsSinceEpoch);
        if (task.repeat == TaskRepeat.once) break;
        occurrence = task.repeat.after(occurrence, 1);
      }
    }
    await _channel.invokeMethod<void>('schedule', {
      'id': task.id,
      'times': times,
      'title': title,
      'body': body,
    });
  }

  static Future<void> cancel(int id) =>
      _channel.invokeMethod<void>('schedule', {'id': id, 'times': <int>[]});
}
