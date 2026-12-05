import 'package:flutter_test/flutter_test.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';

void main() {
  group('coerceBoolDp (Bug #5 regression)', () {
    test('accepts bool switch values', () {
      expect(LiveTuyaBulbClient.coerceBoolDp(true), isTrue);
      expect(LiveTuyaBulbClient.coerceBoolDp(false), isFalse);
    });

    test('coerces int 0/1 switch values (firmware reporting ints)', () {
      // Previously `dps[switchDp] as bool?` threw on int payloads and the
      // unhandled error escaped queryStatus().
      expect(LiveTuyaBulbClient.coerceBoolDp(1), isTrue);
      expect(LiveTuyaBulbClient.coerceBoolDp(0), isFalse);
      expect(LiveTuyaBulbClient.coerceBoolDp(2), isTrue);
    });

    test('coerces string switch values', () {
      expect(LiveTuyaBulbClient.coerceBoolDp('true'), isTrue);
      expect(LiveTuyaBulbClient.coerceBoolDp('false'), isFalse);
      expect(LiveTuyaBulbClient.coerceBoolDp('1'), isTrue);
      expect(LiveTuyaBulbClient.coerceBoolDp('0'), isFalse);
    });

    test('returns null for missing/unparseable values', () {
      expect(LiveTuyaBulbClient.coerceBoolDp(null), isNull);
      expect(LiveTuyaBulbClient.coerceBoolDp({'nested': 1}), isNull);
      expect(LiveTuyaBulbClient.coerceBoolDp('maybe'), isNull);
    });
  });
}