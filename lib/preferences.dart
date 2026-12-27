import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'app_language.dart';

/// Interface language and independent speech preferences, saved on the device.
class AppPreferences {
  const AppPreferences({
    this.language = 'ar',
    this.dictationLanguage = 'ar-SY',
    this.readingLanguage = 'auto',
  });

  final String language;
  final String dictationLanguage;
  final String readingLanguage;

  Locale get locale => AppLanguage.fromTag(language).locale;

  AppPreferences copyWith({
    String? language,
    String? dictationLanguage,
    String? readingLanguage,
  }) => AppPreferences(
    language: language ?? this.language,
    dictationLanguage: dictationLanguage ?? this.dictationLanguage,
    readingLanguage: readingLanguage ?? this.readingLanguage,
  );

  String encode() => jsonEncode({
    'language': language,
    'dictationLanguage': dictationLanguage,
    'readingLanguage': readingLanguage,
  });

  static AppPreferences decode(String? raw) {
    if (raw == null) return const AppPreferences();
    try {
      final data = jsonDecode(raw);
      if (data is Map) {
        return AppPreferences(
          language: AppLanguage.fromTag(data['language']).tag,
          dictationLanguage: data['dictationLanguage'] == 'en-US'
              ? 'en-US'
              : 'ar-SY',
          readingLanguage: switch (data['readingLanguage']) {
            'ar' => 'ar',
            'en-US' => 'en-US',
            _ => 'auto',
          },
        );
      }
    } on FormatException {
      // Preferences from an older or damaged installation use defaults.
    }
    return const AppPreferences();
  }
}

class PreferencesScope extends InheritedWidget {
  const PreferencesScope({
    super.key,
    required this.preferences,
    required this.save,
    required super.child,
  });

  final AppPreferences preferences;
  final Future<void> Function(AppPreferences) save;

  static PreferencesScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PreferencesScope>();

  @override
  bool updateShouldNotify(PreferencesScope oldWidget) =>
      preferences != oldWidget.preferences;
}

extension PreferencesContext on BuildContext {
  AppPreferences get preferences =>
      PreferencesScope.maybeOf(this)?.preferences ?? const AppPreferences();
}
