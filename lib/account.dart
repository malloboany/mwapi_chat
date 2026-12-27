import 'package:material_ui/material_ui.dart';

import 'localization.dart';
import 'chat.dart';
import 'mwapi.dart';

Map<String, String> usageRows(Json data, {AppLocalizations? strings}) {
  final labels = strings ?? appSource;
  final rows = <String, String>{};
  void amount(String label, dynamic value) {
    if (value is num && value >= 0) {
      rows[label] = '${value.toStringAsFixed(4)} USD';
    }
  }

  amount(labels.walletBalance, data['balance']);
  final quota = data['quota'];
  if (quota is Map) {
    amount(labels.keyQuota, quota['limit']);
    amount(labels.quotaUsed, quota['used']);
    amount(labels.quotaRemaining, quota['remaining']);
  }
  if (!rows.containsKey(labels.quotaRemaining) &&
      (data['balance'] == null || data['balance'] != data['remaining'])) {
    amount(labels.remaining, data['remaining']);
  }
  final limits = data['rate_limits'];
  if (limits is List) {
    final periods = {
      '5h': labels.remainingOver5Hours,
      '1d': labels.remainingOver1Day,
      '7d': labels.remainingOver7Days,
    };
    for (final limit in limits.whereType<Map>()) {
      final period = periods[limit['window']];
      if (period == null) continue;
      amount(period, limit['remaining']);
    }
  }
  final sub = data['subscription'];
  if (sub is Map) {
    for (final period in {
      'daily': labels.today,
      'weekly': labels.week,
      'monthly': labels.month,
    }.entries) {
      final limit = sub['${period.key}_limit_usd'];
      if (limit is num && limit > 0) {
        amount(labels.limitForPeriod(period.value), limit);
        amount(
          labels.usageForPeriod(period.value),
          sub['${period.key}_usage_usd'],
        );
      }
    }
  }
  final expiry = data['expires_at'] ?? (sub is Map ? sub['expires_at'] : null);
  if (expiry is String) rows[labels.expiry] = expiry;
  final usage = data['usage'];
  if (usage is Map) {
    for (final period in {
      'today': labels.today,
      'total': labels.total,
    }.entries) {
      final stats = usage[period.key];
      if (stats is! Map) continue;
      if (stats['requests'] is num) {
        rows[labels.requestsForPeriod(period.value)] = stats['requests']
            .toString();
      }
      if (stats['total_tokens'] is num) {
        rows[labels.tokensForPeriod(period.value)] = stats['total_tokens']
            .toString();
      }
      amount(labels.costForPeriod(period.value), stats['actual_cost']);
    }
  }
  return rows;
}

class UsagePage extends StatefulWidget {
  const UsagePage(this.api, {super.key, this.name});
  final Mwapi api;

  /// The key's name, shown in the title.
  final String? name;
  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> {
  late Future<Json> result = widget.api.usage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.name == null
            ? context.l10n.balanceAndUsage
            : context.l10n.balanceAndUsageForKey(widget.name!),
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: FutureBuilder<Json>(
          future: result,
          builder: (context, state) {
            if (state.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = usageRows(state.data ?? {}, strings: context.l10n);
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const Icon(Icons.account_balance_wallet_outlined, size: 38),
                const SizedBox(height: 20),
                if (state.hasError)
                  Text(
                    '${context.l10n.couldNotLoadUsageData} ${state.error is ChatError ? context.tr(state.error.toString()) : ''}',
                  ),
                if (!state.hasError && rows.isEmpty)
                  Text(context.l10n.theServiceDidNotReturnBalanceOr),
                for (final entry in rows.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.key),
                    trailing: Text(
                      entry.value,
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    result = widget.api.usage();
                  }),
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.refresh),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
