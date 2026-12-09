import 'package:material_ui/material_ui.dart';
import 'light_presets.dart';
import 'light_state.dart';

/// User-configured default state applied when the light recovers from a
/// physical wall-switch power cycle (offline -> connected with power ON).
class DefaultTurnOnConfig {
  final bool enabled;
  final LightMode mode;

  /// Master brightness percentage in 1..100.
  final int brightness;

  /// Hardware CCT percentage in 0..100 (0 = 2700K, 100 = 6500K).
  final int cctPercent;

  /// True for RGB-assisted Candle Amber (2000K) while in Whites mode.
  final bool isCandleAssist;

  /// Base hue/saturation color (value=1.0) for RGB / Candle Assist modes.
  final Color color;

  /// Optional preset id (e.g. 'warm_glow', 'ember'), or null if custom.
  final String? presetId;

  /// When true, applies only during [nightStartHour]..[nightEndHour].
  final bool onlyAtNight;

  /// Hour of day (0..23) when the night window begins (default 21 = 9 PM).
  final int nightStartHour;

  /// Hour of day (0..23) when the night window ends (default 7 = 7 AM).
  final int nightEndHour;

  const DefaultTurnOnConfig({
    this.enabled = false,
    this.mode = LightMode.white,
    this.brightness = 70,
    this.cctPercent = 14,
    this.isCandleAssist = false,
    this.color = const Color(0xFFFF6B2B),
    this.presetId = 'warm_glow',
    this.onlyAtNight = false,
    this.nightStartHour = 21,
    this.nightEndHour = 7,
  });

  /// Captures the current [LightState] as a default turn-on profile.
  factory DefaultTurnOnConfig.fromLightState(
    LightState state, {
    bool enabled = true,
    bool onlyAtNight = false,
    int nightStartHour = 21,
    int nightEndHour = 7,
  }) {
    final normalizedBase =
        HSVColor.fromColor(state.baseColor).withValue(1.0).toColor();
    return DefaultTurnOnConfig(
      enabled: enabled,
      mode: state.mode,
      brightness: state.brightness.clamp(1, 100),
      cctPercent: state.cctPercent.clamp(0, 100),
      isCandleAssist: state.isCandleAssist,
      color: normalizedBase,
      presetId: state.activePresetId,
      onlyAtNight: onlyAtNight,
      nightStartHour: nightStartHour.clamp(0, 23),
      nightEndHour: nightEndHour.clamp(0, 23),
    );
  }

  /// Creates a profile from a built-in [WhitePreset].
  factory DefaultTurnOnConfig.fromWhitePreset(
    WhitePreset preset, {
    bool enabled = true,
    int brightness = 70,
    bool onlyAtNight = false,
    int nightStartHour = 21,
    int nightEndHour = 7,
  }) {
    if (preset.isRgbAssist && preset.rgbAssist != null) {
      return DefaultTurnOnConfig(
        enabled: enabled,
        mode: LightMode.white,
        brightness: brightness.clamp(1, 100),
        cctPercent: 0,
        isCandleAssist: true,
        color: HSVColor.fromColor(preset.rgbAssist!).withValue(1.0).toColor(),
        presetId: preset.id,
        onlyAtNight: onlyAtNight,
        nightStartHour: nightStartHour.clamp(0, 23),
        nightEndHour: nightEndHour.clamp(0, 23),
      );
    }
    return DefaultTurnOnConfig(
      enabled: enabled,
      mode: LightMode.white,
      brightness: brightness.clamp(1, 100),
      cctPercent: (preset.cctPercent ?? 14).clamp(0, 100),
      isCandleAssist: false,
      presetId: preset.id,
      onlyAtNight: onlyAtNight,
      nightStartHour: nightStartHour.clamp(0, 23),
      nightEndHour: nightEndHour.clamp(0, 23),
    );
  }

  /// Creates a profile from a built-in [RgbPreset].
  factory DefaultTurnOnConfig.fromRgbPreset(
    RgbPreset preset, {
    bool enabled = true,
    int brightness = 70,
    bool onlyAtNight = false,
    int nightStartHour = 21,
    int nightEndHour = 7,
  }) {
    return DefaultTurnOnConfig(
      enabled: enabled,
      mode: LightMode.colour,
      brightness: brightness.clamp(1, 100),
      isCandleAssist: false,
      color: HSVColor.fromColor(preset.color).withValue(1.0).toColor(),
      presetId: preset.id,
      onlyAtNight: onlyAtNight,
      nightStartHour: nightStartHour.clamp(0, 23),
      nightEndHour: nightEndHour.clamp(0, 23),
    );
  }

