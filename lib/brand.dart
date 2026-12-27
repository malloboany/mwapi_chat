import 'localization.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Colors from the Sub2API logo and its web console (Tailwind teal and
/// slate), so the app looks like the gateway it talks to.
abstract final class Brand {
  static const mint = Color(0xff79f4bd);
  static const cyan = Color(0xff39d9e7);
  static const blue = Color(0xff3875f6);
  static const teal400 = Color(0xff2dd4bf);
  static const teal700 = Color(0xff0f766e);
  static const teal800 = Color(0xff115e59);
  static const teal950 = Color(0xff042f2e);
  static const navy = Color(0xff0a1a39);
  static const navyLight = Color(0xff142b56);
  static const navyDeep = Color(0xff061127);

  /// The logo's mint → cyan → blue stroke.
  static const gradient = LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [mint, cyan, blue],
    stops: [0, .48, 1],
  );

  /// The logo's navy tile.
  static const night = LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [navyLight, navy, navyDeep],
    stops: [0, .52, 1],
  );

  /// The user's messages: teal dark enough for white text.
  static const message = LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [teal700, teal800],
  );

  static ThemeData theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xff14b8a6),
      brightness: brightness,
      primary: dark ? teal400 : teal700,
      onPrimary: dark ? teal950 : Colors.white,
      surface: dark ? const Color(0xff0b1530) : const Color(0xfff8fafc),
      onSurface: dark ? const Color(0xffe2e8f0) : const Color(0xff0f172a),
      onSurfaceVariant: dark
          ? const Color(0xff94a3b8)
          : const Color(0xff475569),
      surfaceContainerLowest: dark
          ? const Color(0xff081126)
          : const Color(0xffffffff),
      surfaceContainerLow: dark
          ? const Color(0xff0e1a36)
          : const Color(0xfff1f5f9),
      surfaceContainer: dark
          ? const Color(0xff12203f)
          : const Color(0xffeef2f6),
      surfaceContainerHigh: dark
          ? const Color(0xff172748)
          : const Color(0xffe6ecf2),
      surfaceContainerHighest: dark
          ? const Color(0xff1d2f54)
          : const Color(0xffdfe6ee),
      outlineVariant: dark ? const Color(0xff24375c) : const Color(0xffe2e8f0),
    );
    final rounded = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final base = ThemeData(colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w600,
        ),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: rounded,
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: rounded,
        selectedColor: scheme.primary,
        selectedTileColor: scheme.primary.withValues(alpha: .1),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// The Sub2API logo.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/logo.png',
    width: size,
    height: size,
    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
    filterQuality: FilterQuality.medium,
    excludeFromSemantics: true,
  );
}

/// «By m.alloboany», linking to the author's LinkedIn page.
class Credit extends StatelessWidget {
  const Credit({super.key});

  static final profile = Uri.parse(
    'https://www.linkedin.com/in/mohammed-alloboany/',
  );

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var opened = false;
    try {
      opened = await launchUrl(profile, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened && context.mounted) {
      messenger?.showSnackBar(
        SnackBar(content: Text(context.tr('تعذّر فتح الرابط.'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall;
    return Semantics(
      link: true,
      label: 'By m.alloboany، LinkedIn',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _open(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'By ',
                  style: style?.copyWith(color: colors.onSurfaceVariant),
                ),
                Text(
                  'm.alloboany',
                  style: style?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: colors.primary.withValues(alpha: .4),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.open_in_new_rounded,
                  size: 13,
                  color: colors.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Installed app version and the author link, shown in navigation and settings.
class AppFooter extends StatefulWidget {
  const AppFooter({super.key});

  @override
  State<AppFooter> createState() => _AppFooterState();
}

class _AppFooterState extends State<AppFooter> {
  late final Future<String?> version = loadVersion();

  Future<String?> loadVersion() async {
    try {
      return await const MethodChannel('mwapi/app')
          .invokeMethod<String>('version');
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      FutureBuilder<String?>(
        future: version,
        builder: (context, snapshot) => Text(
          '${context.tr('رقم النسخة')} ${snapshot.data ?? '—'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      const Credit(),
    ],
  );
}
