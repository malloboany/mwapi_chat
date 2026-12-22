import 'package:material_ui/material_ui.dart';

import 'localization.dart';
import 'chat.dart';
import 'mwapi.dart';

Map<String, String> usageRows(Json data) {
  final rows = <String, String>{};
  void amount(String label, dynamic value) {
    if (value is num && value >= 0) {
      rows[label] = '${value.toStringAsFixed(4)} USD';
    }
  }

  amount('رصيد المحفظة', data['balance']);
  final quota = data['quota'];
  if (quota is Map) {
    amount('حصة المفتاح', quota['limit']);
    amount('المستخدم من الحصة', quota['used']);
    amount('المتبقي من الحصة', quota['remaining']);
  }
  if (!rows.containsKey('المتبقي من الحصة') &&
      (data['balance'] == null || data['balance'] != data['remaining'])) {
    amount('المتبقي', data['remaining']);
  }
  final limits = data['rate_limits'];
  if (limits is List) {
    const periods = {'5h': '٥ ساعات', '1d': 'يوم', '7d': '٧ أيام'};
    for (final limit in limits.whereType<Map>()) {
      final period = periods[limit['window']];
      if (period == null) continue;
      amount('المتبقي خلال $period', limit['remaining']);
    }
  }
  final sub = data['subscription'];
  if (sub is Map) {
    for (final period in {
      'daily': 'اليوم',
      'weekly': 'الأسبوع',
      'monthly': 'الشهر',
    }.entries) {
      final limit = sub['${period.key}_limit_usd'];
      if (limit is num && limit > 0) {
        amount('حد ${period.value}', limit);
        amount('استهلاك ${period.value}', sub['${period.key}_usage_usd']);
      }
    }
  }
  final expiry = data['expires_at'] ?? (sub is Map ? sub['expires_at'] : null);
  if (expiry is String) rows['انتهاء الصلاحية'] = expiry;
  final usage = data['usage'];
  if (usage is Map) {
    for (final period in {'today': 'اليوم', 'total': 'الإجمالي'}.entries) {
      final stats = usage[period.key];
      if (stats is! Map) continue;
      if (stats['requests'] is num) {
        rows['الطلبات · ${period.value}'] = stats['requests'].toString();
      }
      if (stats['total_tokens'] is num) {
        rows['الرموز · ${period.value}'] = stats['total_tokens'].toString();
      }
      amount('التكلفة · ${period.value}', stats['actual_cost']);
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
        context.tr(
          widget.name == null
              ? 'الرصيد والاستخدام'
              : 'الرصيد والاستخدام · ${widget.name}',
        ),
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
            final rows = usageRows(state.data ?? {});
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const Icon(Icons.account_balance_wallet_outlined, size: 38),
                const SizedBox(height: 20),
                if (state.hasError)
                  Text(
                    '${context.tr('تعذّر جلب بيانات الاستخدام.')} ${state.error is ChatError ? context.tr(state.error.toString()) : ''}',
                  ),
                if (!state.hasError && rows.isEmpty)
                  Text(
                    context.tr(
                      'لم ترسل الخدمة بيانات رصيد أو استخدام لهذا المفتاح.',
                    ),
                  ),
                for (final entry in rows.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(context.tr(entry.key)),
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
                  label: Text(context.tr('تحديث')),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
