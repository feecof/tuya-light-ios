import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../models/custom_scene.dart';
import '../models/default_turn_on_config.dart';
import '../models/light_device_config.dart';
import '../models/light_presets.dart';
import '../models/light_state.dart';
import 'ios_platform_bridge.dart';
import 'secure_config_store.dart';
import 'tuya_protocol_client.dart';

/// Coordinates optimistic UI updates, slider debouncing with guaranteed trailing
/// final commands, DPS reconciliation, and LAN auto-discovery fallback.
class LightController extends ChangeNotifier {
  final SecureConfigStore _store;
  final TuyaBulbClient Function(LightDeviceConfig config) _clientFactory;
  final Duration debounceDuration;
  final DateTime Function() _now;

  LightDeviceConfig? _config;
  TuyaBulbClient? _client;
  LightState _state = const LightState();
  DefaultTurnOnConfig _defaultTurnOn = const DefaultTurnOnConfig();
  List<CustomScene> _customScenes = const [];

  Timer? _debounceTimer;
  Future<void> Function()? _pendingAction;
  bool _disposed = false;
  int _configGeneration = 0;
  int _refreshToken = 0;
  DateTime? _lastAutoScanFailedAt;
  Future<String?>? _inFlightDiscovery;

  /// True once the bulb has been observed [ConnectionStatus.offline] in the
  /// current session. Used to detect physical wall-switch power recovery
  /// (`offline -> connected` with `isOn == true`) without overwriting an
  /// already-on bulb at app startup.
  bool _sawBulbOffline = false;

  /// Consecutive *quiet* background refresh misses while already connected.
  /// Tolerated up to [_quietFailureTolerance] before demoting to offline, so a
  /// transient cold-socket/power-save miss can't flap the UI (Phase 4.1
  /// hotfix). Reset on any successful exchange or config change.
  int _consecutiveQuietFailures = 0;
  static const int _quietFailureTolerance = 3;

  LightController({
    SecureConfigStore? store,
    TuyaBulbClient Function(LightDeviceConfig config)? clientFactory,
    this.debounceDuration = const Duration(milliseconds: 110),
    DateTime Function()? now,
  })  : _store = store ?? SecureConfigStore(),
        _clientFactory =
            clientFactory ?? ((cfg) => LiveTuyaBulbClient(config: cfg)),
        _now = now ?? DateTime.now;

  LightState get state => _state;
  LightDeviceConfig? get config => _config;
  DefaultTurnOnConfig get defaultTurnOn => _defaultTurnOn;
  List<CustomScene> get customScenes => List.unmodifiable(_customScenes);
  bool get hasConfig => _config != null && _config!.localKey.isNotEmpty;

  /// Live protocol diagnostics (retcode, DP map, failure kind) when the active
  /// transport supports them; null for test doubles that don't opt in.
  TuyaClientDiagnostics? get clientDiagnostics {
    final c = _client;
    // Explicit cast: Dart does not promote across unrelated interface types.
    return c is TuyaClientDiagnostics ? c as TuyaClientDiagnostics : null;
  }

  /// True when the last exchange failed because the device rejected our local
  /// key (wrong-key message instead of generic offline).
  bool get lastFailureIsAuthKey =>
      clientDiagnostics?.lastFailure == TuyaFailureKind.authFailed;

  /// Loads saved encrypted config & preferences and connects immediately if configured.
  Future<void> initialize({bool waitForInitialConnect = true}) async {
    final saved = await _store.loadConfig();
    final coolUnlocked = await _store.loadCoolDaylightUnlocked();
    _defaultTurnOn = await _store.loadDefaultTurnOnConfig();
    _customScenes = List.unmodifiable(await _store.loadCustomScenes());

    _state = _state.copyWith(unlockCoolDaylight: coolUnlocked);
    unawaited(IosPlatformBridge.syncCustomScenes(_customScenes));
    unawaited(IosPlatformBridge.syncDeviceConfig(saved));

    if (saved == null) {
      _notify();
      return;
    }

    if (waitForInitialConnect) {
      await applyDeviceConfig(saved, persistToStore: false);
      return;
    }

    _config = saved;
    _client = _clientFactory(saved);
    _state = _state.copyWith(
      activeIp: saved.ip,
      connectionStatus: ConnectionStatus.connecting,
      clearStatusMessage: true,
    );
    _notify();
    unawaited(refreshStatus(allowDiscoveryFallback: true));
  }

