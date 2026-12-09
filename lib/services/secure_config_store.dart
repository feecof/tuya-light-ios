import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/custom_scene.dart';
import '../models/default_turn_on_config.dart';
import '../models/light_device_config.dart';

/// Persists device credentials and local preferences in platform-encrypted storage.
class SecureConfigStore {
  static const String _configKey = 'tuya_room_device_config_v1';
  static const String _coolUnlockKey = 'tuya_unlock_cool_daylight_v1';
  static const String _defaultTurnOnKey = 'tuya_default_turn_on_v1';
  static const String _customScenesKey = 'tuya_custom_scenes_v1';

  final FlutterSecureStorage _storage;

  // Platform-neutral: flutter_secure_storage picks the right backend per
  // platform (Keychain on iOS/macOS, Keystore on Android, Credential Manager
  // on Windows). The explicit AndroidOptions() was dead weight.
  SecureConfigStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<LightDeviceConfig?> loadConfig() async {
    final raw = await _storage.read(key: _configKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final config = LightDeviceConfig.fromJson(map);
      if (config.localKey.isEmpty) return null;
      return config;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveConfig(LightDeviceConfig config) async {
    await _storage.write(
      key: _configKey,
      value: jsonEncode(config.toJson()),
    );
  }

  Future<void> clearConfig() async {
    await _storage.delete(key: _configKey);
  }

  Future<bool> loadCoolDaylightUnlocked() async {
    final raw = await _storage.read(key: _coolUnlockKey);
    return raw == 'true';
  }

  Future<void> saveCoolDaylightUnlocked(bool unlocked) async {
    await _storage.write(
      key: _coolUnlockKey,
      value: unlocked ? 'true' : 'false',
    );
  }

  Future<DefaultTurnOnConfig> loadDefaultTurnOnConfig() async {
    final raw = await _storage.read(key: _defaultTurnOnKey);
    if (raw == null || raw.trim().isEmpty) {
      return const DefaultTurnOnConfig();
    }
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return DefaultTurnOnConfig.fromJson(map);
    } catch (_) {
      return const DefaultTurnOnConfig();
    }
  }

  Future<void> saveDefaultTurnOnConfig(DefaultTurnOnConfig config) async {
    await _storage.write(
      key: _defaultTurnOnKey,
      value: jsonEncode(config.toJson()),
    );
  }

  Future<List<CustomScene>> loadCustomScenes() async {
    final raw = await _storage.read(key: _customScenesKey);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => CustomScene.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCustomScenes(List<CustomScene> scenes) async {
    await _storage.write(
      key: _customScenesKey,
      value: jsonEncode(
        scenes.map((s) => s.toJson()).toList(growable: false),
      ),
    );
  }
}
