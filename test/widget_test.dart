import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tuya_light/app.dart';
import 'package:tuya_light/models/custom_scene.dart';
import 'package:tuya_light/models/default_turn_on_config.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/services/light_controller.dart';
import 'package:tuya_light/services/secure_config_store.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';

class _MemStore extends SecureConfigStore {
  LightDeviceConfig? cfg;
  _MemStore([this.cfg]);

  @override
  Future<LightDeviceConfig?> loadConfig() async => cfg;

  @override
  Future<void> saveConfig(LightDeviceConfig config) async {
    cfg = config;
  }

  @override
  Future<void> clearConfig() async {
    cfg = null;
  }

  @override
  Future<bool> loadCoolDaylightUnlocked() async => false;

  @override
  Future<void> saveCoolDaylightUnlocked(bool unlocked) async {}

  @override
  Future<DefaultTurnOnConfig> loadDefaultTurnOnConfig() async =>
      const DefaultTurnOnConfig();

  @override
  Future<void> saveDefaultTurnOnConfig(DefaultTurnOnConfig config) async {}

  @override
  Future<List<CustomScene>> loadCustomScenes() async => const [];

  @override
  Future<void> saveCustomScenes(List<CustomScene> scenes) async {}
}

class _StubClient implements TuyaBulbClient {
  @override
  LightDeviceConfig config;

  _StubClient(this.config);

  @override
  Future<String?> discoverDeviceIp({int scanSeconds = 6}) async => null;

  @override
  Future<void> dispose() async {}

  @override
  Future<BulbDpsSnapshot?> queryStatus() async => const BulbDpsSnapshot(
        isOn: true,
        mode: 'white',
        brightnessPercent: 70,
        cctPercent: 14,
      );

  @override
  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  }) async =>
      true;

  @override
  Future<bool> setPower(bool on) async => true;

  @override
  Future<bool> setWhite({
    required int brightnessPercent,
    required int cctPercent,
    bool ensureOn = true,
  }) async =>
      true;

  @override
  void updateConfig(LightDeviceConfig next) {
    config = next;
  }
}

void main() {
  testWidgets('Shows SetupScreen when no key is saved', (tester) async {
    final controller = LightController(
      store: _MemStore(),
      clientFactory: (cfg) => _StubClient(cfg),
    );
    await controller.initialize();

    await tester.pumpWidget(TuyaLightApp(controller: controller));
    expect(find.text('Local Light Setup'), findsOneWidget);
    expect(find.text('Import tuyadevices.json'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('Shows HomeScreen with Whites/Colors tabs when configured', (tester) async {
    final controller = LightController(
      store: _MemStore(
        const LightDeviceConfig(
          ip: '192.168.7.3',
          localKey: '0123456789abcdef',
        ),
      ),
      clientFactory: (cfg) => _StubClient(cfg),
    );
    await controller.initialize();

    await tester.pumpWidget(TuyaLightApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Room'), findsOneWidget);
    expect(find.text('Light On'), findsOneWidget);
    expect(find.text('Whites'), findsOneWidget);
    expect(find.text('Colors'), findsOneWidget);
    expect(find.text('Eggshell'), findsOneWidget);

    await tester.tap(find.text('Colors'));
    await tester.pumpAndSettle();
    expect(find.text('Ember'), findsOneWidget);
    expect(find.text('Deep Ocean'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('Renders cleanly on narrow iPhone viewport without overflow or shortcut hints',
      (tester) async {
    final prev = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = prev);

    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = LightController(
      store: _MemStore(
        const LightDeviceConfig(
          name: 'Living Room Batten',
          ip: '192.168.100.123',
          localKey: '0123456789abcdef',
        ),
      ),
      clientFactory: (cfg) => _StubClient(cfg),
    );
    await controller.initialize();

    await tester.pumpWidget(TuyaLightApp(controller: controller));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Space: Power'), findsNothing);
    controller.dispose();
  });
}
