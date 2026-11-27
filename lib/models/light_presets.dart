import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Preset category in the Whites tab.
class WhitePreset {
  final String id;
  final String name;
  final String subtitle;
  final int kelvin;

  /// Hardware CCT percentage (0 = warmest ~2700K, 100 = coolest ~6500K).
  /// Null when this preset uses RGB assist (e.g. Candle Amber).
  final int? cctPercent;

  /// Optional RGB override for ultra-warm presets deeper than 2700K.
  final Color? rgbAssist;

  /// Visual preview swatch in the UI.
  final Color swatch;

  const WhitePreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.kelvin,
    this.cctPercent,
    this.rgbAssist,
    required this.swatch,
  });

  bool get isRgbAssist => rgbAssist != null;
}

/// Curated night-safe RGB ambient preset.
class RgbPreset {
  final String id;
  final String name;
  final String subtitle;
  final Color color;

  const RgbPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.color,
  });

  String get hexCode => LightColorMath.colorToHex(color);
}

class LightPresets {
  LightPresets._();

  /// Default cap for the warmth slider so evening use never hits harsh blue daylight.
  static const int defaultMaxWarmthPercent = 65;

  static const List<WhitePreset> whites = [
    WhitePreset(
      id: 'max_warm',
      name: 'Max Warm',
      subtitle: '2700K · Deepest white LEDs',
      kelvin: 2700,
      cctPercent: 0,
      swatch: Color(0xFFFFB26B),
    ),
    WhitePreset(
      id: 'candle_amber',
      name: 'Candle Amber',
      subtitle: '2000K · RGB warm wind-down',
      kelvin: 2000,
      rgbAssist: Color(0xFFFF9329),
      swatch: Color(0xFFFF9329),
    ),
    WhitePreset(
      id: 'warm_glow',
      name: 'Warm Glow',
      subtitle: '3000K · Cozy incandescent',
      kelvin: 3000,
      cctPercent: 14,
      swatch: Color(0xFFFFC58A),
    ),
    WhitePreset(
      id: 'eggshell',
      name: 'Eggshell',
      subtitle: '3400K · Creamy off-white',
      kelvin: 3400,
      cctPercent: 26,
      swatch: Color(0xFFFFD8B0),
    ),
    WhitePreset(
      id: 'soft_linen',
      name: 'Soft Linen',
      subtitle: '3900K · Clean natural white',
      kelvin: 3900,
      cctPercent: 40,
      swatch: Color(0xFFFFE5CC),
    ),
    WhitePreset(
      id: 'neutral_task',
      name: 'Neutral Task',
      subtitle: '4500K · Crisp without glare',
      kelvin: 4500,
      cctPercent: 55,
      swatch: Color(0xFFFFF1E4),
    ),
  ];

  static const List<RgbPreset> nightSafeColors = [
    RgbPreset(
      id: 'ember',
      name: 'Ember',
      subtitle: 'Warm fireplace glow',
      color: Color(0xFFFF6B2B),
    ),
    RgbPreset(
      id: 'sunset_peach',
      name: 'Sunset Peach',
      subtitle: 'Soft warm coral',
      color: Color(0xFFFF8A65),
    ),
    RgbPreset(
      id: 'warm_gold',
      name: 'Warm Gold',
      subtitle: 'Mellow amber nightlight',
      color: Color(0xFFFFB347),
    ),
    RgbPreset(
      id: 'dusty_rose',
      name: 'Dusty Rose',
      subtitle: 'Calm muted pink',
      color: Color(0xFFD96B8A),
    ),
    RgbPreset(
      id: 'soft_lavender',
      name: 'Soft Lavender',
      subtitle: 'Gentle twilight violet',
      color: Color(0xFF9B7EDE),
    ),
    RgbPreset(
      id: 'deep_ocean',
      name: 'Deep Ocean',
      subtitle: 'Soothing low-glare blue',
      color: Color(0xFF2D6FA8),
    ),
    RgbPreset(
      id: 'sage_mist',
      name: 'Sage Mist',
      subtitle: 'Soft forest green',
      color: Color(0xFF49A078),
    ),
  ];
}

/// Color math helpers for CCT previews, RGB/HSV scaling, and Hex formatting.
class LightColorMath {
  LightColorMath._();

  /// Converts hardware CCT percentage (0..100) to approximate Kelvin (2700K..6500K).
  static int cctPercentToKelvin(int cctPercent) {
    final clamped = cctPercent.clamp(0, 100);
    return (2700 + (3800 * clamped / 100.0)).round();
  }

  /// Visual UI tint color representing a given CCT percentage (0..100).
  static Color cctPreviewColor(int cctPercent) {
    final t = cctPercent.clamp(0, 100) / 100.0;
    if (t <= 0.55) {
      return Color.lerp(
        const Color(0xFFFFB066),
        const Color(0xFFFFF1E4),
        t / 0.55,
      )!;
    }
    return Color.lerp(
      const Color(0xFFFFF1E4),
      const Color(0xFFE6F0FF),
      (t - 0.55) / 0.45,
    )!;
  }

  /// Formats a Flutter [Color] as `#RRGGBB`.
  static String colorToHex(Color color) {
    final r = (color.r * 255.0).round().clamp(0, 255);
    final g = (color.g * 255.0).round().clamp(0, 255);
    final b = (color.b * 255.0).round().clamp(0, 255);
    return '#${r.toRadixString(16).padLeft(2, '0')}'
            '${g.toRadixString(16).padLeft(2, '0')}'
            '${b.toRadixString(16).padLeft(2, '0')}'
        .toUpperCase();
  }

  /// Parses `#RRGGBB` or `RRGGBB` into a [Color]. Returns null if invalid.
  static Color? tryParseHex(String input) {
    final clean = input.trim().replaceFirst('#', '');
    if (clean.length != 6) return null;
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return null;
    return Color(0xFF000000 | val);
  }

  /// Applies master brightness (1..100) to an RGB color while preserving its hue & saturation.
  static Color scaleColorByBrightness(Color baseColor, int brightnessPercent) {
    final hsv = HSVColor.fromColor(baseColor);
    final v = (brightnessPercent.clamp(1, 100) / 100.0);
    return hsv.withValue(math.max(0.01, v)).toColor();
  }
}
