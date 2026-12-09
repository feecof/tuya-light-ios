import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuya_light/models/custom_scene.dart';
import 'package:tuya_light/models/default_turn_on_config.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/models/light_presets.dart';
import 'package:tuya_light/models/light_state.dart';
import 'package:tuya_light/services/light_controller.dart';
import 'package:tuya_light/services/secure_config_store.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';

class _InMemoryStore extends SecureConfigStore {
  LightDeviceConfig? storedConfig;
  bool coolUnlocked = false;
  DefaultTurnOnConfig defaultTurnOn = const DefaultTurnOnConfig();
  List<CustomScene> customScenes = const [];

  _InMemoryStore({this.storedConfig});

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

  @override
  Future<DefaultTurnOnConfig> loadDefaultTurnOnConfig() async => defaultTurnOn;

  @override
  Future<void> saveDefaultTurnOnConfig(DefaultTurnOnConfig config) async {
    defaultTurnOn = config;
  }

  @override
  Future<List<CustomScene>> loadCustomScenes() async => customScenes;

  @override
  Future<void> saveCustomScenes(List<CustomScene> scenes) async {
    customScenes = scenes;
  }
}

class _FakeTuyaClient implements TuyaBulbClient, TuyaClientDiagnostics {
  @override
  LightDeviceConfig config;

  BulbDpsSnapshot? nextStatus;
  String? discoveredIp;
  bool failCommandsOnInitialIp = false;
  bool failNextCommand = false;
  final List<String> log = [];

  // Phase 4 diagnostics surface (opt-in via TuyaClientDiagnostics).
  @override
  TuyaFailureKind? lastFailure;
  @override
  int? lastRetcode;
  @override
  Map<String, dynamic> dpMap = const {'switch': '20', 'brightness': '22'};
  @override
  Map<String, dynamic>? lastRawDps;

  _FakeTuyaClient(this.config);

  @override
  void updateConfig(LightDeviceConfig next) {
    config = next;
  }

  @override
  Future<BulbDpsSnapshot?> queryStatus() async {
    log.add('status:${config.ip}');
    if (failCommandsOnInitialIp && config.ip == '192.168.7.3') {
      return null;
    }
    return nextStatus;
  }

  @override
  Future<bool> setPower(bool on) async {
    log.add('power:$on@${config.ip}');
    if (failNextCommand) {
      failNextCommand = false;
      return false;
    }
    return true;
  }

  @override
  Future<bool> setWhite({
    required int brightnessPercent,
    required int cctPercent,
    bool ensureOn = true,
  }) async {
    log.add('white:$brightnessPercent:$cctPercent:$ensureOn');
    return true;
  }

