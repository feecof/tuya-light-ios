import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tuya_light/models/custom_scene.dart';
import 'package:tuya_light/models/default_turn_on_config.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/models/light_presets.dart';
import 'package:tuya_light/models/light_state.dart';
import 'package:tuya_light/services/desktop_tray_service.dart';
import 'package:tuya_light/services/light_controller.dart';
import 'package:tuya_light/services/secure_config_store.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';
import 'package:tuya_light/ui/widgets/custom_scenes_bar.dart';

class _MemStore extends SecureConfigStore {
  LightDeviceConfig? cfg;
  List<CustomScene> scenes;

  _MemStore({this.cfg, this.scenes = const []});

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
  Future<DefaultTurnOnConfig> loadDefaultTurnOnConfig() async =>
      const DefaultTurnOnConfig();

  @override
  Future<void> saveDefaultTurnOnConfig(DefaultTurnOnConfig config) async {}

  @override
  Future<List<CustomScene>> loadCustomScenes() async => scenes;

  @override
  Future<void> saveCustomScenes(List<CustomScene> next) async => scenes = next;
}

class _SceneClient implements TuyaBulbClient {
  @override
  LightDeviceConfig config;

  final List<String> commands = [];

  _SceneClient(this.config);

  @override
  void updateConfig(LightDeviceConfig next) => config = next;

  @override
  Future<BulbDpsSnapshot?> queryStatus() async => const BulbDpsSnapshot(
        isOn: true,
        mode: 'white',
        brightnessPercent: 60,
        cctPercent: 26,
      );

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
  );

  test('CustomScene JSON round-trip and subtitle formatting', () {
    const scene = CustomScene(
      id: 'movie_night',
      name: 'Movie Night',
      mode: LightMode.colour,
      brightness: 35,
      color: Color(0xFF9B7EDE),
    );
    final decoded = CustomScene.fromJson(scene.toJson());
    expect(decoded.id, 'movie_night');
    expect(decoded.name, 'Movie Night');
    expect(decoded.mode, LightMode.colour);
    expect(decoded.brightness, 35);
    expect(LightColorMath.colorToHex(decoded.color), '#9B7EDE');
    expect(decoded.subtitle, '#9B7EDE · 35%');
  });

  test('LightController saves, applies, deduplicates, and deletes custom scenes',
      () async {
    late _SceneClient client;
    final store = _MemStore(cfg: cfg);
    final controller = LightController(
      store: store,
      debounceDuration: Duration.zero,
      clientFactory: (c) => client = _SceneClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.applyRgbPreset(LightPresets.nightSafeColors[4]);
    client.commands.clear();

    final s1 = await controller.saveCurrentAsScene('Late Coding');
    final s2 = await controller.saveCurrentAsScene('Late Coding');
    expect(s1.id, 'late_coding');
    expect(s2.id, 'late_coding_2');
    expect(controller.customScenes, hasLength(2));
    expect(store.scenes, hasLength(2));

    // Switch to white, then re-apply saved RGB scene.
    await controller.applyWhitePreset(LightPresets.whites[0]);
    client.commands.clear();

    await controller.applyCustomScene(s1);
    expect(controller.state.mode, LightMode.colour);
    expect(controller.state.activePresetId, s1.statePresetId);
    expect(client.commands.single, startsWith('color:'));

    await controller.deleteCustomScene(s1.id);
    expect(controller.customScenes.map((s) => s.id), [s2.id]);
    expect(controller.state.activePresetId, isNull);
  });

  test('Windows tray menu includes My Scenes submenu and dispatches scene actions',
      () async {
    const scene = CustomScene(
      id: 'reading',
      name: 'Reading',
      mode: LightMode.white,
      brightness: 80,
      cctPercent: 40,
    );
    late _SceneClient client;
    final store = _MemStore(cfg: cfg, scenes: [scene]);
    final controller = LightController(
      store: store,
      debounceDuration: Duration.zero,
      clientFactory: (c) => client = _SceneClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final tray = DesktopTrayService(controller: controller);
    await controller.applyCustomScene(scene);

    final menu = buildTrayMenuSpec(controller, windowHiddenOrMinimized: false);
    final myScenes = menu.firstWhere((item) => item.label == 'My Scenes');
    expect(myScenes.type, 'submenu');
    expect(myScenes.items.single.id, 'scene:reading');
    expect(myScenes.items.single.checked, isTrue);

    client.commands.clear();
    await tray.handleMenuAction('scene:reading');
    expect(client.commands, ['white:80:40:true']);
  });

  test('LightController.handleQuickAction executes iOS Home Screen Quick Actions',
      () async {
    const scene = CustomScene(
      id: 'chill',
      name: 'Chill',
      mode: LightMode.white,
      brightness: 25,
      cctPercent: 0,
      isCandleAssist: true,
      color: Color(0xFFFF9329),
    );
    late _SceneClient client;
    final controller = LightController(
      store: _MemStore(cfg: cfg, scenes: [scene]),
      debounceDuration: Duration.zero,
      clientFactory: (c) => client = _SceneClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.handleQuickAction('toggle_power');
    expect(controller.state.isOn, isFalse);

    await controller.handleQuickAction('warm_glow');
    expect(controller.state.isOn, isTrue);
    expect(controller.state.activePresetId, 'warm_glow');

    await controller.handleQuickAction('scene:chill');
    expect(controller.state.isCandleAssist, isTrue);
    expect(controller.state.brightness, 25);
    expect(client.commands.last, startsWith('color:'));
  });

  testWidgets('CustomScenesBar saves, applies, and deletes scenes',
      (tester) async {
    final store = _MemStore(cfg: cfg);
    final controller = LightController(
      store: store,
      debounceDuration: Duration.zero,
      clientFactory: (c) => _SceneClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => CustomScenesBar(
              scenes: controller.customScenes,
              state: controller.state,
              onApplyScene: controller.applyCustomScene,
              onSaveCurrentScene: controller.saveCurrentAsScene,
              onDeleteScene: controller.deleteCustomScene,
            ),
          ),
        ),
      ),
    );

    expect(find.text('My Scenes'), findsOneWidget);
    await tester.tap(find.text('Save Scene'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Focus Mode');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Focus Mode'), findsOneWidget);
    expect(controller.customScenes, hasLength(1));

    await tester.tap(find.byTooltip('Delete Focus Mode'));
    await tester.pumpAndSettle();
    expect(controller.customScenes, isEmpty);
  });
}
