import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import '../models/light_presets.dart';
import '../models/light_state.dart';
import 'light_controller.dart';

/// Declarative item specification for the native tray right-click menu.
class TrayMenuSpecItem {
  const TrayMenuSpecItem._({
    required this.type,
    this.id = '',
    this.label = '',
    this.enabled = true,
    this.checked = false,
    this.items = const <TrayMenuSpecItem>[],
  });

  const TrayMenuSpecItem.normal({
    required String id,
    required String label,
    bool enabled = true,
    bool checked = false,
  }) : this._(
          type: 'normal',
          id: id,
          label: label,
          enabled: enabled,
          checked: checked,
        );

  const TrayMenuSpecItem.separator() : this._(type: 'separator');

  const TrayMenuSpecItem.submenu({
    required String label,
    bool enabled = true,
    required List<TrayMenuSpecItem> items,
  }) : this._(
          type: 'submenu',
          label: label,
          enabled: enabled,
          items: items,
        );

  final String type;
  final String id;
  final String label;
  final bool enabled;
  final bool checked;
  final List<TrayMenuSpecItem> items;

  Map<String, Object?> toMap() => <String, Object?>{
        'type': type,
        'id': id,
        'label': label,
        'enabled': enabled,
        'checked': checked,
        if (items.isNotEmpty)
          'items': items.map((item) => item.toMap()).toList(growable: false),
      };
}

const String kTrayIconOnAsset = 'assets/tray_icon.ico';
const String kTrayIconOffAsset = 'assets/tray_icon_off.ico';

/// Chooses the lit or unlit tray icon asset based on live light state.
@visibleForTesting
String selectTrayIconAsset(LightController controller) {
  if (!controller.hasConfig) return kTrayIconOffAsset;
  final s = controller.state;
  if (!s.isOn || s.connectionStatus == ConnectionStatus.offline) {
    return kTrayIconOffAsset;
  }
  return kTrayIconOnAsset;
}

/// Formats the tray tooltip (capped cleanly inside Win32's 127-char limit).
@visibleForTesting
String formatTrayTooltip(LightController controller) {
  final name = controller.config?.name ?? 'Room';
  final String text;
  if (!controller.hasConfig) {
    text = '$name · Setup';
  } else {
    final s = controller.state;
    switch (s.connectionStatus) {
      case ConnectionStatus.connecting:
        text = '$name · Connecting…';
      case ConnectionStatus.scanning:
        text = '$name · Relocating on LAN…';
      case ConnectionStatus.offline:
        text = controller.lastFailureIsAuthKey
            ? '$name · Wrong local key'
            : '$name · Offline';
      case ConnectionStatus.disconnected:
        text = '$name · Disconnected';
      case ConnectionStatus.connected:
        if (!s.isOn) {
          text = '$name · Standby';
        } else {
          final detail = s.mode == LightMode.colour
              ? s.hexCode
              : (s.isCandleAssist ? 'Candle Amber' : '${s.activeKelvin}K');
          text = '$name · On (${s.brightness}% · $detail)';
        }
    }
  }
  return text.length <= 127 ? text : '${text.substring(0, 126)}…';
}