  /// Saves a newly imported or edited device config and initiates connection.
  Future<void> applyDeviceConfig(
    LightDeviceConfig newConfig, {
    bool persistToStore = true,
  }) async {
    _configGeneration++;
    _lastAutoScanFailedAt = null;
    _consecutiveQuietFailures = 0;
    _sawBulbOffline = false;
    // A pending debounced send targets the old device; drop it so we never
    // fire a command at the previous config mid-switch.
    _cancelPendingDebouncedSend();
    if (persistToStore) {
      await _store.saveConfig(newConfig);
    }
    _config = newConfig;
    if (_client == null) {
      _client = _clientFactory(newConfig);
    } else {
      _client!.updateConfig(newConfig);
    }

    _state = _state.copyWith(
      activeIp: newConfig.ip,
      connectionStatus: ConnectionStatus.connecting,
      clearStatusMessage: true,
      clearLastScanResult: true,
    );
    _notify();
    unawaited(IosPlatformBridge.syncDeviceConfig(newConfig));

    await refreshStatus(allowDiscoveryFallback: true, force: true);
  }

  Future<void> clearDeviceConfig() async {
    _configGeneration++;
    _refreshToken++;
    _lastAutoScanFailedAt = null;
    _sawBulbOffline = false;
    _debounceTimer?.cancel();
    _pendingAction = null;
    await _client?.dispose();
    _client = null;
    _config = null;
    await _store.clearConfig();
    unawaited(IosPlatformBridge.syncDeviceConfig(null));
    _state = const LightState();
    _notify();
  }

  /// Probes LAN for a candidate device config (e.g., from Setup screen)
  /// without altering the active controller state.
  Future<String?> scanLanForIp(LightDeviceConfig candidateConfig) async {
    final probe = _clientFactory(candidateConfig);
    try {
      return await probe.discoverDeviceIp(scanSeconds: 5);
    } finally {
      await probe.dispose();
    }
  }

