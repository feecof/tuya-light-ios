import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/models/light_state.dart';
import 'package:tuya_light/services/desktop_tray_service.dart';
import 'package:tuya_light/services/light_controller.dart';
import 'package:tuya_light/services/secure_config_store.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';

class _MemStore extends SecureConfigStore {
  LightDeviceConfig? storedConfig;
  bool coolUnlocked = false;

  _MemStore([this.storedConfig]);

  @override
  Future<LightDeviceConfig?> loadConfig() async => storedConfig;

  @override
  Future<void> saveConfig(LightDeviceConfig config) async {
    storedConfig = config;
  }

  @override
  Future<void> clearConfig() async {
    storedConfig = null;
  }

  @override
  Future<bool> loadCoolDaylightUnlocked() async => coolUnlocked;

  @override
  Future<void> saveCoolDaylightUnlocked(bool unlocked) async {
    coolUnlocked = unlocked;
  }
}

class _RecordingBulbClient implements TuyaBulbClient {
  @override
  LightDeviceConfig config;

  BulbDpsSnapshot snapshot = const BulbDpsSnapshot(
    isOn: true,
    mode: 'white',
    brightnessPercent: 75,
    cctPercent: 14,
  );

  int powerToggleCount = 0;
  int? lastWhiteBrightness;
  int? lastWhiteCct;
  List<int>? lastColorRgb;

  _RecordingBulbClient(this.config);

  @override
  void updateConfig(LightDeviceConfig next) => config = next;

  @override
  Future<BulbDpsSnapshot?> queryStatus() async => snapshot;

  @override
  Future<bool> setPower(bool on) async {
    powerToggleCount++;
    snapshot = BulbDpsSnapshot(
      isOn: on,
      mode: snapshot.mode,
      brightnessPercent: snapshot.brightnessPercent,
      cctPercent: snapshot.cctPercent,
    );
    return true;
  }

  @override
  Future<bool> setWhite({
    required int brightnessPercent,
    required int cctPercent,
    bool ensureOn = true,
  }) async {
    lastWhiteBrightness = brightnessPercent;
    lastWhiteCct = cctPercent;
    return true;
  }

