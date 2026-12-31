import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Colours from the web app's styles.scss.
abstract final class Brand {
  static const teal = Color(0xFF33ABB0);

  /// The brand teal darkened until white text on it passes AA contrast.
  static const tealDeep = Color(0xFF14787D);
  static const cream = Color(0xFFFDEEDD);
  static const orange = Color(0xFFCE612E);
  static const success = Color(0xFF15803D);
  static const warning = Color(0xFFB45309);
  static const error = Color(0xFFDC2626);
}

@immutable
class Tones extends ThemeExtension<Tones> {
  const Tones({required this.success, required this.warning, required this.danger, required this.muted});
  final Color success;
  final Color warning;
  final Color danger;
  final Color muted;

  @override
  Tones copyWith() => this;
  @override
  Tones lerp(Tones? other, double t) => t < .5 ? this : other ?? this;
}

extension ThemeX on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
  Tones get tones => Theme.of(this).extension<Tones>()!;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: Brand.teal, brightness: brightness).copyWith(
    primary: dark ? const Color(0xFF5CC9CE) : Brand.tealDeep,
    onPrimary: dark ? const Color(0xFF00282A) : Colors.white,
    secondary: dark ? const Color(0xFFF0996F) : Brand.orange,
    surface: dark ? const Color(0xFF0B0D16) : const Color(0xFFF2F5F9),
    surfaceContainerLowest: dark ? const Color(0xFF151927) : Colors.white,
    onSurface: dark ? const Color(0xFFE2E8F0) : const Color(0xFF0F172A),
    onSurfaceVariant: dark ? const Color(0xFFA3B1C6) : const Color(0xFF556277),
    outlineVariant: dark ? const Color(0xFF283044) : const Color(0xFFE2E8F0),
    error: dark ? const Color(0xFFF87171) : Brand.error,
  );
  final body = GoogleFonts.plusJakartaSansTextTheme(ThemeData(brightness: brightness).textTheme)
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  // Each weight is its own font file, so it has to be asked for here: copyWith(fontWeight:) would not load it.
  TextStyle outfit(TextStyle? s) => GoogleFonts.outfit(textStyle: s, fontWeight: FontWeight.w700);
  TextStyle jakarta(TextStyle? s, FontWeight w) => GoogleFonts.plusJakartaSans(textStyle: s, fontWeight: w, letterSpacing: 0);
  final text = body.copyWith(
    displaySmall: outfit(body.displaySmall),
    headlineMedium: outfit(body.headlineMedium),
    headlineSmall: outfit(body.headlineSmall),
    titleLarge: outfit(body.titleLarge),
    titleMedium: jakarta(body.titleMedium, FontWeight.w700),
    titleSmall: jakarta(body.titleSmall, FontWeight.w700),
    labelLarge: jakarta(body.labelLarge, FontWeight.w700),
    labelMedium: jakarta(body.labelMedium, FontWeight.w500),
    labelSmall: jakarta(body.labelSmall, FontWeight.w500),
    bodyLarge: jakarta(body.bodyLarge, FontWeight.w500),
    bodyMedium: jakarta(body.bodyMedium, FontWeight.w500),
    bodySmall: jakarta(body.bodySmall, FontWeight.w500),
  );
  final field = OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant));
  final segment = WidgetStateProperty.resolveWith<Color?>((s) => s.contains(WidgetState.selected) ? scheme.primary : null);

  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    textTheme: text,
    extensions: [
      Tones(
        success: dark ? const Color(0xFF4ADE80) : Brand.success,
        warning: dark ? const Color(0xFFFBBF24) : Brand.warning,
        danger: scheme.error,
        muted: scheme.onSurfaceVariant,
      )
    ],
    appBarTheme: AppBarTheme(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: .5,
        shadowColor: scheme.shadow.withValues(alpha: .4),
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(fontSize: 22, color: scheme.onSurface)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          minimumSize: const Size(64, 50),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          side: BorderSide(color: scheme.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
          backgroundColor: segment,
          foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
          textStyle: WidgetStatePropertyAll(text.labelLarge)),
    ),
    chipTheme: ChipThemeData(
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: scheme.surfaceContainerLowest,
        selectedColor: scheme.primary.withValues(alpha: .16),
        labelStyle: text.labelLarge?.copyWith(fontSize: 13),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        shape: const StadiumBorder()),
    tabBarTheme: TabBarThemeData(
        labelStyle: text.labelLarge,
        unselectedLabelStyle: text.labelLarge,
        labelColor: scheme.onSurface,
        unselectedLabelColor: scheme.onSurfaceVariant,
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(borderRadius: BorderRadius.circular(3), borderSide: BorderSide(width: 3, color: scheme.primary)),
        dividerColor: scheme.outlineVariant),
    listTileTheme: ListTileThemeData(titleTextStyle: text.titleSmall?.copyWith(color: scheme.onSurface), iconColor: scheme.onSurfaceVariant),
    floatingActionButtonTheme:
        FloatingActionButtonThemeData(backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary, elevation: 3, shape: const StadiumBorder()),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 64,
      indicatorColor: Colors.transparent,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(size: 27, color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant)),
      labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => text.labelSmall?.copyWith(fontSize: 11, color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26)))),
    dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLowest, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
    snackBarTheme:
        SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}