  /// Polls live DPS from the bulb; runs zero-touch LAN IP relocation if saved IP times out.
  Future<void> refreshStatus({
    bool allowDiscoveryFallback = true,
    bool quiet = false,
    bool force = false,
  }) async {
    final client = _client;
    if (client == null || _disposed) return;
    if (!force &&
        (_state.connectionStatus == ConnectionStatus.scanning ||
            _state.connectionStatus == ConnectionStatus.connecting) &&
        _refreshToken > 0 &&
        quiet) {
      return;
    }

    final gen = _configGeneration;
    final token = ++_refreshToken;
    _lastAutoScanFailedAt = null;

    if (!quiet || _state.connectionStatus != ConnectionStatus.connected) {
      _state = _state.copyWith(
        connectionStatus: ConnectionStatus.connecting,
        clearStatusMessage: true,
      );
      _notify();
    }

    var snapshot = await client.queryStatus();
    if (_disposed || gen != _configGeneration || token != _refreshToken) return;

    if (snapshot == null && allowDiscoveryFallback) {
      final name = _config?.name ?? 'device';
      _state = _state.copyWith(
        connectionStatus: ConnectionStatus.scanning,
        statusMessage: 'Searching LAN for $name…',
      );
      _notify();

      final discoveredIp = await _coalescedDiscover(client, scanSeconds: 5);
      if (_disposed || gen != _configGeneration || token != _refreshToken) {
        return;
      }
      _state = _state.copyWith(
        lastScanResult: _describeScanResult(discoveredIp),
      );
      if (discoveredIp != null && discoveredIp.isNotEmpty) {
        if (discoveredIp != client.config.ip) {
          final updated = client.config.copyWith(ip: discoveredIp);
          _config = updated;
          client.updateConfig(updated);
          await _store.saveConfig(updated);
          unawaited(
            IosPlatformBridge.syncDeviceConfig(
              updated,
              bulbType: _state.bulbType,
            ),
          );
          _state = _state.copyWith(activeIp: discoveredIp);
          _notify();
        }
        snapshot = await client.queryStatus();
      }
    }

    if (_disposed || gen != _configGeneration || token != _refreshToken) return;
    if (snapshot != null) {
      final recoveredFromOffline = _sawBulbOffline;
      _sawBulbOffline = false;
      _reconcileSnapshot(snapshot);
      if (recoveredFromOffline &&
          snapshot.isOn == true &&
          _defaultTurnOn.isActiveAt(_now())) {
        await applyDefaultTurnOn();
      }
    } else {
      if (quiet &&
          _state.connectionStatus == ConnectionStatus.connected &&
          ++_consecutiveQuietFailures < _quietFailureTolerance) {
        // Transient background miss (cold socket, bulb in power-save, device
        // just resumed…): stay connected — the bulb still answers control
        // commands — instead of flapping the UI to offline and back. Demote
        // only after sustained misses (~3 consecutive ticks).
        return;
      }
      _consecutiveQuietFailures = 0;
      _sawBulbOffline = true;
      _state = _state.copyWith(
        connectionStatus: ConnectionStatus.offline,
        statusMessage: lastFailureIsAuthKey
            ? 'Wrong local key for ${client.config.ip} — check Setup'
            : 'No response on LAN (${client.config.ip})',
      );
      _notify();
    }
  }

  /// Formats a discovery result for the Diagnostics panel.
  static String _describeScanResult(String? discoveredIp) {
    if (discoveredIp != null && discoveredIp.isNotEmpty) {
      return 'Found device at $discoveredIp';
    }
    return 'No devices answered the LAN scan';
  }

  Future<String?> _coalescedDiscover(
    TuyaBulbClient client, {
    required int scanSeconds,
  }) {
    final active = _inFlightDiscovery;
    if (active != null) return active;
    final future = client.discoverDeviceIp(scanSeconds: scanSeconds);
    _inFlightDiscovery = future;
    future.whenComplete(() {
      if (identical(_inFlightDiscovery, future)) {
        _inFlightDiscovery = null;
      }
    });
    return future;
  }

  void _reconcileSnapshot(BulbDpsSnapshot snap) {
    _consecutiveQuietFailures = 0;
    final nextMode = snap.mode == 'colour' ? LightMode.colour : LightMode.white;
    Color nextBaseColor = _state.baseColor;
    if (snap.rgb != null && snap.rgb!.length == 3) {
      final rawColor = Color.fromARGB(
        255,
        snap.rgb![0].clamp(0, 255),
        snap.rgb![1].clamp(0, 255),
        snap.rgb![2].clamp(0, 255),
      );
      final hsv = HSVColor.fromColor(rawColor);
      if (hsv.saturation > 0.01 || hsv.value > 0.01) {
        nextBaseColor = hsv.withValue(1.0).toColor();
      }
    }

    _state = _state.copyWith(
      isOn: snap.isOn ?? _state.isOn,
      mode: snap.mode != null ? nextMode : _state.mode,
      brightness: snap.brightnessPercent ?? _state.brightness,
      cctPercent: snap.cctPercent ?? _state.cctPercent,
      baseColor: nextBaseColor,
      bulbType: snap.bulbType ?? _state.bulbType,
      connectionStatus: ConnectionStatus.connected,
      activeIp: _config?.ip ?? _state.activeIp,
      clearStatusMessage: true,
    );
    if (snap.bulbType != null && _config != null) {
      unawaited(
        IosPlatformBridge.syncDeviceConfig(_config, bulbType: snap.bulbType),
      );
    }
    _notify();
  }

