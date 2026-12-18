import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

const appBrandNavy = Color(0xff14243b);
const appBrandGold = Color(0xffe9c46a);
const appStitchRed = Color(0xffd64133);

/// Condensed numerals for dates, times and counts (bundled, SIL OFL 1.1).
const appNumericFontFamily = 'BarlowCondensed';

abstract final class AppSpacing {
  static const double compact = 8;
  static const double regular = 16;
  static const double generous = 24;
}

@immutable
class AppVisualTokens extends ThemeExtension<AppVisualTokens> {
  const AppVisualTokens({
    required this.canvas,
    required this.surface,
    required this.text,
    required this.muted,
    required this.border,
    required this.accent,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.hero,
    required this.heroMuted,
    required this.heroBorder,
    required this.highlight,
  });

  final Color canvas;
  final Color surface;
  final Color text;
  final Color muted;
  final Color border;
  final Color accent;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;

  /// Deep navy block used for the next game day and detail headers.
  final Color hero;
  final Color heroMuted;
  final Color heroBorder;
  final Color highlight;

  static const light = AppVisualTokens(
    canvas: Color(0xfff4f2ed),
    surface: Color(0xffffffff),
    text: Color(0xff101828),
    muted: Color(0xff5b6472),
    border: Color(0xffe4e0d8),
    accent: appStitchRed,
    success: Color(0xff17653f),
    successSoft: Color(0xffe1f1e8),
    warning: Color(0xff8a5a12),
    warningSoft: Color(0xfffbf0d9),
    danger: Color(0xffa32c21),
    dangerSoft: Color(0xfffbe7e4),
    hero: appBrandNavy,
    heroMuted: Color(0xff9fb0c6),
    heroBorder: Color(0xff3a5170),
    highlight: appBrandGold,
  );

  static const dark = AppVisualTokens(
    canvas: Color(0xff0d1420),
    surface: Color(0xff172131),
    text: Color(0xfff1f3f6),
    muted: Color(0xffaab4c2),
    border: Color(0xff2e3b4e),
    accent: Color(0xffff7a6b),
    success: Color(0xff7fd6a6),
    successSoft: Color(0xff183c2c),
    warning: Color(0xffffd27d),
    warningSoft: Color(0xff493817),
    danger: Color(0xffffa5a5),
    dangerSoft: Color(0xff4e2628),
    hero: Color(0xff1b2d47),
    heroMuted: Color(0xff9fb0c6),
    heroBorder: Color(0xff3a5170),
    highlight: appBrandGold,
  );

  @override
  AppVisualTokens copyWith({
    Color? canvas,
    Color? surface,
    Color? text,
    Color? muted,
    Color? border,
    Color? accent,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
    Color? hero,
    Color? heroMuted,
    Color? heroBorder,
    Color? highlight,
  }) =>
      AppVisualTokens(
        canvas: canvas ?? this.canvas,
        surface: surface ?? this.surface,
        text: text ?? this.text,
        muted: muted ?? this.muted,
        border: border ?? this.border,
        accent: accent ?? this.accent,
        success: success ?? this.success,
        successSoft: successSoft ?? this.successSoft,
        warning: warning ?? this.warning,
        warningSoft: warningSoft ?? this.warningSoft,
        danger: danger ?? this.danger,
        dangerSoft: dangerSoft ?? this.dangerSoft,
        hero: hero ?? this.hero,
        heroMuted: heroMuted ?? this.heroMuted,
        heroBorder: heroBorder ?? this.heroBorder,
        highlight: highlight ?? this.highlight,
      );

  @override
  AppVisualTokens lerp(covariant AppVisualTokens? other, double t) =>
      other == null
          ? this
          : AppVisualTokens(
              canvas: Color.lerp(canvas, other.canvas, t)!,
              surface: Color.lerp(surface, other.surface, t)!,
              text: Color.lerp(text, other.text, t)!,
              muted: Color.lerp(muted, other.muted, t)!,
              border: Color.lerp(border, other.border, t)!,
              accent: Color.lerp(accent, other.accent, t)!,
              success: Color.lerp(success, other.success, t)!,
              successSoft: Color.lerp(successSoft, other.successSoft, t)!,
              warning: Color.lerp(warning, other.warning, t)!,
              warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
              danger: Color.lerp(danger, other.danger, t)!,
              dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
              hero: Color.lerp(hero, other.hero, t)!,
              heroMuted: Color.lerp(heroMuted, other.heroMuted, t)!,
              heroBorder: Color.lerp(heroBorder, other.heroBorder, t)!,
              highlight: Color.lerp(highlight, other.highlight, t)!,
            );
}

