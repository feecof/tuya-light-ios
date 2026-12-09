import 'dart:async';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;
import '../models/custom_scene.dart';
import '../models/light_device_config.dart';

/// Bridges device config, custom scenes, and Home Screen Quick Actions with
/// native iOS Swift code (`AppIntents` / Siri + `UIApplicationShortcutItem`).
/// No-op on non-iOS platforms.
class IosPlatformBridge {
  static const MethodChannel _channel = MethodChannel('com.local.tuyalight/ios');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Registers a handler for Quick Actions / Siri UI updates and fetches any
  /// pending cold-launch Quick Action.
  static Future<String?> initialize({
    required Future<void> Function(String actionId) onQuickAction,
  }) async {
    if (!isSupported) return null;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onQuickAction') {
        final actionId = call.arguments?.toString();
        if (actionId != null && actionId.isNotEmpty) {
          await onQuickAction(actionId);
        }
      }
    });
    try {
      return await _channel.invokeMethod<String>('consumePendingQuickAction');
    } catch (_) {
      return null;
    }
  }

  /// Mirrors the active bulb config + detected DP layout to iOS Keychain so
  /// background `AppIntents` (Hey Siri) can send LAN commands without launching
  /// the Flutter engine.
  static Future<void> syncDeviceConfig(
    LightDeviceConfig? config, {
    String? bulbType,
  }) async {
    if (!isSupported) return;
    try {
      if (config == null || config.localKey.isEmpty) {
        await _channel.invokeMethod<void>('clearDeviceConfig');
        return;
      }
      await _channel.invokeMethod<void>('syncDeviceConfig', <String, Object?>{
        ...config.toJson(),
        'bulb_type': ?bulbType,
      });
    } catch (_) {
      // Ignore in widget tests or when native bridge isn't registered.
    }
  }

  /// Syncs saved custom scenes to iOS `UserDefaults`, refreshes Home Screen
  /// Quick Actions, and informs `AppShortcuts` entity indexing.
  static Future<void> syncCustomScenes(List<CustomScene> scenes) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('syncCustomScenes', <String, Object?>{
        'scenes': scenes.map((s) => s.toJson()).toList(growable: false),
      });
    } catch (_) {}
  }

  static void dispose() {
    if (!isSupported) return;
    _channel.setMethodCallHandler(null);
  }
}
