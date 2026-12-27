import 'dart:convert';
import 'dart:io';

const _locales = {
  'en': ('en', 'values'),
  'ar': ('ar', 'values-ar'),
  'es': ('es-419', 'values-b+es+419'),
  'pt': ('pt-BR', 'values-pt-rBR'),
  'fr': ('fr', 'values-fr'),
  'id': ('id', 'values-in'),
  'hi': ('hi', 'values-hi'),
  'zh': ('zh-Hans', 'values-b+zh+Hans'),
};

const _applePermissions = {
  'NSMicrophoneUsageDescription': 'nativeMicrophonePurpose',
  'NSSpeechRecognitionUsageDescription': 'nativeSpeechRecognitionPurpose',
  'NSPhotoLibraryAddUsageDescription': 'nativePhotoSavePurpose',
};
const _androidNames = {
  'mwapi_app_name': 'appTitle',
  'mwapi_updates_channel': 'notificationUpdates',
  'mwapi_scheduled_tasks_channel': 'scheduledTasks',
  'mwapi_firebase_notification_test': 'nativeFirebaseNotificationTest',
};

void main() {
  final repo = Platform.script.resolve('../');
  for (final MapEntry(key: tag, value: (apple, android)) in _locales.entries) {
    final catalogFile = File.fromUri(repo.resolve('lib/l10n/app_$tag.arb'));
    final catalog = jsonDecode(catalogFile.readAsStringSync()) as Map;
    String message(String key) =>
        (catalog[key] as String).replaceAll("''", "'");

    for (final platform in ['ios', 'macos']) {
      final permissions = {
        'CFBundleDisplayName': message('appTitle'),
        for (final entry in _applePermissions.entries)
          entry.key: message(entry.value),
        if (platform == 'ios')
          'NSPhotoLibraryUsageDescription': message('nativePhotoSelectPurpose'),
        if (platform == 'ios')
          'MWAPIFirebaseNotificationTest': message(
            'nativeFirebaseNotificationTest',
          ),
      };
      final lines = [
        '// Generated from lib/l10n/app_$tag.arb.',
        for (final entry in permissions.entries)
          '${jsonEncode(entry.key)} = ${jsonEncode(entry.value)};',
        '',
      ];
      final path = repo.resolve(
        '$platform/Runner/$apple.lproj/InfoPlist.strings',
      );
      File.fromUri(path)
        ..createSync(recursive: true)
        ..writeAsStringSync(lines.join('\n'));
    }

    final path = repo.resolve(
      'android/app/src/main/res/$android/mwapi_strings.xml',
    );
    const xml = HtmlEscape(HtmlEscapeMode.element);
    final lines = [
      '<?xml version="1.0" encoding="utf-8"?>',
      '<!-- Generated from lib/l10n/app_$tag.arb. -->',
      '<resources>',
      for (final entry in _androidNames.entries)
        '    <string name="${entry.key}">${xml.convert(jsonEncode(message(entry.value)))}</string>',
      '</resources>',
      '',
    ];
    File.fromUri(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(lines.join('\n'));
  }
}