/// Condensed numeral style for dates, times and counts.
TextStyle appNumericStyle({
  required double size,
  FontWeight weight = FontWeight.w500,
  Color? color,
  double height = 1,
}) =>
    TextStyle(
      fontFamily: appNumericFontFamily,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: 0.3,
    );

extension AppThemeContext on BuildContext {
  AppVisualTokens get appTokens =>
      Theme.of(this).extension<AppVisualTokens>() ??
      (Theme.of(this).brightness == Brightness.light
          ? AppVisualTokens.light
          : AppVisualTokens.dark);
}

ThemeData appTheme(Brightness brightness) {
  final tokens = brightness == Brightness.light
      ? AppVisualTokens.light
      : AppVisualTokens.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: appBrandNavy,
    brightness: brightness,
    primary:
        brightness == Brightness.light ? appBrandNavy : const Color(0xffb7c9e2),
    secondary: tokens.accent,
    surface: tokens.surface,
    error: tokens.danger,
  );
  final textTheme = ThemeData(brightness: brightness).textTheme.apply(
        bodyColor: tokens.text,
        displayColor: tokens.text,
      );
  const controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(14)),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    extensions: [tokens],
    scaffoldBackgroundColor: tokens.canvas,
    // Swiping in from the left edge goes back a page on Android too, the
    // same way it already does on iOS.
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    textTheme: textTheme.copyWith(
      headlineLarge: textTheme.headlineLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineSmall:
          textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
      titleLarge: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      titleMedium: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      bodySmall: textTheme.bodySmall?.copyWith(color: tokens.muted),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      backgroundColor: tokens.canvas,
      foregroundColor: tokens.text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: textTheme.titleMedium?.copyWith(
        color: tokens.text,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: tokens.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: appBrandNavy.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
      ),
    ),
    dividerColor: tokens.border,
    listTileTheme: ListTileThemeData(
      iconColor: scheme.primary,
      textColor: tokens.text,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.regular,
        vertical: AppSpacing.compact,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surface,
      constraints: const BoxConstraints(minHeight: 44),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(44, 44),
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        shape: controlShape,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: controlShape,
        textStyle: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: scheme.primary,
        side: BorderSide(color: tokens.border),
        shape: controlShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: scheme.primary,
        shape: controlShape,
      ),
    ),
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(44, 44))),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        shape: const WidgetStatePropertyAll(controlShape),
        side: WidgetStatePropertyAll(BorderSide(color: tokens.border)),
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? tokens.hero
                : tokens.surface),
        foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? tokens.muted
                : states.contains(WidgetState.selected)
                    ? Colors.white
                    : tokens.text),
        iconColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? appBrandGold
                : tokens.muted),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      side: BorderSide(color: tokens.border),
      selectedColor: tokens.hero,
      checkmarkColor: appBrandGold,
      labelStyle: TextStyle(
        color: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : tokens.text),
      ),
    ),
    bannerTheme: MaterialBannerThemeData(
      backgroundColor: tokens.warningSoft,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: tokens.warning),
      padding: const EdgeInsets.all(AppSpacing.regular),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: tokens.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: 0.10),
      labelTextStyle: WidgetStatePropertyAll(
        textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: tokens.hero,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    focusColor: scheme.primary.withValues(alpha: 0.24),
  );
}

enum AppStatusTone { neutral, success, warning, danger }

class AppPageTitle extends StatelessWidget {
  const AppPageTitle({
    super.key,
    required this.title,
    this.subtitle,
  });

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: context.appTokens.muted),
              ),
            ],
          ],
        ),
      );
}

class AppSurfaceCard extends StatelessWidget {
  const AppSurfaceCard({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding ?? EdgeInsets.zero, child: child);
    return Semantics(
      label: semanticLabel,
      button: onTap != null,
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.compact),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? content
            : InkWell(
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: content,
                ),
              ),
      ),
    );
  }
}