/// Builds the tray right-click menu with live state, quick scenes, brightness,
/// minimize-to-tray / show-window, and quit.
@visibleForTesting
List<TrayMenuSpecItem> buildTrayMenuSpec(
  LightController controller, {
  required bool windowHiddenOrMinimized,
}) {
  final ready = controller.hasConfig;
  final s = controller.state;
  final isOn = s.isOn;
  final brightness = s.brightness;

  bool isWhiteActive(WhitePreset p) {
    if (!ready || !isOn) return false;
    if (p.isRgbAssist) {
      return s.activePresetId == p.id ||
          (s.mode == LightMode.white && s.isCandleAssist);
    }
    return s.mode == LightMode.white &&
        !s.isCandleAssist &&
        (s.activePresetId == p.id ||
            (p.cctPercent != null && (s.cctPercent - p.cctPercent!).abs() <= 2));
  }

  bool isRgbActive(RgbPreset p) {
    if (!ready || !isOn) return false;
    return s.mode == LightMode.colour &&
        (s.activePresetId == p.id || s.hexCode == p.hexCode);
  }

  return <TrayMenuSpecItem>[
    TrayMenuSpecItem.normal(
      id: 'status',
      label: formatTrayTooltip(controller),
      enabled: false,
    ),
    const TrayMenuSpecItem.separator(),
    TrayMenuSpecItem.normal(
      id: 'toggle_power',
      label: isOn ? 'Turn Off' : 'Turn On',
      enabled: ready,
    ),
    TrayMenuSpecItem.submenu(
      label: ready ? 'Brightness ($brightness%)' : 'Brightness',
      enabled: ready,
      items: <TrayMenuSpecItem>[
        TrayMenuSpecItem.normal(
          id: 'brightness:100',
          label: '100% — Full',
          checked: ready && isOn && brightness >= 90,
        ),
        TrayMenuSpecItem.normal(
          id: 'brightness:75',
          label: '75% — Bright',
          checked: ready && isOn && brightness >= 63 && brightness < 90,
        ),
        TrayMenuSpecItem.normal(
          id: 'brightness:50',
          label: '50% — Comfort',
          checked: ready && isOn && brightness >= 38 && brightness < 63,
        ),
        TrayMenuSpecItem.normal(
          id: 'brightness:25',
          label: '25% — Relax',
          checked: ready && isOn && brightness >= 16 && brightness < 38,
        ),
        TrayMenuSpecItem.normal(
          id: 'brightness:10',
          label: '10% — Nightlight',
          checked: ready && isOn && brightness < 16,
        ),
      ],
    ),
    const TrayMenuSpecItem.separator(),
    TrayMenuSpecItem.normal(
      id: 'white:2',
      label: 'Warm Glow (3000K)',
      enabled: ready,
      checked: isWhiteActive(LightPresets.whites[2]),
    ),
    TrayMenuSpecItem.normal(
      id: 'white:4',
      label: 'Soft Linen (3900K)',
      enabled: ready,
      checked: isWhiteActive(LightPresets.whites[4]),
    ),
    TrayMenuSpecItem.normal(
      id: 'white:1',
      label: 'Candle Amber (2000K)',
      enabled: ready,
      checked: isWhiteActive(LightPresets.whites[1]),
    ),
    TrayMenuSpecItem.normal(
      id: 'rgb:0',
      label: 'Ember',
      enabled: ready,
      checked: isRgbActive(LightPresets.nightSafeColors[0]),
    ),
    TrayMenuSpecItem.normal(
      id: 'rgb:5',
      label: 'Deep Ocean',
      enabled: ready,
      checked: isRgbActive(LightPresets.nightSafeColors[5]),
    ),
    TrayMenuSpecItem.submenu(
      label: 'More Scenes',
      enabled: ready,
      items: <TrayMenuSpecItem>[
        TrayMenuSpecItem.normal(
          id: 'white:0',
          label: 'Max Warm (2700K)',
          checked: isWhiteActive(LightPresets.whites[0]),
        ),
        TrayMenuSpecItem.normal(
          id: 'white:3',
          label: 'Eggshell (3400K)',
          checked: isWhiteActive(LightPresets.whites[3]),
        ),
        TrayMenuSpecItem.normal(
          id: 'white:5',
          label: 'Neutral Task (4500K)',
          checked: isWhiteActive(LightPresets.whites[5]),
        ),
        const TrayMenuSpecItem.separator(),
        TrayMenuSpecItem.normal(
          id: 'rgb:1',
          label: 'Sunset Peach',
          checked: isRgbActive(LightPresets.nightSafeColors[1]),
        ),
        TrayMenuSpecItem.normal(
          id: 'rgb:2',
          label: 'Warm Gold',
          checked: isRgbActive(LightPresets.nightSafeColors[2]),
        ),
        TrayMenuSpecItem.normal(
          id: 'rgb:3',
          label: 'Dusty Rose',
          checked: isRgbActive(LightPresets.nightSafeColors[3]),
        ),
        TrayMenuSpecItem.normal(
          id: 'rgb:4',
          label: 'Soft Lavender',
          checked: isRgbActive(LightPresets.nightSafeColors[4]),
        ),
        TrayMenuSpecItem.normal(
          id: 'rgb:6',
          label: 'Sage Mist',
          checked: isRgbActive(LightPresets.nightSafeColors[6]),
        ),
      ],
    ),
    if (controller.customScenes.isNotEmpty)
      TrayMenuSpecItem.submenu(
        label: 'My Scenes',
        enabled: ready,
        items: <TrayMenuSpecItem>[
          for (final scene in controller.customScenes)
            TrayMenuSpecItem.normal(
              id: 'scene:${scene.id}',
              label: '${scene.name} (${scene.subtitle})',
              checked: ready && isOn && s.activePresetId == scene.statePresetId,
            ),
        ],
      ),
    if (ready &&
        (s.connectionStatus == ConnectionStatus.offline ||
            s.connectionStatus == ConnectionStatus.disconnected)) ...[
      const TrayMenuSpecItem.separator(),
      const TrayMenuSpecItem.normal(
        id: 'reconnect_lan',
        label: 'Reconnect / Scan LAN',
      ),
    ],
    const TrayMenuSpecItem.separator(),
    if (windowHiddenOrMinimized)
      const TrayMenuSpecItem.normal(
        id: 'show_window',
        label: 'Show Window',
      )
    else
      const TrayMenuSpecItem.normal(
        id: 'hide_window',
        label: 'Minimize to Tray',
      ),
    const TrayMenuSpecItem.normal(
      id: 'exit_app',
      label: 'Exit',
    ),
  ];
}

