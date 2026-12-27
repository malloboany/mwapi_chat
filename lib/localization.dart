import 'package:flutter/widgets.dart';

import 'app_language.dart';
import 'l10n/generated/app_localizations.dart';
import 'legacy_localization.dart';
import 'preferences.dart';

export 'l10n/generated/app_localizations.dart';

/// Default copy used by existing domain APIs that return plain strings.
final appSource = lookupAppLocalizations(const Locale('ar'));

extension LocalizedContext on BuildContext {
  AppLocalizations get l10n =>
      Localizations.of<AppLocalizations>(this, AppLocalizations) ??
      lookupAppLocalizations(preferences.locale);

  /// Localizes app messages from services and saved records.
  String tr(String text) => translateLegacy(text, l10n);
}

String translate(String text, String language) => translateLegacy(
  text,
  lookupAppLocalizations(AppLanguage.fromTag(language).locale),
);
