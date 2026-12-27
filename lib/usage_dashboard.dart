import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'chat.dart';
import 'keys.dart';
import 'localization.dart';
import 'mwapi.dart';

class UsageLedger {
  const UsageLedger(this.db);
  final Database db;

  static Future<void> create(Database db) async {
    await db.execute(
      'CREATE TABLE usage_daily(day TEXT, key_id TEXT, model TEXT, '
      'requests INTEGER NOT NULL, tokens INTEGER NOT NULL, PRIMARY KEY(day, key_id, model))',
    );
    await db.execute(
      'CREATE TABLE usage_budget(key_id TEXT PRIMARY KEY NOT NULL, '
      'limit_usd REAL NOT NULL, notified_day TEXT)',
    );
  }

  static String _day(DateTime now) => now.toIso8601String().substring(0, 10);

  Future<void> record(String keyId, String model, Turn reply) async {
    final day = _day(DateTime.now());
    final cutoff = _day(DateTime.now().subtract(const Duration(days: 45)));
    final tokens = (reply.input ?? 0) + (reply.output ?? 0);
    // Compatible with the oldest supported Android SQLite engine.
    await db.transaction((tx) async {
      await tx.rawInsert(
        'INSERT OR IGNORE INTO usage_daily(day,key_id,model,requests,tokens) VALUES (?, ?, ?, 0, 0)',
        [day, keyId, model],
      );
      await tx.rawUpdate(
        'UPDATE usage_daily SET requests = requests + 1, tokens = tokens + ? WHERE day = ? AND key_id = ? AND model = ?',
        [tokens, day, keyId, model],
      );
      await tx.delete('usage_daily', where: 'day < ?', whereArgs: [cutoff]);
    });
  }

  Future<List<Map<String, Object?>>> stats(int days) => db.rawQuery(
    'SELECT key_id, model, SUM(requests) AS requests, SUM(tokens) AS tokens '
    'FROM usage_daily WHERE day >= ? GROUP BY key_id, model ORDER BY requests DESC, model',
    [_day(DateTime.now().subtract(Duration(days: days - 1)))],
  );

  Future<Map<String, double>> budgets() async => {
    for (final row in await db.query('usage_budget'))
      row['key_id'] as String: (row['limit_usd'] as num).toDouble(),
  };