/// Exponential backoff tracker for desktop offline auto-recovery (Phase 4):
/// the first retry fires as soon as the background tick sees us offline
/// (gated by [base], 30 s), doubling per failed attempt up to [cap] (2 min).
/// Mirrors the controller's 5 s scan spam-cooldown idea, but for the slow
/// always-on desktop timer instead of user-initiated commands.
@visibleForTesting
class OfflineRetryBackoff {
  OfflineRetryBackoff({
    this.base = const Duration(seconds: 30),
    this.cap = const Duration(minutes: 2),
  });

  final Duration base;
  final Duration cap;

  int _failedAttempts = 0;
  DateTime? _lastRetryAt;

  int get failedAttempts => _failedAttempts;

  /// Delay to wait after [_failedAttempts] consecutive failures: 30 s, 60 s,
  /// then capped at 2 min.
  Duration get nextDelay {
    var ms = base.inMilliseconds;
    for (var i = 0; i < _failedAttempts; i++) {
      ms *= 2;
      if (ms >= cap.inMilliseconds) return cap;
    }
    return ms >= cap.inMilliseconds ? cap : Duration(milliseconds: ms);
  }

  bool shouldRetry(DateTime now) {
    final last = _lastRetryAt;
    if (last == null) return true;
    return now.difference(last) >= nextDelay;
  }

  void recordRetry(DateTime now) {
    _lastRetryAt = now;
    _failedAttempts++;
  }

  /// Clears the backoff once the link is healthy again.
  void reset() {
    _failedAttempts = 0;
    _lastRetryAt = null;
  }
}

/// Manages the compact Windows desktop window (`400x700`), minimize-to-tray
/// behavior, foreground focus restoration, and foreground-safe tray right-click
/// quick actions. No-op off Windows (iOS/macOS/Android/Web untouched).
class DesktopTrayService with WindowListener, TrayListener {
  static const MethodChannel _desktopChannel =
      MethodChannel('com.local.tuyalight/desktop');

  final LightController controller;
  bool _initialized = false;
  bool _isWindowVisible = true;
  bool _openingMenu = false;
  bool _isDisposing = false;
  String? _lastTooltip;
  String? _lastIconAsset;
  Timer? _backgroundSyncTimer;
  final OfflineRetryBackoff _offlineBackoff = OfflineRetryBackoff();
  final List<RawDatagramSocket> _bootUdpSockets = [];
  bool _startingBootListener = false;
  DateTime? _lastBootBeaconRefreshAt;

  DesktopTrayService({required this.controller});

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  Future<void> initialize() async {
    if (!isSupported || _initialized) return;
    _initialized = true;

    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);