class AppStatusBadge extends StatelessWidget {
  const AppStatusBadge({
    super.key,
    required this.label,
    this.tone = AppStatusTone.neutral,
    this.icon,
    this.large = false,
  });

  final String label;
  final AppStatusTone tone;
  final IconData? icon;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final (foreground, background) = switch (tone) {
      AppStatusTone.success => (tokens.success, tokens.successSoft),
      AppStatusTone.warning => (tokens.warning, tokens.warningSoft),
      AppStatusTone.danger => (tokens.danger, tokens.dangerSoft),
      AppStatusTone.neutral => (
          tokens.muted,
          tokens.border.withValues(alpha: .5)
        ),
    };
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: foreground),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  style: (large
                          ? Theme.of(context).textTheme.titleMedium
                          : Theme.of(context).textTheme.labelMedium)
                      ?.copyWith(
                          color: foreground, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AppNoticePanel extends StatelessWidget {
  const AppNoticePanel({
    super.key,
    required this.title,
    required this.message,
    this.tone = AppStatusTone.warning,
    this.icon = Icons.info_outline,
  });

  final String title;
  final String message;
  final AppStatusTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final (foreground, background) = switch (tone) {
      AppStatusTone.success => (tokens.success, tokens.successSoft),
      AppStatusTone.danger => (tokens.danger, tokens.dangerSoft),
      AppStatusTone.warning => (tokens.warning, tokens.warningSoft),
      AppStatusTone.neutral => (tokens.muted, tokens.surface),
    };
    return Semantics(
      container: true,
      liveRegion: tone == AppStatusTone.danger,
      label: '$title，$message',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.regular),
          decoration: BoxDecoration(
            color: background,
            border: Border.all(color: foreground.withValues(alpha: .35)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: foreground),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: foreground, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(message,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(color: foreground)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AppMetricTile extends StatelessWidget {
  const AppMetricTile({
    super.key,
    required this.label,
    required this.value,
    this.tone = AppStatusTone.neutral,
  });

  final String label;
  final String value;
  final AppStatusTone tone;

  @override
  Widget build(BuildContext context) => AppSurfaceCard(
        padding: const EdgeInsets.all(AppSpacing.regular),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppStatusBadge(label: label, tone: tone),
            const SizedBox(height: AppSpacing.compact),
            Text(value, style: Theme.of(context).textTheme.headlineSmall),
          ],
        ),
      );
}

class AppStatusPanel extends StatelessWidget {
  const AppStatusPanel({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.loading = false,
    this.liveRegion = false,
    this.tone = AppStatusTone.neutral,
  });

  final IconData icon;
  final String title;
  final String? message;
  final bool loading;
  final bool liveRegion;
  final AppStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final color = switch (tone) {
      AppStatusTone.success => tokens.success,
      AppStatusTone.warning => tokens.warning,
      AppStatusTone.danger => tokens.danger,
      AppStatusTone.neutral => Theme.of(context).colorScheme.primary,
    };
    final label = message == null ? title : '$title，$message';
    return Semantics(
      label: label,
      liveRegion: liveRegion,
      child: ExcludeSemantics(
        child: AppSurfaceCard(
          padding: const EdgeInsets.all(AppSpacing.generous),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                SizedBox(
                  width: 28,
                  height: 28,
                  child:
                      CircularProgressIndicator(strokeWidth: 3, color: color),
                )
              else
                Icon(icon, size: 32, color: color),
              const SizedBox(height: AppSpacing.regular),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (message != null) ...[
                const SizedBox(height: AppSpacing.compact),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: tokens.muted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The team crest. Its artwork sits on the brand navy, so it blends into
/// hero surfaces.
class AppTeamLogo extends StatelessWidget {
  const AppTeamLogo({super.key, this.size = 160});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '臺大棒球隊隊徽',
        image: true,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.18),
          child: Image.asset(
            'assets/brand/team_logo.png',
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => SizedBox(
              width: size,
              height: size,
              child: const ColoredBox(color: appBrandNavy),
            ),
          ),
        ),
      );
}
