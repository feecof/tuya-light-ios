import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tuya_light/ui/widgets/tactile_slider.dart';

/// Bug #9 regression: pointer input must map over the thumb's travel space
/// (`width - 24`), not the full widget width.
Future<double?> tapSliderAt({
  required WidgetTester tester,
  required double dxFromTrackLeft,
  double min = 10,
  double max = 100,
  double startValue = 50,
}) async {
  double? endValue;
  // Slider root has 14 px horizontal padding -> inner track width is 252-28.
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 252,
            child: TactileSlider(
              label: 'Brightness',
              valueLabel: '50%',
              icon: Icons.brightness_6_rounded,
              value: startValue,
              min: min,
              max: max,
              activeColor: Colors.white,
              onChanged: (_) {},
              onChangeEnd: (v) => endValue = v,
            ),
          ),
        ),
      ),
    ),
  );

  final rect = tester.getRect(find.byType(GestureDetector));
  // The GestureDetector wraps the 34 px track; localPos.dx is measured from
  // the track's left edge, matching valueFor's coordinate space.
  await tester.tapAt(Offset(rect.left + dxFromTrackLeft, rect.center.dy));
  await tester.pump();
  return endValue;
}

void main() {
  testWidgets('tap at right end of thumb travel maps to max value',
      (tester) async {
    // Inner track width = 252 - 28 = 224; thumb travels 224 - 24 = 200 px.
    // Right-most thumb-center position is dx = 12 + 200 = 212.
    final value = await tapSliderAt(tester: tester, dxFromTrackLeft: 212);
    expect(value, 100);
  });

  testWidgets('tap at left end of thumb travel maps to min value',
      (tester) async {
    final value = await tapSliderAt(tester: tester, dxFromTrackLeft: 12);
    expect(value, 10);
  });

  testWidgets('tap at 3/4 of thumb travel maps to 3/4 value',
      (tester) async {
    // dx = 12 + 150 -> t = 0.75 -> 10 + 0.75 * 90 = 77.5.
    // (Old buggy full-width mapping would give ~75.5 here.)
    final value = await tapSliderAt(tester: tester, dxFromTrackLeft: 162);
    expect(value, isNotNull);
    expect(value!, closeTo(77.5, 0.8));
  });

  testWidgets('tap in left padding clamps to min, right pad clamps to max',
      (tester) async {
    // Slightly outside the travel space still clamps sensibly (stay within
    // the gesture area, which measures a hair under the nominal track width).
    expect(await tapSliderAt(tester: tester, dxFromTrackLeft: 0), 10);
    expect(await tapSliderAt(tester: tester, dxFromTrackLeft: 221), 100);
  });
}