  /// Whether this rule should apply at [now].
  bool isActiveAt(DateTime now) {
    if (!enabled) return false;
    if (!onlyAtNight) return true;
    final h = now.hour;
    if (nightStartHour == nightEndHour) return true;
    if (nightStartHour > nightEndHour) {
      // Overnight window, e.g. 21:00..07:00.
      return h >= nightStartHour || h < nightEndHour;
    }
    return h >= nightStartHour && h < nightEndHour;
  }

  Color get visualColor {
    if (mode == LightMode.colour) return color;
    if (isCandleAssist) return const Color(0xFFFF9329);
    return LightColorMath.cctPreviewColor(cctPercent);
  }

  String get summaryLabel {
    if (isCandleAssist) {
      return 'Candle Amber · 2000K · $brightness%';
    }
    if (mode == LightMode.white) {
      for (final p in LightPresets.whites) {
        if (!p.isRgbAssist && p.cctPercent == cctPercent) {
          return '${p.name} · ${p.kelvin}K · $brightness%';
        }
      }
      final k = LightColorMath.cctPercentToKelvin(cctPercent);
      return 'White · ${k}K · $brightness%';
    }
    final hex = LightColorMath.colorToHex(color);
    for (final p in LightPresets.nightSafeColors) {
      if (p.id == presetId || p.hexCode == hex) {
        return '${p.name} · $brightness%';
      }
    }
    return 'Color $hex · $brightness%';
  }

  DefaultTurnOnConfig copyWith({
    bool? enabled,
    LightMode? mode,
    int? brightness,
    int? cctPercent,
    bool? isCandleAssist,
    Color? color,
    String? presetId,
    bool clearPresetId = false,
    bool? onlyAtNight,
    int? nightStartHour,
    int? nightEndHour,
  }) {
    return DefaultTurnOnConfig(
      enabled: enabled ?? this.enabled,
      mode: mode ?? this.mode,
      brightness: (brightness ?? this.brightness).clamp(1, 100),
      cctPercent: (cctPercent ?? this.cctPercent).clamp(0, 100),
      isCandleAssist: isCandleAssist ?? this.isCandleAssist,
      color: color ?? this.color,
      presetId: clearPresetId ? null : (presetId ?? this.presetId),
      onlyAtNight: onlyAtNight ?? this.onlyAtNight,
      nightStartHour: (nightStartHour ?? this.nightStartHour).clamp(0, 23),
      nightEndHour: (nightEndHour ?? this.nightEndHour).clamp(0, 23),
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'mode': mode == LightMode.colour ? 'colour' : 'white',
        'brightness': brightness,
        'cct_percent': cctPercent,
        'is_candle_assist': isCandleAssist,
        'color': LightColorMath.colorToHex(color),
        if (presetId != null) 'preset_id': presetId,
        'only_at_night': onlyAtNight,
        'night_start_hour': nightStartHour,
        'night_end_hour': nightEndHour,
      };

  factory DefaultTurnOnConfig.fromJson(Map<String, dynamic> json) {
    final modeStr = json['mode']?.toString();
    final mode = modeStr == 'colour' ? LightMode.colour : LightMode.white;
    final rawBright = json['brightness'];
    final brightness =
        (rawBright is num ? rawBright.round() : 70).clamp(1, 100);
    final rawCct = json['cct_percent'];
    final cct = (rawCct is num ? rawCct.round() : 14).clamp(0, 100);
    final parsedColor = LightColorMath.tryParseHex(
          json['color']?.toString() ?? '',
        ) ??
        const Color(0xFFFF6B2B);
    final rawStart = json['night_start_hour'];
    final rawEnd = json['night_end_hour'];
    final startHour = (rawStart is num ? rawStart.round() : 21).clamp(0, 23);
    final endHour = (rawEnd is num ? rawEnd.round() : 7).clamp(0, 23);

    return DefaultTurnOnConfig(
      enabled: json['enabled'] == true,
      mode: mode,
      brightness: brightness,
      cctPercent: cct,
      isCandleAssist: json['is_candle_assist'] == true,
      color: parsedColor,
      presetId: json['preset_id']?.toString(),
      onlyAtNight: json['only_at_night'] == true,
      nightStartHour: startHour,
      nightEndHour: endHour,
    );
  }
}
