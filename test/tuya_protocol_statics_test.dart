import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';

/// Phase 3 golden-vector tests for the pure protocol statics on
/// [LiveTuyaBulbClient] (CRC32, pattern search, HMAC-SHA256).
void main() {
  group('crc32', () {
    test('matches the standard CRC-32 check value for "123456789"', () {
      // Check value per ISO/IEC 3309 / RFC 1952: CRC32("123456789") = 0xCBF43926.
      final data = Uint8List.fromList(utf8.encode('123456789'));
      expect(LiveTuyaBulbClient.crc32(data), 0xCBF43926);
    });

    test('empty input yields 0', () {
      expect(LiveTuyaBulbClient.crc32(Uint8List(0)), 0);
    });

    test('single byte known vector', () {
      // CRC32(0x00) = 0xD202EF8D (standard table value).
      expect(LiveTuyaBulbClient.crc32(Uint8List.fromList([0x00])), 0xD202EF8D);
    });
  });

  group('findPattern', () {
    test('finds pattern at start, middle, and end', () {
      final data = Uint8List.fromList([1, 2, 0x55, 0xAA, 3, 4, 0x55, 0xAA]);
      expect(LiveTuyaBulbClient.findPattern(data, [0x55, 0xAA]), 2);
      final mid = Uint8List.fromList([9, 0x55, 0xAA, 9]);
      expect(LiveTuyaBulbClient.findPattern(mid, [0x55, 0xAA]), 1);
      final tail = Uint8List.fromList([9, 9, 0x55, 0xAA]);
      expect(LiveTuyaBulbClient.findPattern(tail, [0x55, 0xAA]), 2);
    });

    test('returns -1 when absent or data shorter than pattern', () {
      final data = Uint8List.fromList([1, 2, 3]);
      expect(LiveTuyaBulbClient.findPattern(data, [0x55, 0xAA]), -1);
      expect(LiveTuyaBulbClient.findPattern(Uint8List(0), [1]), -1);
    });
  });

  group('hmacSha256', () {
    test('matches RFC 4231 test case 2', () {
      // RFC 4231 §2: key = "Jefe",
      // data = "what do ya want for nothing?"
      // HMAC-SHA256 = 5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843
      final mac = LiveTuyaBulbClient.hmacSha256(
        'Jefe',
        Uint8List.fromList(utf8.encode('what do ya want for nothing?')),
      );
      const expected =
          '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843';
      expect(mac.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
          expected);
    });

    test('is deterministic for identical inputs', () {
      final a = LiveTuyaBulbClient.hmacSha256('key123', Uint8List.fromList([1, 2, 3]));
      final b = LiveTuyaBulbClient.hmacSha256('key123', Uint8List.fromList([1, 2, 3]));
      expect(a, b);
      expect(a.length, 32);
    });
  });
}