import 'package:material_ui/material_ui.dart';
import 'light_presets.dart';
import 'light_state.dart';

/// User-saved lighting scene shared across Home UI, Windows Tray,
/// Default Turn-On Mode, and iOS Siri / Shortcuts.
class CustomScene {
  final String id;
  final String name;
  final LightMode mode;

  /// Master brightness percentage in 1..100.
  final int brightness;

  /// Hardware CCT percentage in 0..100 (0 = 2700K, 100 = 6500K).
  final int cctPercent;

  /// True when using RGB-assisted Candle Amber (2000K) in white mode.
  final bool isCandleAssist;

  /// Base hue/saturation color (value=1.0) for RGB / Candle Assist modes.
  final Color color;

  const CustomScene({
    required this.id,
    required this.name,
    required this.mode,
    required this.brightness,
    this.cctPercent = 14,
    this.isCandleAssist = false,
    this.color = const Color(0xFFFF6B2B),
  });

  factory CustomScene.fromLightState({
    required String id,
    required String name,
    required LightState state,
  }) {
    final normalized =
        HSVColor.fromColor(state.baseColor).withValue(1.0).toColor();
    return CustomScene(
      id: id,
      name: name.trim(),
      mode: state.mode,
      brightness: state.brightness.clamp(1, 100),
      cctPercent: state.cctPercent.clamp(0, 100),
      isCandleAssist: state.isCandleAssist,
      color: normalized,
    );
  }

  /// Visual color dot/accent used in UI chips and Siri summaries.
  Color get visualColor {
    if (mode == LightMode.colour) return color;
    if (isCandleAssist) return const Color(0xFFFF9329);
    return LightColorMath.cctPreviewColor(cctPercent);
  }

  String get subtitle {
    if (isCandleAssist) return '2000K · $brightness%';
    if (mode == LightMode.white) {
      return '${LightColorMath.cctPercentToKelvin(cctPercent)}K · $brightness%';
    }
    return '${LightColorMath.colorToHex(color)} · $brightness%';
  }

  /// Active preset identifier used in [LightState.activePresetId].
  String get statePresetId => 'scene:$id';

  CustomScene copyWith({
    String? id,
    String? name,
    LightMode? mode,
    int? brightness,
    int? cctPercent,
    bool? isCandleAssist,
    Color? color,
  }) {
    return CustomScene(
      id: id ?? this.id,
      name: name ?? this.name,
      mode: mode ?? this.mode,
      brightness: (brightness ?? this.brightness).clamp(1, 100),
      cctPercent: (cctPercent ?? this.cctPercent).clamp(0, 100),
      isCandleAssist: isCandleAssist ?? this.isCandleAssist,
      color: color ?? this.color,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'mode': mode == LightMode.colour ? 'colour' : 'white',
        'brightness': brightness,
        'cct_percent': cctPercent,
        'is_candle_assist': isCandleAssist,
        'color': LightColorMath.colorToHex(color),
      };

  factory CustomScene.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    final name = (json['name'] ?? '').toString().trim();
    final mode =
        json['mode']?.toString() == 'colour' ? LightMode.colour : LightMode.white;
    final rawBright = json['brightness'];
    final brightness =
        (rawBright is num ? rawBright.round() : 70).clamp(1, 100);
    final rawCct = json['cct_percent'];
    final cct = (rawCct is num ? rawCct.round() : 14).clamp(0, 100);
    final parsedColor = LightColorMath.tryParseHex(
          json['color']?.toString() ?? '',
        ) ??
        const Color(0xFFFF6B2B);

    return CustomScene(
      id: id.isEmpty ? 'scene_${name.hashCode}' : id,
      name: name.isEmpty ? 'Scene' : name,
      mode: mode,
      brightness: brightness,
      cctPercent: cct,
      isCandleAssist: json['is_candle_assist'] == true,
      color: parsedColor,
    );
  }
}
