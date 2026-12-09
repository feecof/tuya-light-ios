import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tuya_light/models/custom_scene.dart';
import 'package:tuya_light/models/default_turn_on_config.dart';
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/models/light_state.dart';
import 'package:tuya_light/services/light_controller.dart';
import 'package:tuya_light/services/secure_config_store.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';
import 'package:tuya_light/ui/widgets/diagnostics_panel.dart';

class _MemStore extends SecureConfigStore {
  LightDeviceConfig? storedConfig;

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

class _DiagFakeClient implements TuyaBulbClient, TuyaClientDiagnostics {
  @override
  LightDeviceConfig config;

  BulbDpsSnapshot? nextStatus = const BulbDpsSnapshot(
    isOn: true,
    mode: 'white',
    brightnessPercent: 70,
    cctPercent: 14,
    bulbType: 'B',
  );

  @override
  TuyaFailureKind? lastFailure;
  @override
  int? lastRetcode;
  @override
  Map<String, dynamic> dpMap = const {
    'switch': '20',
    'mode': '21',
    'brightness': '22',
    'colourtemp': '23',
    'colour': '24',
  };
  @override
  Map<String, dynamic>? lastRawDps = const {
    '20': true,
    '21': 'white',
    '22': 700,
    '23': 140,
    '26': 0,
    '34': 'AAA=',
  };

  _DiagFakeClient(this.config);

  @override
  void updateConfig(LightDeviceConfig next) => config = next;

  @override
  Future<BulbDpsSnapshot?> queryStatus() async => nextStatus;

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
  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  }) async =>
      true;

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

  testWidgets('diagnostics panel stays collapsed until tapped', (tester) async {
    late _DiagFakeClient client;
    final controller = LightController(
      store: _MemStore(cfg),
      clientFactory: (c) => client = _DiagFakeClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.state.connectionStatus, ConnectionStatus.connected);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiagnosticsPanel(controller: controller)),
      ),
    );
    await tester.pump();

    expect(find.text('Diagnostics'), findsOneWidget);
    expect(find.text('Active IP'), findsNothing);

    await tester.tap(find.text('Diagnostics'));
    await tester.pumpAndSettle();

    expect(find.text('Connection'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Active IP'), findsOneWidget);
    expect(find.text('192.168.7.3'), findsOneWidget);
    expect(find.text('v3.5'), findsOneWidget);
    expect(find.text('B'), findsOneWidget); // detected bulb DP layout
    expect(find.textContaining('switch:20'), findsOneWidget);
    expect(find.textContaining('colour:24'), findsOneWidget);
    expect(find.text('Raw DPS'), findsOneWidget);
    expect(find.textContaining('26: 0'), findsOneWidget);
    expect(find.text('Extra DPs'), findsOneWidget);
    expect(find.text('26, 34'), findsOneWidget);
    // No scan has run yet → placeholder.
    expect(find.text('Last LAN scan'), findsOneWidget);
    expect(find.text('No devices answered the LAN scan'), findsNothing);
    expect(client.lastFailure, isNull);
  });

  testWidgets('diagnostics panel surfaces wrong-key offline state live',
      (tester) async {
    late _DiagFakeClient client;
    final controller = LightController(
      store: _MemStore(cfg),
      clientFactory: (c) => client = _DiagFakeClient(c),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiagnosticsPanel(controller: controller)),
      ),
    );
    await tester.tap(find.text('Diagnostics'));
    await tester.pumpAndSettle();

    // Device stops answering and rejects the key.
    client
      ..nextStatus = null
      ..lastFailure = TuyaFailureKind.authFailed;
    await controller.refreshStatus(force: true);
    await tester.pumpAndSettle();

    expect(
      find.text('Offline · Wrong local key'),
      findsOneWidget,
    );
    expect(
      find.text('No devices answered the LAN scan'),
      findsOneWidget,
    );
    expect(controller.state.statusMessage, contains('Wrong local key'));
  });
}