import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' as material;
import 'package:prism_ui/prism_ui.dart' as prism;
import '../../widgets/xb_legacy_material.dart';
import '../../widgets/xb_theme.dart' show XbTokens;

material.ColorScheme xbMaterialColorScheme(prism.ColorScheme source) =>
    material.ColorScheme(
      brightness: source.brightness,
      primary: source.primary,
      onPrimary: source.onPrimary,
      primaryContainer: source.primaryContainer,
      onPrimaryContainer: source.onPrimaryContainer,
      primaryFixed: source.primaryFixed,
      primaryFixedDim: source.primaryFixedDim,
      onPrimaryFixed: source.onPrimaryFixed,
      onPrimaryFixedVariant: source.onPrimaryFixedVariant,
      secondary: source.secondary,
      onSecondary: source.onSecondary,
      secondaryContainer: source.secondaryContainer,
      onSecondaryContainer: source.onSecondaryContainer,
      secondaryFixed: source.secondaryFixed,
      secondaryFixedDim: source.secondaryFixedDim,
      onSecondaryFixed: source.onSecondaryFixed,
      onSecondaryFixedVariant: source.onSecondaryFixedVariant,
      tertiary: source.tertiary,
      onTertiary: source.onTertiary,
      tertiaryContainer: source.tertiaryContainer,
      onTertiaryContainer: source.onTertiaryContainer,
      tertiaryFixed: source.tertiaryFixed,
      tertiaryFixedDim: source.tertiaryFixedDim,
      onTertiaryFixed: source.onTertiaryFixed,
      onTertiaryFixedVariant: source.onTertiaryFixedVariant,
      error: source.error,
      onError: source.onError,
      errorContainer: source.errorContainer,
      onErrorContainer: source.onErrorContainer,
      surface: source.surface,
      onSurface: source.onSurface,
      surfaceDim: source.surfaceDim,
      surfaceBright: source.surfaceBright,
      surfaceContainerLowest: source.surfaceContainerLowest,
      surfaceContainerLow: source.surfaceContainerLow,
      surfaceContainer: source.surfaceContainer,
      surfaceContainerHigh: source.surfaceContainerHigh,
      surfaceContainerHighest: source.surfaceContainerHighest,
      onSurfaceVariant: source.onSurfaceVariant,
      outline: source.outline,
      outlineVariant: source.outlineVariant,
      shadow: source.shadow,
      scrim: source.scrim,
      inverseSurface: source.inverseSurface,
      onInverseSurface: source.onInverseSurface,
      inversePrimary: source.inversePrimary,
      surfaceTint: source.surfaceTint,
    );

material.ThemeData xbMaterialHostTheme(prism.ThemeData source) =>
    material.ThemeData(
      useMaterial3: true,
      colorScheme: source.brightness == Brightness.light
          ? xbMaterialColorScheme(source.colorScheme).copyWith(
              surface: XbTokens.light.card,
              surfaceContainer: XbTokens.light.card,
              surfaceContainerHigh: XbTokens.light.card,
            )
          : xbMaterialColorScheme(source.colorScheme),
      canvasColor: source.brightness == Brightness.light ? XbTokens.light.sf : null,
      platform: source.platform,
      fontFamily: source.fontFamily,
      fontFamilyFallback: source.fontFamilyFallback,
      scaffoldBackgroundColor: source.scaffoldBackgroundColor,
      visualDensity: material.VisualDensity(
        horizontal: source.visualDensity.horizontal,
        vertical: source.visualDensity.vertical,
      ),
      materialTapTargetSize: switch (source.tapTargetSize) {
        prism.TapTargetSize.padded => material.MaterialTapTargetSize.padded,
        prism.TapTargetSize.shrinkWrap => material.MaterialTapTargetSize.shrinkWrap,
      },
    );

/// Prism uses surfaceContainer for pages and surfaceBright for cards.
/// Usable before the Navigator, preferences and account providers exist.
prism.ThemeData xbPrismSurfaceTheme(prism.ThemeData source) {
  if (source.brightness == Brightness.dark) return source;
  const colors = XbTokens.light;
  return source.copyWith(
    scaffoldBackgroundColor: colors.sf,
    colorScheme: source.colorScheme.copyWith(
      surface: colors.sf,
      surfaceContainer: colors.sf,
      surfaceContainerLow: colors.card,
      surfaceContainerLowest: colors.card,
      surfaceBright: colors.card,
      surfaceDim: colors.sfc,
      surfaceContainerHigh: colors.sfc,
      surfaceContainerHighest: colors.sfc,
      onSurface: colors.on,
      onSurfaceVariant: colors.onv,
      outlineVariant: colors.line,
      surfaceTint: const Color(0x00000000),
    ),
  );
}

/// Above the Navigator so pushed brand routes share the same Material host.
class XbUiCompatibilityHost extends StatelessWidget {
  const XbUiCompatibilityHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = xbPrismSurfaceTheme(prism.Theme.of(context));
    return prism.Theme(
      data: theme,
      child: material.Theme(
        data: xbMaterialHostTheme(theme),
        child: material.ScaffoldMessenger(child: xbLegacyMaterial(child)),
      ),
    );
  }
}