    const windowOptions = WindowOptions(
      size: Size(400, 700),
      minimumSize: Size(360, 580),
      center: true,
      backgroundColor: Color(0xFF0B0C10),
      title: 'Room · Tuya Light',
    );

    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await _bringToFront();
      await windowManager.focus();
    });

    _desktopChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSystemResume' &&
          !_isDisposing &&
          controller.hasConfig) {
        unawaited(
          controller.refreshStatus(
            allowDiscoveryFallback: true,
            quiet: true,
          ),
        );
      }
    });

    windowManager.addListener(this);
    trayManager.addListener(this);
    controller.addListener(_onLightStateChanged);

    _backgroundSyncTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => handleBackgroundSyncTick(),
    );

    await _initTray();
  }

  Future<void> _initTray() async {
    await _refreshTrayMetadata();
  }

  Future<void> _refreshTrayMetadata() async {
    if (!_initialized || _isDisposing) return;
    final iconAsset = selectTrayIconAsset(controller);
    if (iconAsset != _lastIconAsset) {
      _lastIconAsset = iconAsset;
      try {
        await trayManager.setIcon(iconAsset);
      } catch (_) {
        // Fall back silently if asset is missing in a test harness.
      }
    }
    final tip = formatTrayTooltip(controller);
    if (tip != _lastTooltip) {
      _lastTooltip = tip;
      await trayManager.setToolTip(tip);
    }
  }

  void _onLightStateChanged() {
    final status = controller.state.connectionStatus;
    if (status == ConnectionStatus.connected) {
      _offlineBackoff.reset();
      _stopBootBeaconListener();
    } else if ((status == ConnectionStatus.offline ||
            status == ConnectionStatus.disconnected) &&
        controller.hasConfig &&
        controller.defaultTurnOn.enabled) {
      unawaited(_ensureBootBeaconListener());
    } else if (!controller.hasConfig || !controller.defaultTurnOn.enabled) {
      _stopBootBeaconListener();
    }
    unawaited(_refreshTrayMetadata());
  }

  /// Listens passively on Tuya's UDP broadcast ports (6666/6667) while the
  /// bulb is offline so a physical wall-switch power-on triggers an immediate
  /// refresh within ~1-3s instead of waiting for the next backoff tick.
  Future<void> _ensureBootBeaconListener() async {
    if (!isSupported ||
        !_initialized ||
        _isDisposing ||
        _startingBootListener ||
        _bootUdpSockets.isNotEmpty) {
      return;
    }
    _startingBootListener = true;
    try {
      for (final port in const [6666, 6667]) {
        if (_isDisposing ||
            controller.state.connectionStatus == ConnectionStatus.connected) {
          break;
        }
        try {
          final sock = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4,
            port,
            reuseAddress: true,
          );
          sock.broadcastEnabled = true;
          sock.listen(
            (event) {
              if (event != RawSocketEvent.read) return;
              final dg = sock.receive();
              if (dg == null || _isDisposing || !controller.hasConfig) return;
              final now = DateTime.now();
              final last = _lastBootBeaconRefreshAt;
              if (last != null &&
                  now.difference(last) < const Duration(seconds: 2)) {
                return;
              }
              _lastBootBeaconRefreshAt = now;
              // Release UDP ports immediately so discovery scan can use them.
              _stopBootBeaconListener();
              unawaited(
                controller.refreshStatus(
                  allowDiscoveryFallback: true,
                  quiet: true,
                ),
              );
            },
            onError: (_) {},
            cancelOnError: false,
          );
          _bootUdpSockets.add(sock);
        } catch (_) {
          // Port unavailable / firewall blocked: fall back silently to timer.
        }
      }
    } finally {
      _startingBootListener = false;
    }
  }

  void _stopBootBeaconListener() {
    for (final sock in _bootUdpSockets) {
      try {
        sock.close();
      } catch (_) {}
    }
    _bootUdpSockets.clear();
  }

  /// One tick of the 45 s background sync timer. Extracted (and visible for
  /// tests) so the connected-refresh and offline-recovery branches can be
  /// exercised without a real platform timer.
  ///
  /// Connected → quiet reconcile. Offline/disconnected → slow zero-touch retry
  /// (LAN discovery fallback allowed) gated by [OfflineRetryBackoff] so we
  /// never hammer a switched-off bulb with full-subnet scans.
  @visibleForTesting
  void handleBackgroundSyncTick() {
    if (_isDisposing || !controller.hasConfig) return;
    final status = controller.state.connectionStatus;
    if (status == ConnectionStatus.connected) {
      _offlineBackoff.reset();
      unawaited(
        controller.refreshStatus(
          allowDiscoveryFallback: false,
          quiet: true,
        ),
      );
      return;
    }
    if (status == ConnectionStatus.offline ||
        status == ConnectionStatus.disconnected) {
      final now = DateTime.now();
      if (_offlineBackoff.shouldRetry(now)) {
        _offlineBackoff.recordRetry(now);
        unawaited(
          controller.refreshStatus(
            allowDiscoveryFallback: true,
            quiet: true,
          ),
        );
      }
    }
  }

  Future<void> showWindow() async {
    if (!isSupported) return;
    _isWindowVisible = true;
    await _bringToFront();
    await windowManager.setSkipTaskbar(false);
    if (controller.hasConfig) {
      unawaited(
        controller.refreshStatus(
          allowDiscoveryFallback: true,
          quiet: true,
        ),
      );
    }
  }

  Future<void> hideToTray() async {
    if (!isSupported) return;
    _isWindowVisible = false;
    await windowManager.hide();
    await windowManager.setSkipTaskbar(true);
  }

  Future<void> toggleWindowVisibility() async {
    if (!isSupported) return;
    final visible = await windowManager.isVisible();
    final minimized = await windowManager.isMinimized();
    if (!_isWindowVisible || !visible || minimized) {
      await showWindow();
    } else {
      await hideToTray();
    }
  }

  Future<void> _bringToFront() async {
    try {
      await _desktopChannel.invokeMethod<void>('bringToFront');
    } catch (_) {
      // Fall back to window_manager if channel isn't bound yet.
      await windowManager.show();
      await windowManager.focus();
    }
  }

  Future<void> _openContextMenu() async {
    if (!isSupported || !_initialized || _openingMenu || _isDisposing) return;
    _openingMenu = true;
    try {
      final visible = await windowManager.isVisible();
      final minimized = await windowManager.isMinimized();
      final hiddenOrMinimized = !_isWindowVisible || !visible || minimized;

      final items = buildTrayMenuSpec(
        controller,
        windowHiddenOrMinimized: hiddenOrMinimized,
      );
      final selected = await _desktopChannel.invokeMethod<String>(
        'showPopupMenu',
        <String, Object?>{
          'items': items.map((e) => e.toMap()).toList(growable: false),
        },
      );
      if (selected != null && selected.isNotEmpty) {
        await handleMenuAction(selected);
      }
    } finally {
      _openingMenu = false;
    }
  }

  /// Executes a tray menu action selected from [buildTrayMenuSpec].
  @visibleForTesting
  Future<void> handleMenuAction(String id) async {
    if (id == 'toggle_power') {
      await controller.togglePower();
      return;
    }
    if (id == 'reconnect_lan') {
      await controller.refreshStatus(allowDiscoveryFallback: true);
      return;
    }
    if (id.startsWith('brightness:')) {
      final pct = int.tryParse(id.substring('brightness:'.length));
      if (pct != null) {
        controller.updateBrightness(pct, isFinal: true);
      }
      return;
    }
    if (id.startsWith('white:')) {
      final idx = int.tryParse(id.substring('white:'.length));
      if (idx != null && idx >= 0 && idx < LightPresets.whites.length) {
        await controller.applyWhitePreset(LightPresets.whites[idx]);
      }
      return;
    }
    if (id.startsWith('rgb:')) {
      final idx = int.tryParse(id.substring('rgb:'.length));
      if (idx != null &&
          idx >= 0 &&
          idx < LightPresets.nightSafeColors.length) {
        await controller.applyRgbPreset(LightPresets.nightSafeColors[idx]);
      }
      return;
    }
    if (id.startsWith('scene:')) {
      final sceneId = id.substring('scene:'.length);
      for (final scene in controller.customScenes) {
        if (scene.id == sceneId) {
          await controller.applyCustomScene(scene);
          return;
        }
      }
      return;
    }
    switch (id) {
      case 'show_window':
        await showWindow();
      case 'hide_window':
        await hideToTray();
      case 'exit_app':
        await exitApp();
    }
  }

  /// Cleans up tray icon, sockets, and exits cleanly.
  Future<void> exitApp() async {
    if (!isSupported || _isDisposing) return;
    _isDisposing = true;
    try {
      await dispose();
    } finally {
      controller.dispose();
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    }
  }

  // Close & Minimize buttons hide cleanly to tray without lingering taskbar entries.
  @override
  void onWindowClose() {
    // Guard: window_manager may still fire onWindowClose while we are tearing
    // down (destroy() path) — hide-to-tray during disposal is a reentrancy trap.
    if (_isDisposing) return;
    unawaited(hideToTray());
  }

  @override
  void onWindowMinimize() {
    unawaited(hideToTray());
  }

  @override
  void onWindowRestore() {
    _isWindowVisible = true;
    unawaited(windowManager.setSkipTaskbar(false));
  }

  // tray_manager 0.5.3 on Windows dispatches WM_LBUTTONUP as onTrayIconMouseDown
  // and WM_RBUTTONUP as onTrayIconRightMouseDown.
  // Direct left-click toggles light power immediately.
  @override
  void onTrayIconMouseDown() {
    if (!controller.hasConfig) {
      unawaited(showWindow());
      return;
    }
    unawaited(controller.togglePower());
  }

  // Right-click opens our native foreground-anchored dark popup menu.
  @override
  void onTrayIconRightMouseDown() {
    unawaited(_openContextMenu());
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    _isDisposing = true;
    _stopBootBeaconListener();
    _backgroundSyncTimer?.cancel();
    _backgroundSyncTimer = null;
    _desktopChannel.setMethodCallHandler(null);
    controller.removeListener(_onLightStateChanged);
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    await trayManager.destroy();
    _initialized = false;
  }
}