  @override
  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  }) async {
    lastColorRgb = [r, g, b];
    return true;
  }

  @override
  Future<String?> discoverDeviceIp({int scanSeconds = 6}) async => null;

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('isSupported and initialize() are no-ops on iOS', () async {
    final prev = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = prev);

    expect(DesktopTrayService.isSupported, isFalse);

    final controller = LightController(store: _MemStore());
    addTearDown(controller.dispose);
    final tray = DesktopTrayService(controller: controller);

    await tray.initialize();
    await tray.hideToTray();
    await tray.showWindow();
    expect(controller.hasConfig, isFalse);
  });

  test('buildTrayMenuSpec, formatTrayTooltip, and handleMenuAction work cleanly',
      () async {
    const cfg = LightDeviceConfig(
      name: 'Room',
      deviceId: 'dev123',
      ip: '192.168.7.8',
      localKey: '0123456789abcdef',
    );
    late _RecordingBulbClient client;
    final controller = LightController(
      store: _MemStore(cfg),
      debounceDuration: Duration.zero,
      clientFactory: (c) => client = _RecordingBulbClient(c),
    );
    addTearDown(controller.dispose);
    final tray = DesktopTrayService(controller: controller);

    expect(formatTrayTooltip(controller), 'Room · Setup');

    await controller.initialize();
    expect(formatTrayTooltip(controller), 'Room · On (75% · 3232K)');

    final visibleMenu =
        buildTrayMenuSpec(controller, windowHiddenOrMinimized: false);
    expect(
      visibleMenu.map((e) => e.id),
      containsAll(['status', 'toggle_power', 'white:2', 'rgb:0', 'hide_window', 'exit_app']),
    );
    expect(visibleMenu.map((e) => e.id), isNot(contains('show_window')));

    final warmItem = visibleMenu.firstWhere((e) => e.id == 'white:2');
    expect(warmItem.checked, isTrue);

    final hiddenMenu =
        buildTrayMenuSpec(controller, windowHiddenOrMinimized: true);
    expect(hiddenMenu.map((e) => e.id), contains('show_window'));
    expect(hiddenMenu.map((e) => e.id), isNot(contains('hide_window')));

    await tray.handleMenuAction('brightness:25');
    expect(controller.state.brightness, 25);

    await tray.handleMenuAction('rgb:5');
    expect(client.lastColorRgb, isNotNull);
    expect(controller.state.mode, LightMode.colour);

    await tray.handleMenuAction('toggle_power');
    expect(client.powerToggleCount, 1);
    expect(formatTrayTooltip(controller), 'Room · Standby');

    // Direct left-click on Windows tray icon (dispatched as onTrayIconMouseDown)
    // toggles light power directly.
    tray.onTrayIconMouseDown();
    await Future<void>.delayed(Duration.zero);
    expect(client.powerToggleCount, 2);
    expect(formatTrayTooltip(controller), 'Room · On (25% · #44A8FF)');
  });

  test('formatTrayTooltip caps output within Win32 127-char limit', () async {
    final longCfg = LightDeviceConfig(
      name: 'R' * 140,
      deviceId: 'dev123',
      ip: '192.168.7.8',
      localKey: '0123456789abcdef',
    );
    final controller = LightController(
      store: _MemStore(longCfg),
      clientFactory: (c) => _RecordingBulbClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final tip = formatTrayTooltip(controller);
    expect(tip.length, lessThanOrEqualTo(127));
    expect(tip.endsWith('…'), isTrue);
  });

  test(
      'Windows tray right-click opens menu when hidden and executes selection',
      () async {
    final prev = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = prev);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const windowChannel = MethodChannel('window_manager');
    const screenChannel =
        MethodChannel('dev.leanflutter.plugins/screen_retriever');
    const trayChannel = MethodChannel('tray_manager');
    const desktopChannel = MethodChannel('com.local.tuyalight/desktop');

    final capturedMenuCalls = <List<dynamic>>[];
    final setIconPaths = <String>[];
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      switch (call.method) {
        case 'isVisible':
          return false;
        case 'isMinimized':
          return false;
        case 'getBounds':
          return <String, double>{
            'x': 100.0,
            'y': 100.0,
            'width': 400.0,
            'height': 700.0,
          };
        default:
          return true;
      }
    });
    messenger.setMockMethodCallHandler(screenChannel, (call) async {
      final display = <String, dynamic>{
        'id': '0',
        'name': 'primary',
        'size': <String, double>{'width': 1920.0, 'height': 1080.0},
        'visiblePosition': <String, double>{'dx': 0.0, 'dy': 0.0},
        'visibleSize': <String, double>{'width': 1920.0, 'height': 1040.0},
        'scaleFactor': 1.0,
      };
      if (call.method == 'getAllDisplays') {
        return <String, dynamic>{'displays': <Map<String, dynamic>>[display]};
      }
      if (call.method == 'getCursorScreenPoint') {
        return <String, double>{'dx': 100.0, 'dy': 100.0};
      }
      return display;
    });
    messenger.setMockMethodCallHandler(trayChannel, (call) async {
      if (call.method == 'setIcon') {
        final args = call.arguments as Map<dynamic, dynamic>;
        setIconPaths.add(args['iconPath'] as String);
      }
      return true;
    });
    messenger.setMockMethodCallHandler(desktopChannel, (call) async {
      if (call.method == 'showPopupMenu') {
        final args = call.arguments as Map<dynamic, dynamic>;
        capturedMenuCalls.add(args['items'] as List<dynamic>);
        return 'toggle_power';
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(screenChannel, null);
      messenger.setMockMethodCallHandler(trayChannel, null);
      messenger.setMockMethodCallHandler(desktopChannel, null);
    });

    const cfg = LightDeviceConfig(
      name: 'Room',
      deviceId: 'dev123',
      ip: '192.168.7.8',
      localKey: '0123456789abcdef',
    );
    late _RecordingBulbClient client;
    final controller = LightController(
      store: _MemStore(cfg),
      debounceDuration: Duration.zero,
      clientFactory: (c) => client = _RecordingBulbClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final tray = DesktopTrayService(controller: controller);
    await tray.initialize();
    addTearDown(tray.dispose);

    await tray.hideToTray();
    tray.onTrayIconRightMouseDown();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(capturedMenuCalls, hasLength(1));
    final ids = capturedMenuCalls.first
        .cast<Map<dynamic, dynamic>>()
        .map((e) => e['id'])
        .toList();
    expect(ids, contains('show_window'));
    expect(ids, contains('toggle_power'));
    expect(client.powerToggleCount, 1);
    expect(controller.state.isOn, isFalse);
    expect(selectTrayIconAsset(controller), kTrayIconOffAsset);
    expect(setIconPaths.first, endsWith('tray_icon.ico'));
    expect(setIconPaths.last, endsWith('tray_icon_off.ico'));

    // Direct left-click turns light back on and restores lit tray icon.
    tray.onTrayIconMouseDown();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.state.isOn, isTrue);
    expect(selectTrayIconAsset(controller), kTrayIconOnAsset);
    expect(setIconPaths.last, endsWith('tray_icon.ico'));
  });
}
