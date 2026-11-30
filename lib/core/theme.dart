import 'package:flutter/material.dart';

/// Semantic rating colors for spaced repetition reviews.
@immutable
class RatingColors extends ThemeExtension<RatingColors> {
  const new({
    required this.again,
    required this.againForeground,
    required this.hard,
    required this.hardForeground,
    required this.good,
    required this.goodForeground,
    required this.easy,
    required this.easyForeground,
  });

  final Color again;
  final Color againForeground;
  final Color hard;
  final Color hardForeground;
  final Color good;
  final Color goodForeground;
  final Color easy;
  final Color easyForeground;

  static const fallback = RatingColors(
    again: Color(0xFFFFDAD6),
    againForeground: Color(0xFF93000A),
    hard: Color(0xFFFFE08B),
    hardForeground: Color(0xFF573E00),
    good: Color(0xFFDBEAFE),
    goodForeground: Color(0xFF1E40AF),
    easy: Color(0xFFD1FAE5),
    easyForeground: Color(0xFF065F46),
  );

  @override
  RatingColors copyWith({
    Color? again,
    Color? againForeground,
    Color? hard,
    Color? hardForeground,
    Color? good,
    Color? goodForeground,
    Color? easy,
    Color? easyForeground,
  }) {
    return RatingColors(
      again: again ?? this.again,
      againForeground: againForeground ?? this.againForeground,
      hard: hard ?? this.hard,
      hardForeground: hardForeground ?? this.hardForeground,
      good: good ?? this.good,
      goodForeground: goodForeground ?? this.goodForeground,
      easy: easy ?? this.easy,
      easyForeground: easyForeground ?? this.easyForeground,
    );
  }

  @override
  RatingColors lerp(ThemeExtension<RatingColors>? other, double t) {
    if (other is! RatingColors) return this;
    return RatingColors(
      again: Color.lerp(again, other.again, t) ?? again,
      againForeground:
          Color.lerp(againForeground, other.againForeground, t) ??
              againForeground,
      hard: Color.lerp(hard, other.hard, t) ?? hard,
      hardForeground:
          Color.lerp(hardForeground, other.hardForeground, t) ?? hardForeground,
      good: Color.lerp(good, other.good, t) ?? good,
      goodForeground:
          Color.lerp(goodForeground, other.goodForeground, t) ?? goodForeground,
      easy: Color.lerp(easy, other.easy, t) ?? easy,
      easyForeground:
          Color.lerp(easyForeground, other.easyForeground, t) ?? easyForeground,
    );
  }
}

/// Material 3 theme definitions.
///
/// Light and dark are derived from a single seed so both modes stay visually
/// consistent. LaTeX on a dark background is the known contrast risk, so any
/// change here must be re-checked against the golden tests (T7.3, T9.4).
abstract final class AppTheme {
  static const Color _seed = Color(0xFF3F51B5);

  static ThemeData get light => _build(Brightness.light);

  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: brightness,
    );

    final isDark = brightness == Brightness.dark;

    final ratingColors = isDark
        ? const RatingColors(
            again: Color(0xFF4A1A1A),
            againForeground: Color(0xFFFFB4AB),
            hard: Color(0xFF473200),
            hardForeground: Color(0xFFFFDF9E),
            good: Color(0xFF1E3A8A),
            goodForeground: Color(0xFFBFDBFE),
            easy: Color(0xFF064E3B),
            easyForeground: Color(0xFFA7F3D0),
          )
        : RatingColors.fallback;

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.3),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        scrolledUnderElevation: 2,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
      ),
      extensions: <ThemeExtension<dynamic>>[
        ratingColors,
      ],
    );
  }
}
