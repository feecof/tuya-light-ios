import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import '../models/light_presets.dart';
import 'light_controller.dart';

/// Manages the compact Windows desktop window (`400x700`), minimize-to-tray
/// behavior, and quick tray click power toggle + context menu.
class DesktopTrayService with WindowListener, TrayListener {
  final LightController controller;
  bool _initialized = false;
  bool _isWindowVisible = true;
  bool _isDisposing = false;

  DesktopTrayService({required this.controller});

  static bool get isSupported => !kIsWeb && Platform.isWindows;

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
      await windowManager.focus();
    });

    windowManager.addListener(this);
    trayManager.addListener(this);
    controller.addListener(_onLightStateChanged);

    await _initTray();
  }

  Future<void> _initTray() async {
    try {
      await trayManager.setIcon('assets/tray_icon.ico');
    } catch (_) {
      // Fall back silently if asset is missing in a test harness.
    }
    await _refreshTrayMetadata();
  }

  Future<void> _refreshTrayMetadata() async {
    if (!_initialized || _isDisposing) return;
    final s = controller.state;
    final powerLabel = s.isOn ? 'ON · ${s.brightness}%' : 'OFF';
    await trayManager.setToolTip('Room Light ($powerLabel) — Click to toggle');

    final menu = Menu(
      items: [
        MenuItem(
          key: 'toggle_power',
          label: s.isOn ? 'Turn Off' : 'Turn On',
        ),
        MenuItem(
          key: 'show_hide',
          label: _isWindowVisible ? 'Hide Window' : 'Show Window',
        ),
        MenuItem.separator(),
        MenuItem(key: 'preset_warm_glow', label: 'Warm Glow (3000K)'),
        MenuItem(key: 'preset_candle', label: 'Candle Amber (2000K)'),
        MenuItem(key: 'preset_ember', label: 'Ember RGB'),
        MenuItem.separator(),
        MenuItem(key: 'exit_app', label: 'Quit'),
      ],
    );
    await trayManager.setContextMenu(menu);
  }

  void _onLightStateChanged() {
    unawaited(_refreshTrayMetadata());
  }

  Future<void> showWindow() async {
    if (!isSupported) return;
    _isWindowVisible = true;
    await windowManager.show();
    await windowManager.focus();
    await _refreshTrayMetadata();
  }

  Future<void> hideToTray() async {
    if (!isSupported) return;
    _isWindowVisible = false;
    await windowManager.hide();
    await _refreshTrayMetadata();
  }

  Future<void> toggleWindowVisibility() async {
    if (_isWindowVisible) {
      await hideToTray();
    } else {
      await showWindow();
    }
  }

  // Close button minimizes to tray instead of killing the utility.
  @override
  void onWindowClose() {
    unawaited(hideToTray());
  }

  @override
  void onWindowMinimize() {
    unawaited(hideToTray());
  }

  // Left-click tray icon toggles the batten power immediately.
  @override
  void onTrayIconMouseDown() {
    unawaited(controller.togglePower());
  }

  @override
  void onTrayIconRightMouseDown() {
    // Win32 TrackPopupMenu requires SetForegroundWindow(hWnd) before opening,
    // otherwise clicking outside the menu fails to dismiss it.
    // ignore: deprecated_member_use
    unawaited(trayManager.popUpContextMenu(bringAppToFront: true));
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'toggle_power':
        unawaited(controller.togglePower());
      case 'show_hide':
        unawaited(toggleWindowVisibility());
      case 'preset_warm_glow':
        unawaited(controller.applyWhitePreset(LightPresets.whites[2]));
      case 'preset_candle':
        unawaited(controller.applyWhitePreset(LightPresets.whites[1]));
      case 'preset_ember':
        unawaited(controller.applyRgbPreset(LightPresets.nightSafeColors[0]));
      case 'exit_app':
        _isDisposing = true;
        Timer.run(() async {
          await dispose();
          await windowManager.setPreventClose(false);
          await windowManager.destroy();
          exit(0);
        });
    }
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    _isDisposing = true;
    controller.removeListener(_onLightStateChanged);
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    await trayManager.destroy();
    _initialized = false;
  }
}