  /// Saves the default turn-on profile applied on physical wall-switch power recovery.
  Future<void> updateDefaultTurnOn(DefaultTurnOnConfig next) async {
    _defaultTurnOn = next;
    await _store.saveDefaultTurnOnConfig(next);
    _notify();
  }

  /// Applies [defaultTurnOn] immediately to the connected light.
  Future<void> applyDefaultTurnOn() => _applyLightProfile(
        mode: _defaultTurnOn.mode,
        brightness: _defaultTurnOn.brightness,
        cctPercent: _defaultTurnOn.cctPercent,
        isCandleAssist: _defaultTurnOn.isCandleAssist,
        color: _defaultTurnOn.color,
        activePresetId: _defaultTurnOn.presetId,
      );

  /// Saves the current light state as a named [CustomScene].
  Future<CustomScene> saveCurrentAsScene(String name) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Scene name cannot be empty');
    }
    final id = _uniqueSceneId(cleanName);
    final scene = CustomScene.fromLightState(
      id: id,
      name: cleanName,
      state: _state,
    );
    _customScenes = List.unmodifiable([..._customScenes, scene]);
    _state = _state.copyWith(activePresetId: scene.statePresetId);
    await _store.saveCustomScenes(_customScenes);
    unawaited(IosPlatformBridge.syncCustomScenes(_customScenes));
    _notify();
    return scene;
  }

  /// Removes a saved [CustomScene] by [id].
  Future<void> deleteCustomScene(String id) async {
    final next = _customScenes.where((s) => s.id != id).toList(growable: false);
    if (next.length == _customScenes.length) return;
    _customScenes = List.unmodifiable(next);
    if (_state.activePresetId == 'scene:$id') {
      _state = _state.copyWith(clearActivePreset: true);
    }
    await _store.saveCustomScenes(_customScenes);
    unawaited(IosPlatformBridge.syncCustomScenes(_customScenes));
    _notify();
  }

  /// Powers on the light and applies a saved [CustomScene].
  Future<void> applyCustomScene(CustomScene scene) => _applyLightProfile(
        mode: scene.mode,
        brightness: scene.brightness,
        cctPercent: scene.cctPercent,
        isCandleAssist: scene.isCandleAssist,
        color: scene.color,
        activePresetId: scene.statePresetId,
      );

  /// Executes an iOS Home Screen Quick Action identifier.
  Future<void> handleQuickAction(String actionId) async {
    if (!hasConfig) return;
    if (actionId == 'toggle_power') {
      await togglePower();
      return;
    }
    if (actionId == 'warm_glow') {
      await applyWhitePreset(LightPresets.whites[2]);
      return;
    }
    if (actionId == 'candle_amber') {
      await applyWhitePreset(LightPresets.whites[1]);
      return;
    }
    if (actionId == 'nightlight') {
      updateBrightness(15, isFinal: true);
      return;
    }
    if (actionId.startsWith('scene:')) {
      final sceneId = actionId.substring('scene:'.length);
      for (final scene in _customScenes) {
        if (scene.id == sceneId) {
          await applyCustomScene(scene);
          return;
        }
      }
    }
  }

  String _uniqueSceneId(String name) {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final base = slug.isEmpty ? 'scene' : slug;
    final existingIds = _customScenes.map((s) => s.id).toSet();
    if (!existingIds.contains(base)) return base;
    var suffix = 2;
    while (existingIds.contains('${base}_$suffix')) {
      suffix++;
    }
    return '${base}_$suffix';
  }

  Future<void> _applyLightProfile({
    required LightMode mode,
    required int brightness,
    required int cctPercent,
    required bool isCandleAssist,
    required Color color,
    String? activePresetId,
  }) async {
    _cancelPendingDebouncedSend();
    final clampedBrightness = brightness.clamp(1, 100);
    final clampedCct = cctPercent.clamp(0, 100);
    if (isCandleAssist || mode == LightMode.colour) {
      final base = HSVColor.fromColor(color).withValue(1.0).toColor();
      _state = _state.copyWith(
        isOn: true,
        mode: mode,
        isCandleAssist: isCandleAssist,
        brightness: clampedBrightness,
        baseColor: base,
        activePresetId: activePresetId,
        clearActivePreset: activePresetId == null,
      );
      _notify();

      final scaled =
          LightColorMath.scaleColorByBrightness(base, clampedBrightness);
      await _dispatchWithAutoRecovery(
        (client) => client.setColor(
          r: (scaled.r * 255).round(),
          g: (scaled.g * 255).round(),
          b: (scaled.b * 255).round(),
          ensureOn: true,
        ),
      );
      return;
    }

    final shouldUnlock = clampedCct > LightPresets.defaultMaxWarmthPercent
        ? true
        : _state.unlockCoolDaylight;
    _state = _state.copyWith(
      isOn: true,
      mode: LightMode.white,
      isCandleAssist: false,
      brightness: clampedBrightness,
      cctPercent: clampedCct,
      activePresetId: activePresetId,
      clearActivePreset: activePresetId == null,
      unlockCoolDaylight: shouldUnlock,
    );
    _notify();

    await _dispatchWithAutoRecovery(
      (client) => client.setWhite(
        brightnessPercent: clampedBrightness,
        cctPercent: clampedCct,
        ensureOn: true,
      ),
    );
  }

  /// Instant optimistic master power toggle.
  Future<void> togglePower() async {
    await setPower(!_state.isOn);
  }

  Future<void> setPower(bool on) async {
    _cancelPendingDebouncedSend();
    _state = _state.copyWith(isOn: on);
    _notify();
    await _dispatchWithAutoRecovery((client) => client.setPower(on));
  }

  void setTabMode(LightMode mode) {
    if (_state.mode == mode && !_state.isCandleAssist) return;
    if (mode == LightMode.white) {
      _state = _state.copyWith(
        mode: LightMode.white,
        isCandleAssist: false,
      );
    } else {
      _state = _state.copyWith(
        mode: LightMode.colour,
        isCandleAssist: false,
      );
    }
    _notify();
  }

  /// One-touch White preset: powers on automatically and applies CCT or Candle Amber.
  Future<void> applyWhitePreset(WhitePreset preset) async {
    _cancelPendingDebouncedSend();
    if (preset.isRgbAssist && preset.rgbAssist != null) {
      final base = HSVColor.fromColor(preset.rgbAssist!).withValue(1.0).toColor();
      _state = _state.copyWith(
        isOn: true,
        mode: LightMode.white,
        isCandleAssist: true,
        baseColor: base,
        activePresetId: preset.id,
      );
      _notify();

      final scaled = LightColorMath.scaleColorByBrightness(base, _state.brightness);
      await _dispatchWithAutoRecovery(
        (client) => client.setColor(
          r: (scaled.r * 255).round(),
          g: (scaled.g * 255).round(),
          b: (scaled.b * 255).round(),
          ensureOn: true,
        ),
      );
      return;
    }

    final cct = preset.cctPercent ?? 0;
    final shouldUnlock = cct > LightPresets.defaultMaxWarmthPercent
        ? true
        : _state.unlockCoolDaylight;
    _state = _state.copyWith(
      isOn: true,
      mode: LightMode.white,
      isCandleAssist: false,
      cctPercent: cct,
      activePresetId: preset.id,
      unlockCoolDaylight: shouldUnlock,
    );
    _notify();

    await _dispatchWithAutoRecovery(
      (client) => client.setWhite(
        brightnessPercent: _state.brightness,
        cctPercent: cct,
        ensureOn: true,
      ),
    );
  }

  /// One-touch Night-Safe RGB preset: powers on automatically and applies RGB color.
  Future<void> applyRgbPreset(RgbPreset preset) async {
    _cancelPendingDebouncedSend();
    final base = HSVColor.fromColor(preset.color).withValue(1.0).toColor();
    _state = _state.copyWith(
      isOn: true,
      mode: LightMode.colour,
      isCandleAssist: false,
      baseColor: base,
      activePresetId: preset.id,
    );
    _notify();

    final scaled = LightColorMath.scaleColorByBrightness(base, _state.brightness);
    await _dispatchWithAutoRecovery(
      (client) => client.setColor(
        r: (scaled.r * 255).round(),
        g: (scaled.g * 255).round(),
        b: (scaled.b * 255).round(),
        ensureOn: true,
      ),
    );
  }

  /// Updates master brightness with 110ms debounce during drags + guaranteed final flush.
  void updateBrightness(int percent, {bool isFinal = false}) {
    final clamped = percent.clamp(1, 100);
    _state = _state.copyWith(
      isOn: true,
      brightness: clamped,
    );
    _notify();

    _scheduleDebouncedSend(
      isFinal: isFinal,
      action: () => _sendCurrentLightState(),
    );
  }

  /// Updates white CCT warmth with 110ms debounce during drags + guaranteed final flush.
  void updateWarmth(int cctPercent, {bool isFinal = false}) {
    final maxAllowed = _state.unlockCoolDaylight
        ? 100
        : LightPresets.defaultMaxWarmthPercent;
    final clamped = cctPercent.clamp(0, maxAllowed);

    String? matchingPresetId;
    for (final p in LightPresets.whites) {
      if (!p.isRgbAssist && p.cctPercent == clamped) {
        matchingPresetId = p.id;
        break;
      }
    }

    _state = _state.copyWith(
      isOn: true,
      mode: LightMode.white,
      isCandleAssist: false,
      cctPercent: clamped,
      activePresetId: matchingPresetId,
      clearActivePreset: matchingPresetId == null,
    );
    _notify();

    _scheduleDebouncedSend(
      isFinal: isFinal,
      action: () => _dispatchWithAutoRecovery(
        (client) => client.setWhite(
          brightnessPercent: _state.brightness,
          cctPercent: clamped,
          ensureOn: true,
        ),
      ),
    );
  }

  /// Updates manual RGB/HSV color from Spectrum Pad, Hex input, or H/S/RGB sliders.
  void updateManualColor(Color color, {bool isFinal = false}) {
    final hsv = HSVColor.fromColor(color);
    final base = hsv.withValue(1.0).toColor();

    _state = _state.copyWith(
      isOn: true,
      mode: LightMode.colour,
      isCandleAssist: false,
      baseColor: base,
      clearActivePreset: true,
    );
    _notify();

    _scheduleDebouncedSend(
      isFinal: isFinal,
      action: () {
        final scaled =
            LightColorMath.scaleColorByBrightness(base, _state.brightness);
        return _dispatchWithAutoRecovery(
          (client) => client.setColor(
            r: (scaled.r * 255).round(),
            g: (scaled.g * 255).round(),
            b: (scaled.b * 255).round(),
            ensureOn: true,
          ),
        );
      },
    );
  }

  Future<void> setCoolDaylightUnlocked(bool unlocked) async {
    await _store.saveCoolDaylightUnlocked(unlocked);
    var nextCct = _state.cctPercent;
    if (!unlocked && nextCct > LightPresets.defaultMaxWarmthPercent) {
      nextCct = LightPresets.defaultMaxWarmthPercent;
      _state = _state.copyWith(
        unlockCoolDaylight: false,
        cctPercent: nextCct,
        clearActivePreset: true,
      );
      _notify();
      if (_state.mode == LightMode.white && !_state.isCandleAssist && _state.isOn) {
        await _dispatchWithAutoRecovery(
          (client) => client.setWhite(
            brightnessPercent: _state.brightness,
            cctPercent: nextCct,
            ensureOn: true,
          ),
        );
      }
      return;
    }

    _state = _state.copyWith(unlockCoolDaylight: unlocked);
    _notify();
  }

  Future<void> _sendCurrentLightState() {
    if (_state.mode == LightMode.colour || _state.isCandleAssist) {
      final scaled = LightColorMath.scaleColorByBrightness(
        _state.baseColor,
        _state.brightness,
      );
      return _dispatchWithAutoRecovery(
        (client) => client.setColor(
          r: (scaled.r * 255).round(),
          g: (scaled.g * 255).round(),
          b: (scaled.b * 255).round(),
          ensureOn: true,
        ),
      );
    }

    return _dispatchWithAutoRecovery(
      (client) => client.setWhite(
        brightnessPercent: _state.brightness,
        cctPercent: _state.cctPercent,
        ensureOn: true,
      ),
    );
  }

  void _scheduleDebouncedSend({
    required bool isFinal,
    required Future<void> Function() action,
  }) {
    _pendingAction = action;
    if (isFinal) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      final toRun = _pendingAction;
      _pendingAction = null;
      if (toRun != null) {
        unawaited(toRun());
      }
      return;
    }

    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      final toRun = _pendingAction;
      _pendingAction = null;
      if (toRun != null) {
        unawaited(toRun());
      }
    });
  }

  void _cancelPendingDebouncedSend() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingAction = null;
  }

  Future<void> _dispatchWithAutoRecovery(
    Future<bool> Function(TuyaBulbClient client) command,
  ) async {
    final client = _client;
    if (client == null || _disposed) return;
    final gen = _configGeneration;

    var ok = await command(client);
    if (_disposed || gen != _configGeneration) return;
    if (ok) {
      _lastAutoScanFailedAt = null;
      _consecutiveQuietFailures = 0;
      _sawBulbOffline = false;
      if (_state.connectionStatus != ConnectionStatus.connected) {
        _state = _state.copyWith(
          connectionStatus: ConnectionStatus.connected,
          clearStatusMessage: true,
        );
        _notify();
      }
      return;
    }

    // Avoid spamming repeated full-subnet scans if a recovery scan just failed
    // moments ago (e.g. bulb switched off at wall). Manual refresh bypasses this.
    final lastFail = _lastAutoScanFailedAt;
    if (lastFail != null &&
        DateTime.now().difference(lastFail) < const Duration(seconds: 5)) {
      _sawBulbOffline = true;
      _state = _state.copyWith(
        connectionStatus: ConnectionStatus.offline,
        statusMessage: 'Offline · Tap to retry',
      );
      _notify();
      return;
    }

    // Attempt zero-touch IP relocation once if command timed out on saved IP.
    _state = _state.copyWith(
      connectionStatus: ConnectionStatus.scanning,
      statusMessage: 'Relocating on LAN…',
    );
    _notify();

    final discoveredIp = await _coalescedDiscover(client, scanSeconds: 4);
    if (_disposed || gen != _configGeneration) return;
    _state = _state.copyWith(
      lastScanResult: _describeScanResult(discoveredIp),
    );
    if (discoveredIp != null && discoveredIp.isNotEmpty) {
      if (discoveredIp != client.config.ip) {
        final updated = client.config.copyWith(ip: discoveredIp);
        _config = updated;
        client.updateConfig(updated);
        await _store.saveConfig(updated);
        _state = _state.copyWith(activeIp: discoveredIp);
        _notify();
      }
      ok = await command(client);
    }

    if (_disposed || gen != _configGeneration) return;
    if (ok) {
      _lastAutoScanFailedAt = null;
      _consecutiveQuietFailures = 0;
      _sawBulbOffline = false;
      _state = _state.copyWith(
        connectionStatus: ConnectionStatus.connected,
        clearStatusMessage: true,
      );
    } else {
      _lastAutoScanFailedAt = DateTime.now();
      _sawBulbOffline = true;
      _state = _state.copyWith(
        connectionStatus: ConnectionStatus.offline,
        statusMessage: lastFailureIsAuthKey
            ? 'Wrong local key · Open Setup'
            : 'Offline · Tap to retry',
      );
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    unawaited(_client?.dispose());
    super.dispose();
  }
}
