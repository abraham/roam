import 'package:material_ui/material_ui.dart';

/// Also in `res/values/colors.xml`, for the window before the first frame.
const _background = Color(0xFF0E0E10);

/// The space between the edge of the screen and what is on it.
const pageMargin = 16.0;

/// Text and controls don't get wider than this on large screens.
const maxContentWidth = 600.0;

/// How much larger the listener wants text, as a factor. Android makes large text less
/// larger than small text, so this is about the size of most text.
double textScaleOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;

/// Android's page transition, but Flutter's takes 450 ms, which feels slow for looking
/// into one book after another.
class _QuickPageTransitionsBuilder
    extends PredictiveBackPageTransitionsBuilder {
  const _QuickPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);
}

/// Dark and close to neutral, so book covers have the strongest colors.
///
/// Material 3 Expressive wherever Flutter has it.
final ThemeData roamTheme = _theme(
  ColorScheme.fromSeed(
    seedColor: const Color(0xFFE0A458),
    brightness: Brightness.dark,
    dynamicSchemeVariant: DynamicSchemeVariant.neutral,
    surface: _background,
    surfaceContainerLow: const Color(0xFF161618),
    surfaceContainer: const Color(0xFF1A1A1D),
    surfaceContainerHigh: const Color(0xFF222226),
    surfaceContainerHighest: const Color(0xFF2D2D32),
    // The one accent, for what can be done.
    primary: const Color(0xFFF7BB72),
    onPrimary: const Color(0xFF462A00),
  ),
);

/// Of sheets, on the sides that aren't at the edge of the screen.
const sheetRadius = Radius.circular(28);

ThemeData _theme(ColorScheme colors) {
  const expressive = StyleVariant.material3Expressive;
  // The page behind is almost black, so a darker color alone has no visible edge.
  final edge = BorderSide(color: colors.outlineVariant);
  return ThemeData(
    colorScheme: colors,
    typography: Typography.material2025(colorScheme: colors),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: _QuickPageTransitionsBuilder()},
    ),
    filledButtonTheme: const FilledButtonThemeData(variant: expressive),
    outlinedButtonTheme: const OutlinedButtonThemeData(variant: expressive),
    textButtonTheme: const TextButtonThemeData(variant: expressive),
    iconButtonTheme: const IconButtonThemeData(variant: expressive),
    // ignore: deprecated_member_use
    sliderTheme: const SliderThemeData(year2023: false),
    // ignore: deprecated_member_use
    progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerHigh,
      // Not an outline, which would have the label on its edge, half outside.
      border: const UnderlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(20)),
        borderSide: BorderSide.none,
      ),
    ),
    // `openSideSheet` has the same look.
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        side: edge,
        borderRadius: const BorderRadius.vertical(top: sheetRadius),
      ),
    ),
    // The usual one is almost the color of a sheet.
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        side: edge,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Behind a book, so the page takes on the mood of its cover.
BoxDecoration coverBackground(int? color) => BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: const [0, 0.7],
    colors: [color == null ? _background : Color(color), _background],
  ),
);

/// The bar on top of [coverBackground]. Hides what scrolls under it.
class CoverAppBar extends StatelessWidget {
  const CoverAppBar(this.color, {this.actions = const [], super.key});

  final int? color;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SliverAppBar(
    pinned: true,
    actions: actions,
    scrolledUnderElevation: 0,
    backgroundColor: WidgetStateColor.resolveWith(
      (states) => switch (color) {
        _ when !states.contains(WidgetState.scrolledUnder) =>
          Colors.transparent,
        final color? => Color(color),
        null => _background,
      },
    ),
  );
}
