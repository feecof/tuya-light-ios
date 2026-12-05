import 'package:material_ui/material_ui.dart';
import 'light_presets.dart';

enum LightMode {
  white,
  colour,
}

enum ConnectionStatus {
  disconnected,
  connecting,
  scanning,
  connected,
  offline,
}

/// Complete reactive state of the smart batten and its LAN link.
class LightState {
  final bool isOn;
  final LightMode mode;

  /// Master brightness percentage in 1..100.
  final int brightness;

  /// Hardware CCT warmth percentage in 0..100 (0 = warmest 2700K, 100 = coolest 6500K).
  final int cctPercent;

  /// Base hue/saturation color (full value=1.0) so brightness slider scales value independently.
  final Color baseColor;

  /// True when "Candle Amber" RGB assist is active while viewing the Whites tab.
  final bool isCandleAssist;

  /// Active preset identifier if currently matching a preset, else null.
  final String? activePresetId;

  /// Whether the user unlocked 66%..100% cool daylight range.
  final bool unlockCoolDaylight;

  /// Detected Tuya bulb DP layout ('A', 'B', 'C', etc.), for display/diagnostics.
  final String? bulbType;

  final ConnectionStatus connectionStatus;
  final String activeIp;
  final String? statusMessage;

  /// Human-readable result of the most recent LAN discovery scan, surfaced in
  /// the Diagnostics panel (null until a scan has run).
  final String? lastScanResult;

  const LightState({
    this.isOn = false,
    this.mode = LightMode.white,
    this.brightness = 70,
    this.cctPercent = 14,
    this.baseColor = const Color(0xFFFF6B2B),
    this.isCandleAssist = false,
    this.activePresetId = 'warm_glow',
    this.unlockCoolDaylight = false,
    this.bulbType,
    this.connectionStatus = ConnectionStatus.disconnected,
    this.activeIp = '',
    this.statusMessage,
    this.lastScanResult,
  });

  /// Color used for the OLED ambient radial glow & UI highlights.
  Color get activeVisualColor {
    if (mode == LightMode.colour) {
      return baseColor;
    }
    return LightColorMath.cctPreviewColor(cctPercent);
  }

  /// Glow intensity in 0.0..1.0 reflecting power + brightness.
  double get ambientGlowStrength {
    if (!isOn) return 0.0;
    return 0.25 + 0.75 * (brightness.clamp(1, 100) / 100.0);
  }

  HSVColor get hsv => HSVColor.fromColor(baseColor);

  String get hexCode => LightColorMath.colorToHex(baseColor);

  int get activeKelvin => isCandleAssist
      ? 2000
      : LightColorMath.cctPercentToKelvin(cctPercent);

  LightState copyWith({
    bool? isOn,
    LightMode? mode,
    int? brightness,
    int? cctPercent,
    Color? baseColor,
    bool? isCandleAssist,
    String? activePresetId,
    bool clearActivePreset = false,
    bool? unlockCoolDaylight,
    String? bulbType,
    ConnectionStatus? connectionStatus,
    String? activeIp,
    String? statusMessage,
    bool clearStatusMessage = false,
    String? lastScanResult,
    bool clearLastScanResult = false,
  }) {
    return LightState(
      isOn: isOn ?? this.isOn,
      mode: mode ?? this.mode,
      brightness: brightness ?? this.brightness,
      cctPercent: cctPercent ?? this.cctPercent,
      baseColor: baseColor ?? this.baseColor,
      isCandleAssist: isCandleAssist ?? this.isCandleAssist,
      activePresetId:
          clearActivePreset ? null : (activePresetId ?? this.activePresetId),
      unlockCoolDaylight: unlockCoolDaylight ?? this.unlockCoolDaylight,
      bulbType: bulbType ?? this.bulbType,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      activeIp: activeIp ?? this.activeIp,
      statusMessage:
          clearStatusMessage ? null : (statusMessage ?? this.statusMessage),
      lastScanResult: clearLastScanResult
          ? null
          : (lastScanResult ?? this.lastScanResult),
    );
  }
}
