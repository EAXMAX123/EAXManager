/// 应用主题：颜色、背景、文字样式
library;

import 'dart:io';

import 'package:flutter/material.dart';

import 'widgets/app_motion.dart';

import '../data/settings_store.dart' show AppSettings;

class AppTheme {
  AppTheme._();
  static const String navigationAssetDir = 'assets/navigation';
  static ThemeData build({required Brightness brightness, required int seed}) {
    final dark = brightness == Brightness.dark;
    final generated = ColorScheme.fromSeed(
      seedColor: Color(seed),
      brightness: brightness,
    );

    final canvas = dark ? const Color(0xff101013) : const Color(0xfff5f5f8);
    final surface = dark ? const Color(0xff1d1d21) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xff0b0b0d);
    final body = dark ? const Color(0xffe6e6ea) : const Color(0xff1d1d21);
    final meta = dark ? const Color(0xffa0a0a6) : const Color(0xff5c5c61);
    final line = dark ? const Color(0xff2a2a2e) : const Color(0xffdedede);
    final rule = dark ? const Color(0xff3a3a3f) : const Color(0xffc9c9cc);
    final bone = dark ? const Color(0xff2a2a2f) : const Color(0xffeef1f5);
    final accent = seed != AppSettings.defaultThemeSeed
        ? generated.primary
        : dark
        ? const Color(0xff78b7ff)
        : const Color(AppSettings.defaultThemeSeed);
    final scheme = generated.copyWith(
      primary: accent,
      onPrimary: dark ? const Color(0xff090a0d) : Colors.white,
      primaryContainer: bone,
      onPrimaryContainer: ink,
      secondary: ink,
      onSecondary: canvas,
      secondaryContainer: line,
      onSecondaryContainer: ink,
      tertiary: accent,
      onTertiary:
          ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
          ? Colors.white
          : Colors.black,
      tertiaryContainer: bone,
      onTertiaryContainer: ink,
      surface: surface,
      onSurface: ink,
      onSurfaceVariant: meta,
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: canvas,
      surfaceContainerLow: Color.alphaBlend(
        ink.withValues(alpha: dark ? 0.065 : 0.045),
        surface,
      ),
      surfaceContainer: surface,
      surfaceContainerHigh: line,
      surfaceContainerHighest: rule,
      outline: meta,
      outlineVariant: line,
      inverseSurface: ink,
      onInverseSurface: canvas,
      inversePrimary: canvas,
      error: dark ? const Color(0xffff6a57) : const Color(0xffbf2a1a),
    );
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: Platform.isWindows ? 'Microsoft YaHei UI' : null,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      dividerColor: line,
      fontFamilyFallback: Platform.isWindows
          ? const [
              'Microsoft YaHei UI',
              'Microsoft YaHei',
              'Noto Sans SC',
              'SimHei',
            ]
          : null,
    );
    final t = base.textTheme;
    final quiet = Color.alphaBlend(
      ink.withValues(alpha: dark ? 0.065 : 0.045),
      surface,
    );

    TextStyle heavy(double size) => t.titleLarge!.copyWith(
      fontSize: size,
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
      height: 1.22,
      letterSpacing: 0,
      color: ink,
    );
    final text = t.copyWith(
      headlineLarge: heavy(32).copyWith(letterSpacing: -.65),
      headlineMedium: heavy(28),
      headlineSmall: heavy(24),
      titleLarge: heavy(21),
      titleMedium: heavy(16).copyWith(fontWeight: FontWeight.w600),
      titleSmall: heavy(15).copyWith(fontWeight: FontWeight.w600),
      bodyLarge: t.bodyLarge!.copyWith(
        fontSize: 16,
        height: 1.45,
        color: body,
        letterSpacing: 0,
      ),
      bodyMedium: t.bodyMedium!.copyWith(
        height: 1.45,
        color: body,
        letterSpacing: 0,
      ),
      bodySmall: t.bodySmall!.copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
        fontSize: 12,
        height: 1.4,
        color: meta,
        letterSpacing: 0,
      ),
      labelLarge: t.labelLarge!.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
      labelSmall: t.labelSmall!.copyWith(
        fontSize: 11,
        height: 1.2,
        letterSpacing: 0,
      ),
    );
    const compact = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
    );
    final edge = BorderSide(color: line);
    OutlineInputBorder field(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );
    return base.copyWith(
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          ...const PageTransitionsTheme().builders,
          TargetPlatform.windows: const WindowPageMotion(),
          TargetPlatform.linux: const WindowPageMotion(),
        },
      ),
      textTheme: text,
      appBarTheme: AppBarThemeData(
        backgroundColor: canvas,
        foregroundColor: ink,
        titleTextStyle: heavy(17.5),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: const Border(),
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        color: surface,
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(18),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: meta,
        titleTextStyle: text.titleSmall,
        subtitleTextStyle: text.bodySmall,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: Color.alphaBlend(
          ink.withValues(alpha: dark ? .09 : .052),
          canvas,
        ),
        enabledBorder: field(Colors.transparent),
        focusedBorder: field(accent, 1.4),
        border: field(rule),
        hintStyle: text.bodyMedium?.copyWith(color: meta),
        prefixIconColor: meta,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        side: BorderSide.none,
        backgroundColor: quiet,
        selectedColor: accent,
        secondarySelectedColor: accent,
        labelStyle: TextStyle(
          fontFamily: t.bodyMedium?.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: body,
        ),
        secondaryLabelStyle: TextStyle(
          color: scheme.onPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          fontFamily: t.bodyMedium?.fontFamily,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        showCheckmark: false,
      ),
      tabBarTheme: base.tabBarTheme.copyWith(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(color: accent, width: 2.5),
        ),
        labelColor: ink,
        unselectedLabelColor: meta,
        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
        labelStyle: heavy(16),
        unselectedLabelStyle: text.bodyMedium?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 44),
          shape: compact,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: compact,
          side: BorderSide(color: rule),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: line,
        borderRadius: BorderRadius.circular(8),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: accent,
        thumbColor: Colors.white,
        trackHeight: 4,
        inactiveTrackColor: line,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? accent
              : ink.withValues(alpha: .18),
        ),
        thumbIcon: const WidgetStatePropertyAll(
          Icon(Icons.circle, color: Colors.white, size: 1),
        ),
      ),
      splashFactory: NoSplash.splashFactory,
      dividerTheme: DividerThemeData(
        color: ink.withValues(alpha: .10),
        thickness: .6,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        titleTextStyle: heavy(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        shape: compact.copyWith(side: edge),
        elevation: 2,
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        behavior: SnackBarBehavior.floating,
        shape: compact,
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: surface,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 580),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
      ),
    );
  }

  static Color success(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xff3ccb83)
      : const Color(0xff087a42);

  /// 背景装饰：设置了背景图就用图，否则用纯色
  static Widget backgroundDecor({
    required String imagePath,
    required Widget child,
  }) {
    if (!hasBackgroundImage(imagePath)) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(
          File(imagePath),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
        Builder(
          builder: (context) => ColoredBox(
            color: Theme.of(context).colorScheme.surface
                .withValues(alpha: 0.82),
          ),
        ),
        child,
      ],
    );
  }

  /// 是否配置了可用的背景图
  ///
  /// 只有这种情况下才需要把页面背景设成透明去透出图片，
  /// 否则透明背景会露出 Android 窗口底色（深色模式下就是黑的）。
  static bool hasBackgroundImage(String imagePath) {
    final path = imagePath.trim();
    if (path.isEmpty) return false;
    return File(path).existsSync();
  }
}
