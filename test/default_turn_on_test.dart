import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tuya_light/models/custom_scene.dart';
import 'package:tuya_light/models/default_turn_on_config.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/models/light_presets.dart';
import 'package:tuya_light/models/light_state.dart';
import 'package:tuya_light/services/light_controller.dart';
import 'package:tuya_light/services/secure_config_store.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';
import 'package:tuya_light/ui/widgets/default_turn_on_panel.dart';

class _MemStore extends SecureConfigStore {
  LightDeviceConfig? cfg;
  DefaultTurnOnConfig defaultTurnOn;

  _MemStore({
    this.cfg,
    this.defaultTurnOn = const DefaultTurnOnConfig(),
  });

  @override
  Future<LightDeviceConfig?> loadConfig() async => cfg;

  @override
  Future<void> saveConfig(LightDeviceConfig config) async => cfg = config;

  @override
  Future<void> clearConfig() async => cfg = null;

  @override
  Future<bool> loadCoolDaylightUnlocked() async => false;

  @override
  Future<void> saveCoolDaylightUnlocked(bool unlocked) async {}

  @override
  Future<DefaultTurnOnConfig> loadDefaultTurnOnConfig() async => defaultTurnOn;

  @override
  Future<void> saveDefaultTurnOnConfig(DefaultTurnOnConfig config) async {
    defaultTurnOn = config;
  }

  @override
  Future<List<CustomScene>> loadCustomScenes() async => const [];

  @override
  Future<void> saveCustomScenes(List<CustomScene> scenes) async {}
}

class _RecoveryClient implements TuyaBulbClient {
  @override
  LightDeviceConfig config;

  BulbDpsSnapshot? nextStatus;
  final List<String> commands = [];

  _RecoveryClient(this.config);

  @override
  void updateConfig(LightDeviceConfig next) => config = next;

  @override
  Future<BulbDpsSnapshot?> queryStatus() async => nextStatus;

  @override
  Future<bool> setPower(bool on) async {
    commands.add('power:$on');
    return true;
  }

  @override
  Future<bool> setWhite({
    required int brightnessPercent,
    required int cctPercent,
    bool ensureOn = true,
  }) async {
    commands.add('white:$brightnessPercent:$cctPercent:$ensureOn');
    return true;
  }

  @override
  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  }) async {
    commands.add('color:$r,$g,$b:$ensureOn');
    return true;
  }

  @override
  Future<String?> discoverDeviceIp({int scanSeconds = 6}) async => null;

  @override
  Future<void> dispose() async {}
}

