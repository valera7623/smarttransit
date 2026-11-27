import 'package:material_ui/material_ui.dart';

/// Цвета, которые остаются читаемыми и на светлом, и на тёмном фоне.
class TransitColors extends ThemeExtension<TransitColors> {
  const TransitColors({
    required this.background,
    required this.card,
    required this.ink,
    required this.muted,
    required this.warning,
    required this.warningBackground,
  });

  final Color background;
  final Color card;
  final Color ink;
  final Color muted;
  final Color warning;
  final Color warningBackground;

  static const light = TransitColors(
    background: Color(0xFFF3F5F7),
    card: Color(0xFFFFFFFF),
    ink: Color(0xFF152033),
    muted: Color(0xFF3E4C5F),
    warning: Color(0xFF6B4E12),
    warningBackground: Color(0xFFFFF4E5),
  );

  static const dark = TransitColors(
    background: Color(0xFF12161C),
    card: Color(0xFF1C2430),
    ink: Color(0xFFF4F7FB),
    muted: Color(0xFFC5D0DE),
    warning: Color(0xFFF0D48A),
    warningBackground: Color(0xFF3E2A12),
  );

  @override
  TransitColors copyWith({
    Color? background,
    Color? card,
    Color? ink,
    Color? muted,
    Color? warning,
    Color? warningBackground,
  }) {
    return TransitColors(
      background: background ?? this.background,
      card: card ?? this.card,
      ink: ink ?? this.ink,
      muted: muted ?? this.muted,
      warning: warning ?? this.warning,
      warningBackground: warningBackground ?? this.warningBackground,
    );
  }

  @override
  TransitColors lerp(ThemeExtension<TransitColors>? other, double t) {
    if (other is! TransitColors) return this;
    return TransitColors(
      background: Color.lerp(background, other.background, t) ?? background,
      card: Color.lerp(card, other.card, t) ?? card,
      ink: Color.lerp(ink, other.ink, t) ?? ink,
      muted: Color.lerp(muted, other.muted, t) ?? muted,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      warningBackground: Color.lerp(warningBackground, other.warningBackground, t) ?? warningBackground,
    );
  }
}

extension TransitContext on BuildContext {
  TransitColors get transit => Theme.of(this).extension<TransitColors>() ?? TransitColors.light;
}

ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final palette = dark ? TransitColors.dark : TransitColors.light;
  const accent = Color(0xFF1F9D78);
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: brightness,
    primary: accent,
    surface: palette.card,
  );
  final base = dark ? Typography.material2021().white : Typography.material2021().black;
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.background,
    extensions: [palette],
    // Размер текста берётся из системы. Крупный шрифт увеличивает эти стили сам.
    textTheme: base.apply(bodyColor: palette.ink, displayColor: palette.ink),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: palette.card,
      indicatorColor: accent.withValues(alpha: 0.22),
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontWeight: FontWeight.w600)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.background,
      foregroundColor: palette.ink,
      surfaceTintColor: Colors.transparent,
    ),
  );
}

const inkColor = Color(0xFF152033);
const mutedColor = Color(0xFF3E4C5F);
