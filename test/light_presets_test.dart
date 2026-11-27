import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuya_light/models/light_presets.dart';

void main() {
  group('LightPresets & LightColorMath', () {
    test('defines verified warm-biased white presets', () {
      expect(LightPresets.whites.length, 6);
      final byId = {for (final p in LightPresets.whites) p.id: p};

      expect(byId['max_warm']!.cctPercent, 0);
      expect(byId['candle_amber']!.isRgbAssist, isTrue);
      expect(byId['candle_amber']!.rgbAssist, const Color(0xFFFF9329));
      expect(byId['warm_glow']!.cctPercent, 14);
      expect(byId['eggshell']!.cctPercent, 26);
      expect(byId['soft_linen']!.cctPercent, 40);
      expect(byId['neutral_task']!.cctPercent, 55);
    });

    test('defines all 7 night-safe RGB presets with exact hex codes', () {
      final hexes = {
        for (final p in LightPresets.nightSafeColors) p.name: p.hexCode,
      };
      expect(hexes, {
        'Ember': '#FF6B2B',
        'Sunset Peach': '#FF8A65',
        'Warm Gold': '#FFB347',
        'Dusty Rose': '#D96B8A',
        'Soft Lavender': '#9B7EDE',
        'Deep Ocean': '#2D6FA8',
        'Sage Mist': '#49A078',
      });
    });

    test('parses #RRGGBB and RRGGBB hex strings cleanly', () {
      expect(LightColorMath.tryParseHex('#FF9329'), const Color(0xFFFF9329));
      expect(LightColorMath.tryParseHex('2d6fa8'), const Color(0xFF2D6FA8));
      expect(LightColorMath.tryParseHex('#ZZZZZZ'), isNull);
    });

    test('maps CCT percentages to warm-to-daylight Kelvin', () {
      expect(LightColorMath.cctPercentToKelvin(0), 2700);
      expect(LightColorMath.cctPercentToKelvin(50), 4600);
      expect(LightColorMath.cctPercentToKelvin(100), 6500);
    });
  });
}