void main() {
  const cfg = LightDeviceConfig(
    name: 'Room',
    deviceId: 'dev123',
    ip: '192.168.7.3',
    localKey: '0123456789abcdef',
    version: 3.5,
  );

  group('DefaultTurnOnConfig', () {
    test('JSON round-trip preserves white, rgb, and night window settings', () {
      const original = DefaultTurnOnConfig(
        enabled: true,
        mode: LightMode.colour,
        brightness: 45,
        cctPercent: 26,
        isCandleAssist: false,
        color: Color(0xFF2D6FA8),
        presetId: 'deep_ocean',
        onlyAtNight: true,
        nightStartHour: 22,
        nightEndHour: 6,
      );
      final decoded = DefaultTurnOnConfig.fromJson(original.toJson());
      expect(decoded.enabled, isTrue);
      expect(decoded.mode, LightMode.colour);
      expect(decoded.brightness, 45);
      expect(decoded.cctPercent, 26);
      expect(decoded.isCandleAssist, isFalse);
      expect(LightColorMath.colorToHex(decoded.color), '#2D6FA8');
      expect(decoded.presetId, 'deep_ocean');
      expect(decoded.onlyAtNight, isTrue);
      expect(decoded.nightStartHour, 22);
      expect(decoded.nightEndHour, 6);
    });

    test('overnight night window checks hours cleanly across midnight', () {
      const rule = DefaultTurnOnConfig(
        enabled: true,
        onlyAtNight: true,
        nightStartHour: 21,
        nightEndHour: 7,
      );
      expect(rule.isActiveAt(DateTime(2026, 1, 1, 21, 0)), isTrue);
      expect(rule.isActiveAt(DateTime(2026, 1, 1, 23, 30)), isTrue);
      expect(rule.isActiveAt(DateTime(2026, 1, 2, 3, 15)), isTrue);
      expect(rule.isActiveAt(DateTime(2026, 1, 2, 6, 59)), isTrue);
      expect(rule.isActiveAt(DateTime(2026, 1, 2, 7, 0)), isFalse);
      expect(rule.isActiveAt(DateTime(2026, 1, 2, 14, 0)), isFalse);
    });
  });

  group('LightController physical-switch recovery', () {
    test('does NOT override an already-on bulb on initial app startup',
        () async {
      late _RecoveryClient client;
      final store = _MemStore(
        cfg: cfg,
        defaultTurnOn: const DefaultTurnOnConfig(
          enabled: true,
          mode: LightMode.white,
          brightness: 35,
          cctPercent: 14,
        ),
      );
      final controller = LightController(
        store: store,
        clientFactory: (c) {
          client = _RecoveryClient(c)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: true,
              mode: 'colour',
              brightnessPercent: 80,
              rgb: [0, 100, 255],
            );
          return client;
        },
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.connected);
      expect(controller.state.mode, LightMode.colour);
      expect(client.commands, isEmpty);
    });

    test('applies DefaultTurnOnConfig when bulb recovers from offline with isOn=true',
        () async {
      late _RecoveryClient client;
      final store = _MemStore(
        cfg: cfg,
        defaultTurnOn: DefaultTurnOnConfig.fromWhitePreset(
          LightPresets.whites[2], // Warm Glow 3000K (14%)
          enabled: true,
          brightness: 40,
        ),
      );
      final controller = LightController(
        store: store,
        clientFactory: (c) {
          client = _RecoveryClient(c)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: false,
              mode: 'white',
              brightnessPercent: 70,
              cctPercent: 14,
            );
          return client;
        },
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.connected);

      // Wall switch OFF -> bulb goes offline.
      client.nextStatus = null;
      await controller.refreshStatus(allowDiscoveryFallback: false, force: true);
      expect(controller.state.connectionStatus, ConnectionStatus.offline);

      // Wall switch ON -> bulb boots in bright cool white (100%, 100% CCT).
      client.nextStatus = const BulbDpsSnapshot(
        isOn: true,
        mode: 'white',
        brightnessPercent: 100,
        cctPercent: 100,
      );
      await controller.refreshStatus(allowDiscoveryFallback: false, force: true);

      expect(controller.state.connectionStatus, ConnectionStatus.connected);
      expect(controller.state.brightness, 40);
      expect(controller.state.cctPercent, 14);
      expect(client.commands, ['white:40:14:true']);
    });

    test('skips override outside night window and applies inside night window',
        () async {
      var fakeNow = DateTime(2026, 1, 1, 14, 0); // 2 PM (daytime)
      late _RecoveryClient client;
      final store = _MemStore(
        cfg: cfg,
        defaultTurnOn: DefaultTurnOnConfig.fromRgbPreset(
          LightPresets.nightSafeColors[0], // Ember
          enabled: true,
          brightness: 30,
          onlyAtNight: true,
          nightStartHour: 21,
          nightEndHour: 7,
        ),
      );
      final controller = LightController(
        store: store,
        now: () => fakeNow,
        clientFactory: (c) {
          client = _RecoveryClient(c)..nextStatus = null;
          return client;
        },
      );
      addTearDown(controller.dispose);

      // Starts offline (wall switch off).
      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.offline);

      // Daytime power-on: should NOT override.
      client.nextStatus = const BulbDpsSnapshot(
        isOn: true,
        mode: 'white',
        brightnessPercent: 100,
        cctPercent: 55,
      );
      await controller.refreshStatus(allowDiscoveryFallback: false, force: true);
      expect(client.commands, isEmpty);

      // Goes offline again, then powers on at 11 PM -> SHOULD override to Ember 30%.
      client.nextStatus = null;
      await controller.refreshStatus(allowDiscoveryFallback: false, force: true);
      fakeNow = DateTime(2026, 1, 1, 23, 0);
      client.nextStatus = const BulbDpsSnapshot(
        isOn: true,
        mode: 'white',
        brightnessPercent: 100,
        cctPercent: 55,
      );
      await controller.refreshStatus(allowDiscoveryFallback: false, force: true);
      expect(client.commands.length, 1);
      expect(client.commands.single, startsWith('color:'));
      expect(controller.state.mode, LightMode.colour);
      expect(controller.state.brightness, 30);
    });
  });

  testWidgets('DefaultTurnOnPanel captures current light and toggles rule',
      (tester) async {
    late _RecoveryClient client;
    final store = _MemStore(cfg: cfg);
    final controller = LightController(
      store: store,
      clientFactory: (c) {
        client = _RecoveryClient(c)
          ..nextStatus = const BulbDpsSnapshot(
            isOn: true,
            mode: 'white',
            brightnessPercent: 55,
            cctPercent: 26,
          );
        return client;
      },
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DefaultTurnOnPanel(controller: controller),
          ),
        ),
      ),
    );

    expect(find.text('Default Turn-On Mode'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);

    await tester.tap(find.text('Default Turn-On Mode'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Use Current Light'));
    await tester.pumpAndSettle();

    expect(controller.defaultTurnOn.enabled, isTrue);
    expect(controller.defaultTurnOn.brightness, 55);
    expect(controller.defaultTurnOn.cctPercent, 26);

    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();
    expect(client.commands, contains('white:55:26:true'));
  });
}
