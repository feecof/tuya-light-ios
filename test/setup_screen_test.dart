import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/ui/screens/setup_screen.dart';

const _importJson =
    '[{"id":"my-device-abc123","local_key":"abcdef0123456789",'
    '"ip":"192.168.1.50","version":3.3,"name":"Kitchen"}]';

Future<WidgetTester> pumpSetup(WidgetTester tester,
    void Function(LightDeviceConfig) onSave) async {
  await tester.pumpWidget(
    MaterialApp(
      home: SetupScreen(
        onSaveConfig: (config) async {
          onSave(config);
        },
      ),
    ),
  );
  return tester;
}

void main() {
  testWidgets('Bug #6: parsed JSON device fields survive the save',
      (tester) async {
    // Detail fields are prefilled with placeholders; importing JSON must not
    // clobber the parsed id/ip/version with those placeholders.
    LightDeviceConfig? saved;
    await pumpSetup(tester, (c) => saved = c);
    await tester.enterText(find.byType(TextField).first, _importJson);
    await tester.pump();
    await tester.tap(find.text('Save & Connect'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    final s = saved!;
    expect(s.deviceId, 'my-device-abc123');
    expect(s.ip, '192.168.1.50');
    expect(s.version, 3.3);
    expect(s.localKey, 'abcdef0123456789');
  });

  testWidgets('Bug #6: user-edited detail fields still override the import',
      (tester) async {
    LightDeviceConfig? saved;
    await pumpSetup(tester, (c) => saved = c);
    await tester.enterText(find.byType(TextField).first, _importJson);
    await tester.pump();

    // Open Device Details and manually edit the Device ID + LAN IP.
    await tester.tap(find.textContaining('Device Details'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    // Order: import, Name, Device ID, LAN IP, Version.
    await tester.enterText(fields.at(2), 'manual-id-999');
    await tester.enterText(fields.at(3), '10.0.0.77');
    await tester.pump();

    // Expanded details can push the save button below the viewport.
    await tester.ensureVisible(find.text('Save & Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save & Connect'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    final s = saved!;
    expect(s.deviceId, 'manual-id-999');
    expect(s.ip, '10.0.0.77');
    // Untouched fields keep their parsed values.
    expect(s.version, 3.3);
    expect(s.localKey, 'abcdef0123456789');
  });

  testWidgets('raw local key paste still builds a config', (tester) async {
    LightDeviceConfig? saved;
    await pumpSetup(tester, (c) => saved = c);
    await tester.enterText(find.byType(TextField).first, 'fedcba9876543210');
    await tester.pump();

    await tester.tap(find.text('Save & Connect'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.localKey, 'fedcba9876543210');
  });
}