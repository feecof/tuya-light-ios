import 'package:flutter_test/flutter_test.dart';
import 'package:tuya_light/models/light_device_config.dart';

void main() {
  group('LightDeviceConfig.parseImportInput', () {
    test('parses root JSON array with local_key and preferred ID', () {
      const sample = '''
[
  {
    "name": "Hallway",
    "id": "other_id_123",
    "local_key": "0000000000000000",
    "ip": "192.168.7.99",
    "version": 3.3
  },
  {
    "name": "Room",
    "id": "d7c4b8ba96d5622f0d1t1x",
    "local_key": "abcdefghijklmnop",
    "ip": "192.168.7.3",
    "version": 3.5
  }
]
''';

      // Explicit preferred ID still selects the matching entry.
      final parsed = LightDeviceConfig.parseImportInput(
        sample,
        preferredDeviceId: 'd7c4b8ba96d5622f0d1t1x',
      );
      expect(parsed.name, 'Room');
      expect(parsed.deviceId, 'd7c4b8ba96d5622f0d1t1x');
      expect(parsed.localKey, 'abcdefghijklmnop');
      expect(parsed.ip, '192.168.7.3');
      expect(parsed.version, 3.5);
    });

    test('with no preferred ID picks first entry that has a local key', () {
      const sample = '''
[
  {"name": "Hallway", "id": "other_id_123", "local_key": "0000000000000000"},
  {"name": "Office", "id": "office_id_456", "local_key": "1111111111111111"}
]
''';
      // Bug #1 regression: no shipped default identity may win by default.
      final parsed = LightDeviceConfig.parseImportInput(sample);
      expect(parsed.deviceId, 'other_id_123');
      expect(parsed.localKey, '0000000000000000');
    });

    test('parses {"devices": [...]} wrapper reading "key" field', () {
      const sample = '''
{
  "devices": [
    {
      "name": "Room",
      "id": "d7c4b8ba96d5622f0d1t1x",
      "key": "1234567890abcdef",
      "ip": "192.168.7.15",
      "version": "3.5"
    }
  ]
}
''';

      final parsed = LightDeviceConfig.parseImportInput(sample);
      expect(parsed.localKey, '1234567890abcdef');
      expect(parsed.ip, '192.168.7.15');
      expect(parsed.version, 3.5);
    });

    test('parses raw 16-char local key string without shipping defaults', () {
      final parsed = LightDeviceConfig.parseImportInput('qrstuvwxyz123456');
      // Bug #1 regression: device ID / IP default to empty, not a personal
      // device; discovery falls back to TCP sweep + key verification.
      expect(parsed.deviceId, '');
      expect(parsed.ip, '');
      expect(parsed.version, 3.5);
      expect(parsed.localKey, 'qrstuvwxyz123456');
      expect(parsed.hasTrustedDeviceId, isFalse);
    });

    test('hasTrustedDeviceId rejects empty and legacy placeholder IDs', () {
      const legacy = LightDeviceConfig(
        ip: '192.168.1.5',
        localKey: 'abcdef0123456789',
      );
      expect(legacy.deviceId, '');
      expect(legacy.hasTrustedDeviceId, isFalse);
      expect(
        legacy.copyWith(deviceId: LightDeviceConfig.legacyPlaceholderDeviceId)
            .hasTrustedDeviceId,
        isFalse,
      );
      expect(
        legacy.copyWith(deviceId: 'real-device-id').hasTrustedDeviceId,
        isTrue,
      );
    });

    test('rejects too-short raw keys', () {
      expect(
        () => LightDeviceConfig.parseImportInput('shortkey'),
        throwsFormatException,
      );
    });
  });
}
