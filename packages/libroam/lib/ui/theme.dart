import 'package:material_ui/material_ui.dart';

/// Also in `res/values/colors.xml`, for the window before the first frame.
const _background = Color(0xFF0E0E10);

/// Dark and close to neutral, so book covers have the strongest colors.
final ThemeData libroamTheme = _theme(
  ColorScheme.fromSeed(
    seedColor: const Color(0xFFE0A458),
    brightness: Brightness.dark,
    surface: _background,
  ),
);

ThemeData _theme(ColorScheme colors) => ThemeData(
  colorScheme: colors,
  typography: Typography.material2025(colorScheme: colors),
  filledButtonTheme: const FilledButtonThemeData(
    variant: StyleVariant.material3Expressive,
  ),
);
