import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'localization.dart';
import 'keys.dart';

/// The connection selector never changes a saved key's destination. A new
/// service (or a different URL) requires a new key entered by the user.
class GatewaySettingsPage extends StatelessWidget {
  const GatewaySettingsPage({super.key, required this.ring});
  final Keyring ring;
  static const add = 'add-connection';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('إعدادات البوابات'))),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              context.tr('الاتصال الحالي'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              context.tr(
                'MWAPI هي البوابة الافتراضية. يمكنك اختيار خدمة أخرى أو إضافة عنوان Sub2API خاص بك. لكل اتصال مفتاحه الخاص.',
              ),
            ),
            TextButton.icon(
              onPressed: () => launchUrl(
                Uri.parse('https://api.mwapi.dev/home'),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new),
              label: Text(context.tr('فتح بوابة MWAPI')),
            ),
            const SizedBox(height: 20),
            for (final key in ring.keys)
              Card(
                child: ListTile(
                  leading: Icon(
                    ring.keys.length == 1
                        ? Icons.dns_outlined
                        : key.id == ring.active?.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  title: Text('${key.gateway.name} · ${key.name}'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        key.gateway.baseUrl,
                        textDirection: TextDirection.ltr,
                      ),
                      Text(context.tr(key.gateway.protocol.label)),
                    ],
                  ),
                  onTap: ring.keys.length > 1
                      ? () => Navigator.pop(context, key.id)
                      : null,
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, add),
              icon: const Icon(Icons.add_link),
              label: Text(context.tr('إضافة بوابة ومفتاح')),
            ),
          ],
        ),
      ),
    ),
  );
}