  Future<void> setBudget(String keyId, double? amount) async {
    if (amount == null) {
      await db.delete('usage_budget', where: 'key_id = ?', whereArgs: [keyId]);
    } else {
      await db.insert('usage_budget', {
        'key_id': keyId,
        'limit_usd': amount,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<bool> claimAlert(String keyId, double spent) async {
    final today = _day(DateTime.now());
    return await db.update(
          'usage_budget',
          {'notified_day': today},
          where: 'key_id = ? AND limit_usd <= ? AND notified_day IS NOT ?',
          whereArgs: [keyId, spent, today],
        ) ==
        1;
  }
}

double? dailyGatewayCost(Json data) {
  final usage = data['usage'];
  final today = usage is Map ? usage['today'] : null;
  final actual = today is Map ? today['actual_cost'] : null;
  if (actual is num && actual.isFinite && actual >= 0) return actual.toDouble();
  final subscription = data['subscription'];
  final amount = subscription is Map ? subscription['daily_usage_usd'] : null;
  return amount is num && amount.isFinite && amount >= 0
      ? amount.toDouble()
      : null;
}

class UsageDashboard extends StatefulWidget {
  const UsageDashboard({
    super.key,
    required this.ledger,
    required this.ring,
    required this.client,
  });
  final UsageLedger ledger;
  final Keyring ring;
  final http.Client client;

  @override
  State<UsageDashboard> createState() => _UsageDashboardState();
}

class _UsageDashboardState extends State<UsageDashboard> {
  bool loading = true;
  int days = 30;
  List<Map<String, Object?>> rows = [];
  Map<String, double> budgets = {};
  Map<String, double?> costs = {};
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        failed = false;
      });
    }
    try {
      final stats = await widget.ledger.stats(days);
      final limits = await widget.ledger.budgets();
      final entries = await Future.wait(
        widget.ring.keys.where((key) => key.gateway.supportsUsage).map((
          key,
        ) async {
          try {
            final cost = dailyGatewayCost(
              await Mwapi(
                widget.client,
                key.secret,
                gateway: key.gateway,
              ).usage(),
            );
            return MapEntry(key.id, cost);
          } catch (_) {
            return MapEntry<String, double?>(key.id, null);
          }
        }),
      );
      if (mounted) {
        setState(() {
          rows = stats;
          budgets = limits;
          costs = Map.fromEntries(entries);
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> editBudget(ApiKey key) async {
    final result = await showDialog<({double? limit})>(
      context: context,
      builder: (_) => _BudgetEditor(budgets[key.id]),
    );
    if (!mounted || result == null) return;
    try {
      await widget.ledger.setBudget(key.id, result.limit);
      await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.couldNotSaveTheBudget)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.l10n.usageAndBudgets),
      actions: [
        IconButton(
          tooltip: context.l10n.refresh,
          onPressed: loading ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (loading) const LinearProgressIndicator(),
              if (failed) Text(context.l10n.couldNotLoadUsageData),
              Text(context.l10n.usageRecordedOnThisDevice),
              SegmentedButton<int>(
                segments: [
                  ButtonSegment(value: 1, label: Text(context.l10n.today)),
                  ButtonSegment(value: 7, label: Text(context.l10n.last7Days)),
                  ButtonSegment(
                    value: 30,
                    label: Text(context.l10n.last30Days),
                  ),
                ],
                selected: {days},
                onSelectionChanged: loading
                    ? null
                    : (value) {
                        days = value.single;
                        load();
                      },
              ),
              if (!loading && rows.isEmpty)
                ListTile(title: Text(context.l10n.noRequestsRecordedYet)),
              for (final row in rows)
                ListTile(
                  title: Text(row['model'] as String),
                  subtitle: Text(
                    widget.ring.byId(row['key_id'] as String)?.name ??
                        context.l10n.removedKey,
                  ),
                  trailing: Text(
                    '${context.l10n.requests} ${row['requests']} · ${context.l10n.tokens} ${row['tokens']}',
                  ),
                ),
              const Divider(),
              Text(context.l10n.dailyCostReportedByGateways),
              for (final key in widget.ring.keys.where(
                (key) => key.gateway.supportsUsage,
              ))
                ListTile(
                  title: Text(key.name),
                  subtitle: Text(
                    [
                      if (costs[key.id] case final amount?)
                        '${amount.toStringAsFixed(4)} USD'
                      else
                        context.l10n.theGatewaySuppliedNoCostData,
                      if (budgets[key.id] case final limit?)
                        '${context.l10n.dailyBudget} ${limit.toStringAsFixed(2)} USD',
                    ].join(' · '),
                  ),
                  trailing: IconButton(
                    tooltip: context.l10n.setBudget,
                    onPressed: loading ? null : () => editBudget(key),
                    icon: const Icon(Icons.notifications_outlined),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BudgetEditor extends StatefulWidget {
  const _BudgetEditor(this.value);
  final double? value;
  @override
  State<_BudgetEditor> createState() => _BudgetEditorState();
}

class _BudgetEditorState extends State<_BudgetEditor> {
  late final input = TextEditingController(
    text: widget.value?.toString() ?? '',
  );
  bool invalid = false;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void save() {
    final normalized = input.text.trim().replaceAll('٫', '.').replaceAllMapped(
      RegExp(r'[٠-٩۰-۹]'),
      (match) {
        final digit = match[0]!.codeUnitAt(0);
        return (digit - (digit >= 0x06f0 ? 0x06f0 : 0x0660)).toString();
      },
    );
    final value = double.tryParse(normalized);
    if (value == null || !value.isFinite || value <= 0 || value > 1000000) {
      setState(() => invalid = true);
    } else {
      Navigator.pop(context, (limit: value));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.dailyBudget),
    content: TextField(
      controller: input,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: 'USD',
        errorText: invalid ? context.l10n.enterAValidPositiveAmount : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      if (widget.value != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (limit: null as double?)),
          child: Text(context.l10n.removeLabel),
        ),
      FilledButton(onPressed: save, child: Text(context.l10n.save)),
    ],
  );
}