  @override
  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  }) async {
    log.add('color:$r,$g,$b:$ensureOn');
    return true;
  }

  @override
  Future<String?> discoverDeviceIp({int scanSeconds = 6}) async {
    log.add('scan');
    return discoveredIp;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  const testConfig = LightDeviceConfig(
    name: 'Room',
    deviceId: 'd7c4b8ba96d5622f0d1t1x',
    ip: '192.168.7.3',
    localKey: '0123456789abcdef',
    version: 3.5,
  );

  group('LightController', () {
    test('reconciles initial status and toggles power optimistically', () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        clientFactory: (cfg) {
          fake = _FakeTuyaClient(cfg)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: false,
              mode: 'white',
              brightnessPercent: 45,
              cctPercent: 26,
              bulbType: 'B',
            );
          return fake;
        },
      );

      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.connected);
      expect(controller.state.isOn, isFalse);
      expect(controller.state.brightness, 45);
      expect(controller.state.cctPercent, 26);

      await controller.togglePower();
      expect(controller.state.isOn, isTrue);
      expect(fake.log.last, 'power:true@192.168.7.3');
      controller.dispose();
    });

    test('debounces brightness drags and flushes final value immediately', () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        debounceDuration: const Duration(milliseconds: 80),
        clientFactory: (cfg) {
          fake = _FakeTuyaClient(cfg)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: true,
              mode: 'white',
              brightnessPercent: 50,
              cctPercent: 14,
            );
          return fake;
        },
      );

      await controller.initialize();
      fake.log.clear();

      controller.updateBrightness(60, isFinal: false);
      controller.updateBrightness(70, isFinal: false);
      controller.updateBrightness(80, isFinal: false);
      expect(fake.log, isEmpty);
      expect(controller.state.brightness, 80);

      controller.updateBrightness(85, isFinal: true);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(fake.log, ['white:85:14:true']);
      controller.dispose();
    });

    test('applying a new device config cancels pending debounced sends',
        () async {
      // Bug #7 regression: a queued drag send targeted the old config must
      // not fire after the user switches device configuration.
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        debounceDuration: const Duration(milliseconds: 80),
        clientFactory: (cfg) {
          fake = _FakeTuyaClient(cfg)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: true,
              mode: 'white',
              brightnessPercent: 50,
              cctPercent: 14,
            );
          return fake;
        },
      );

      await controller.initialize();
      fake.log.clear();

      controller.updateBrightness(60, isFinal: false);

      await controller.applyDeviceConfig(testConfig.copyWith(ip: '192.168.7.99'));
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(fake.log.where((entry) => entry.startsWith('white:')), isEmpty);
      controller.dispose();
    });

    test('one-touch Candle Amber applies RGB assist and powers on', () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        clientFactory: (cfg) {
          fake = _FakeTuyaClient(cfg)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: false,
              mode: 'white',
              brightnessPercent: 100,
              cctPercent: 0,
            );
          return fake;
        },
      );

      await controller.initialize();
      fake.log.clear();

      final candle = LightPresets.whites.firstWhere((p) => p.id == 'candle_amber');
      await controller.applyWhitePreset(candle);

      expect(controller.state.isOn, isTrue);
      expect(controller.state.isCandleAssist, isTrue);
      expect(fake.log, ['color:255,147,41:true']);
      controller.dispose();
    });

    test('offline messaging distinguishes wrong local key and tracks scans',
        () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        clientFactory: (cfg) => fake = _FakeTuyaClient(cfg),
      );

      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.offline);
      expect(
        controller.state.statusMessage,
        contains('No response on LAN'),
      );
      expect(
        controller.state.lastScanResult,
        'No devices answered the LAN scan',
      );

      // Device answers but rejects our key → actionable wrong-key message.
      fake.lastFailure = TuyaFailureKind.authFailed;
      await controller.refreshStatus(force: true);
      expect(controller.state.statusMessage, contains('Wrong local key'));
      expect(controller.lastFailureIsAuthKey, isTrue);
      controller.dispose();
    });

    test('quiet background misses do not flap a connected session', () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        clientFactory: (cfg) => fake = _FakeTuyaClient(cfg)
          ..nextStatus = const BulbDpsSnapshot(
            isOn: true,
            mode: 'white',
            brightnessPercent: 100,
            cctPercent: 0,
          ),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.connected);

      // Phase 4.1: transient background misses are tolerated — a single failed
      // quiet refresh must not flip a working session to offline.
      fake.nextStatus = null;
      await controller.refreshStatus(allowDiscoveryFallback: false, quiet: true);
      await controller.refreshStatus(allowDiscoveryFallback: false, quiet: true);
      expect(controller.state.connectionStatus, ConnectionStatus.connected);

      // Sustained misses (third consecutive) demote.
      await controller.refreshStatus(allowDiscoveryFallback: false, quiet: true);
      expect(controller.state.connectionStatus, ConnectionStatus.offline);

      // A success resets the counter: two more misses stay connected.
      fake.nextStatus = const BulbDpsSnapshot(isOn: true, mode: 'white');
      await controller.refreshStatus(allowDiscoveryFallback: false, quiet: true);
      expect(controller.state.connectionStatus, ConnectionStatus.connected);
      fake.nextStatus = null;
      await controller.refreshStatus(allowDiscoveryFallback: false, quiet: true);
      await controller.refreshStatus(allowDiscoveryFallback: false, quiet: true);
      expect(controller.state.connectionStatus, ConnectionStatus.connected);
    });

    test('falls back to UDP discovery when saved IP times out', () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        clientFactory: (cfg) {
          fake = _FakeTuyaClient(cfg)
            ..failCommandsOnInitialIp = true
            ..discoveredIp = '192.168.7.42'
            ..nextStatus = const BulbDpsSnapshot(
              isOn: true,
              mode: 'colour',
              brightnessPercent: 60,
              rgb: [255, 107, 43],
            );
          return fake;
        },
      );

      await controller.initialize();
      expect(controller.state.connectionStatus, ConnectionStatus.connected);
      expect(controller.state.activeIp, '192.168.7.42');
      expect(store.storedConfig?.ip, '192.168.7.42');
      expect(controller.state.baseColor, const Color(0xFFFF6B2B));
      controller.dispose();
    });

    test('relocates and persists IP automatically mid-session when command fails',
        () async {
      final store = _InMemoryStore(storedConfig: testConfig);
      late _FakeTuyaClient fake;
      final controller = LightController(
        store: store,
        clientFactory: (cfg) {
          fake = _FakeTuyaClient(cfg)
            ..nextStatus = const BulbDpsSnapshot(
              isOn: true,
              mode: 'white',
              brightnessPercent: 80,
              cctPercent: 14,
            );
          return fake;
        },
      );

      await controller.initialize();
      fake
        ..failNextCommand = true
        ..discoveredIp = '192.168.7.8';

      await controller.setPower(false);

      expect(controller.state.connectionStatus, ConnectionStatus.connected);
      expect(controller.state.activeIp, '192.168.7.8');
      expect(store.storedConfig?.ip, '192.168.7.8');
      expect(fake.log.last, 'power:false@192.168.7.8');
      controller.dispose();
    });

    test('isPrivateLanIpv4 accepts RFC1918 LAN addresses and rejects public IPs',
        () {
      expect(LiveTuyaBulbClient.isPrivateLanIpv4('192.168.7.8'), isTrue);
      expect(LiveTuyaBulbClient.isPrivateLanIpv4('10.0.0.42'), isTrue);
      expect(LiveTuyaBulbClient.isPrivateLanIpv4('172.16.5.9'), isTrue);
      expect(LiveTuyaBulbClient.isPrivateLanIpv4('172.32.0.1'), isFalse);
      expect(LiveTuyaBulbClient.isPrivateLanIpv4('8.8.8.8'), isFalse);
    });

    test(
        'isPrivateLanAdapterName accepts Wi-Fi/Ethernet and skips VPN/virtual adapters',
        () {
      expect(LiveTuyaBulbClient.isPrivateLanAdapterName('Wi-Fi'), isTrue);
      expect(LiveTuyaBulbClient.isPrivateLanAdapterName('Ethernet'), isTrue);
      expect(LiveTuyaBulbClient.isPrivateLanAdapterName('en0'), isTrue);
      expect(
        LiveTuyaBulbClient.isPrivateLanAdapterName('vEthernet (WSL)'),
        isFalse,
      );
      expect(
        LiveTuyaBulbClient.isPrivateLanAdapterName('CloudflareWARP'),
        isFalse,
      );
      expect(LiveTuyaBulbClient.isPrivateLanAdapterName('utun4'), isFalse);
      expect(LiveTuyaBulbClient.isPrivateLanAdapterName('pdp_ip0'), isFalse);
    });
  });
}
