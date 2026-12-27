import 'package:flutter/widgets.dart';

enum AppLanguage {
  arabic('ar', Locale('ar')),
  english('en', Locale('en')),
  spanish('es-419', Locale('es', '419')),
  portuguese('pt-BR', Locale('pt', 'BR')),
  french('fr', Locale('fr')),
  indonesian('id', Locale('id')),
  hindi('hi', Locale('hi')),
  chinese(
    'zh-Hans',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
  );

  const AppLanguage(this.tag, this.locale);

  final String tag;
  final Locale locale;

  static AppLanguage fromTag(Object? tag) =>
      values.where((language) => language.tag == tag).firstOrNull ?? arabic;

  static final locales = List<Locale>.unmodifiable(
    values.map((language) => language.locale),
  );
}
