import 'package:material_ui/material_ui.dart';

/// Colours of the app: warm near-black surfaces with an orange accent.
abstract final class AppColors {
  static const background = Color(0xFF0D0A09);
  static const orange = Color(0xFFFF7A1A);
  static const amber = Color(0xFFFFB347);
  static const coral = Color(0xFFFF5A36);
  static const onOrange = Color(0xFF1C0D03);
  static const text = Color(0xFFF7F1EC);
  static const muted = Color(0xFFB3A398);

  /// The other singer's lines in a duet.
  static const partner = Color(0xFF5AB8FF);

  /// Fill and edge of glass surfaces.
  static const glass = Color(0x14FFFFFF);
  static const glassStrong = Color(0x1FFFFFFF);
  static const edge = Color(0x24FFFFFF);

  /// Surfaces drawn over content (sheets, dialogs, snack bars).
  static const raised = Color(0xF01A1411);
}

const _radius = 20.0;

ThemeData appTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.orange,
    onPrimary: AppColors.onOrange,
    secondary: AppColors.amber,
    onSecondary: AppColors.onOrange,
    tertiary: AppColors.coral,
    surface: AppColors.background,
    onSurface: AppColors.text,
    onSurfaceVariant: AppColors.muted,
    outline: AppColors.edge,
    error: Color(0xFFFF6B6B),
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final stadium = const StadiumBorder();
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    textTheme: base.textTheme.apply(
      bodyColor: AppColors.text,
      displayColor: AppColors.text,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: AppColors.text,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: AppColors.text,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.orange,
        foregroundColor: AppColors.onOrange,
        disabledBackgroundColor: AppColors.glassStrong,
        shape: stadium,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        backgroundColor: AppColors.glass,
        side: const BorderSide(color: AppColors.edge),
        shape: stadium,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.orange,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: AppColors.text),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.glass,
      hintStyle: const TextStyle(color: AppColors.muted),
      labelStyle: const TextStyle(color: AppColors.muted),
      prefixIconColor: AppColors.muted,
      suffixIconColor: AppColors.muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(_radius),
        borderSide: const BorderSide(color: AppColors.edge),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(_radius),
        borderSide: const BorderSide(color: AppColors.edge),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(_radius),
        borderSide: const BorderSide(color: AppColors.orange, width: 1.4),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: AppColors.orange,
      inactiveTrackColor: Color(0x26FFFFFF),
      thumbColor: AppColors.orange,
      overlayColor: Color(0x29FF7A1A),
      trackHeight: 4,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.orange,
      linearTrackColor: Color(0x26FFFFFF),
      circularTrackColor: Color(0x1FFFFFFF),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.raised,
      contentTextStyle: const TextStyle(color: AppColors.text),
      actionTextColor: AppColors.orange,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.edge),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: const BorderSide(color: AppColors.edge),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: AppColors.muted,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.muted,
      textColor: AppColors.text,
    ),
    dividerTheme: const DividerThemeData(color: AppColors.edge, space: 1),
  );
}

/// For every text field's `onTapOutside`: a tap anywhere else, or starting
/// to scroll, puts the keyboard away. Flutter only does this with a mouse.
/// Buttons inside the field (clear) count as inside.
void hideKeyboard(PointerDownEvent _) =>
    FocusManager.instance.primaryFocus?.unfocus();
