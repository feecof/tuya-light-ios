import 'dart:convert';

/// Immutable configuration for the target Tuya WiFi smart light.
class LightDeviceConfig {
  static const String defaultDeviceName = 'Room';

  /// No device identity ships with the app. Users import their own
  /// `tuyadevices.json` or paste a local key; a missing device ID is fine —
  /// TCP-sweep discovery + local-key verification still find the bulb.
  static const String defaultDeviceId = '';
  static const String defaultIp = '';
  static const double defaultVersion = 3.5;

  /// A legacy hardcoded device ID from an early revision of this app. Kept
  /// only so configs saved by those versions don't get UDP gwId-matched
  /// against someone else's device.
  static const String legacyPlaceholderDeviceId = 'd7c4b8ba96d5622f0d1t1x';

  /// True when this config has no usable device identity (missing, or the
  /// legacy placeholder) — UDP gwId filtering must be skipped for these.
  bool get hasTrustedDeviceId =>
      deviceId.isNotEmpty && deviceId != legacyPlaceholderDeviceId;

  final String name;
  final String deviceId;
  final String ip;
  final String localKey;
  final double version;

  const LightDeviceConfig({
    this.name = defaultDeviceName,
    this.deviceId = defaultDeviceId,
    required this.ip,
    required this.localKey,
    this.version = defaultVersion,
  });

  LightDeviceConfig copyWith({
    String? name,
    String? deviceId,
    String? ip,
    String? localKey,
    double? version,
  }) {
    return LightDeviceConfig(
      name: name ?? this.name,
      deviceId: deviceId ?? this.deviceId,
      ip: ip ?? this.ip,
      localKey: localKey ?? this.localKey,
      version: version ?? this.version,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'id': deviceId,
        'ip': ip,
        'local_key': localKey,
        'version': version,
      };

  factory LightDeviceConfig.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['dev_id'] ?? json['device_id'] ?? '')
        .toString()
        .trim();
    final key = (json['local_key'] ?? json['key'] ?? '').toString().trim();
    final ip = (json['ip'] ?? '').toString().trim();
    final name = (json['name'] ?? defaultDeviceName).toString().trim();
    final rawVer = json['version'];
    final version = rawVer is num
        ? rawVer.toDouble()
        : double.tryParse(rawVer?.toString() ?? '') ?? defaultVersion;

    return LightDeviceConfig(
      name: name.isEmpty ? defaultDeviceName : name,
      deviceId: id,
      ip: ip,
      localKey: key,
      version: version,
    );
  }

  /// Parses `tuyadevices.json` content (either a root JSON array or
  /// `{"devices": [...]}`) or a raw 16-character local key string.
  static LightDeviceConfig parseImportInput(
    String rawInput, {
    String preferredDeviceId = defaultDeviceId,
    String fallbackIp = defaultIp,
    double fallbackVersion = defaultVersion,
  }) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Input is empty.');
    }

    // If it doesn't look like JSON, treat it as a direct local_key paste.
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      if (trimmed.length < 16) {
        throw const FormatException(
          'Local key must be at least 16 characters, or paste valid tuyadevices.json.',
        );
      }
      return LightDeviceConfig(
        name: defaultDeviceName,
        deviceId: preferredDeviceId,
        ip: fallbackIp,
        localKey: trimmed,
        version: fallbackVersion,
      );
    }

    final decoded = jsonDecode(trimmed);
    final List<Map<String, dynamic>> devices = [];

    if (decoded is List) {
      for (final item in decoded) {
        if (item is Map) {
          devices.add(Map<String, dynamic>.from(item));
        }
      }
    } else if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      if (map['devices'] is List) {
        for (final item in map['devices'] as List) {
          if (item is Map) {
            devices.add(Map<String, dynamic>.from(item));
          }
        }
      } else if (map.containsKey('local_key') ||
          map.containsKey('key') ||
          map.containsKey('id')) {
        devices.add(map);
      }
    }

    if (devices.isEmpty) {
      throw const FormatException(
        'No device entries found in JSON. Expected a list or {"devices": [...]}.',
      );
    }

    // Prefer the verified Room device ID; otherwise fall back to first entry with a valid key.
    Map<String, dynamic>? match;
    for (final d in devices) {
      final id = (d['id'] ?? d['dev_id'] ?? d['device_id'] ?? '').toString();
      if (id == preferredDeviceId) {
        match = d;
        break;
      }
    }
    match ??= devices.firstWhere(
      (d) => ((d['local_key'] ?? d['key'])?.toString().trim().isNotEmpty ?? false),
      orElse: () => devices.first,
    );

    final parsed = LightDeviceConfig.fromJson(match);
    if (parsed.localKey.isEmpty) {
      throw const FormatException(
        'Selected device entry does not contain a "local_key" or "key" field.',
      );
    }
    return parsed;
  }
}
