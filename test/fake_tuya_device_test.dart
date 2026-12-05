import 'package:flutter_test/flutter_test.dart';
import 'package:tinytuya/tinytuya.dart' show dpQuery;
import 'package:tuya_light/models/light_device_config.dart';
import 'package:tuya_light/services/tuya_protocol_client.dart';

import 'fake_tuya_device.dart';

/// Phase 3 end-to-end protocol tests: `LiveTuyaBulbClient` against an
/// in-process [FakeTuyaDevice] speaking 55AA (3.3 CRC, 3.4 HMAC+ECB) and
/// 6699 (3.5 GCM) wire formats. Also regression-tests Phase 2 bugs
/// #2 (stale seqno draining), #3 (integrity drop), #4 (random GCM IVs).
void main() {
  const localKey = 'abcdef0123456789';

  Future<(FakeTuyaDevice, LiveTuyaBulbClient)> boot({
    required double version,
    String key = localKey,
    String? clientKey,
  }) async {
    final fake = FakeTuyaDevice(localKey: key, version: version);
    await fake.start();
    final client = LiveTuyaBulbClient(
      config: LightDeviceConfig(
        ip: '127.0.0.1',
        localKey: clientKey ?? key,
        version: version,
        deviceId: 'fake-bulb-device',
      ),
      port: fake.port,
      connectionTimeout: const Duration(seconds: 2),
    );
    // Widen the stale-drain window: the junk-injection tests depend on
    // mid-drain reads, which can otherwise expire under parallel suite load.
    client.staleDrainWindow = const Duration(milliseconds: 800);
    return (fake, client);
  }

  for (final version in [3.3, 3.4, 3.5]) {
    group('v$version end-to-end', () {
      test('queryStatus returns a normalized bulb snapshot', () async {
        final (fake, client) = await boot(version: version);
        addTearDown(() async {
          await client.dispose();
          await fake.stop();
        });

        final snap = await client.queryStatus();
        expect(snap, isNotNull, reason: 'queryStatus should decode');
        expect(snap!.isOn, isTrue);
        expect(snap.mode, 'white');
        expect(snap.brightnessPercent, 80); // dp 22 = 800 / 1000
        expect(snap.cctPercent, 40); // dp 23 = 400 / 1000
        expect(snap.rgb, isNotNull);
        expect(snap.bulbType, 'B');
      });

      test('setPower reaches the device and updates its DPS', () async {
        final (fake, client) = await boot(version: version);
        addTearDown(() async {
          await client.dispose();
          await fake.stop();
        });

        expect(await client.setPower(false), isTrue);
        expect(fake.dps['20'], isFalse);
        expect(fake.inboundControlDps.last['20'], isFalse);

        expect(await client.setPower(true), isTrue);
        expect(fake.dps['20'], isTrue);
      });

      test('setWhite sends scaled brightness/CCT DPS values', () async {
        final (fake, client) = await boot(version: version);
        addTearDown(() async {
          await client.dispose();
          await fake.stop();
        });

        // Type B: value_max 1000 → 50% brightness = 500, 30% CCT = 300.
        expect(
          await client.setWhite(brightnessPercent: 50, cctPercent: 30),
          isTrue,
        );
        expect(fake.dps['22'], 500);
        expect(fake.dps['23'], 300);
        expect(fake.dps['21'], 'white');
        expect(fake.dps['20'], isTrue); // ensureOn
      });

      test('setColor sends an HSV16 colour string and colour mode', () async {
        final (fake, client) = await boot(version: version);
        addTearDown(() async {
          await client.dispose();
          await fake.stop();
        });

        expect(await client.setColor(r: 255, g: 128, b: 0), isTrue);
        expect(fake.dps['21'], 'colour');
        // tinytuya hsv16 encoding: 12 hex digits.
        expect(fake.dps['24'], matches(RegExp(r'^[0-9a-f]{12}$')));
        // Round-trips through a follow-up query.
        final snap = await client.queryStatus();
        expect(snap!.mode, 'colour');
        expect(snap.rgb![0], greaterThan(240));
        expect(snap.rgb![2], lessThan(20));
      });

      test('multiple commands reuse one connection window', () async {
        final (fake, client) = await boot(version: version);
        addTearDown(() async {
          await client.dispose();
          await fake.stop();
        });

        for (var i = 1; i <= 3; i++) {
          expect(await client.setWhite(brightnessPercent: i * 10, cctPercent: 0),
              isTrue);
        }
        expect(fake.inboundControlDps.length, 3);
        expect(fake.dps['22'], 300);
      });
    });
  }

  group('v3.5 session negotiation', () {
    test('wrong local key is rejected and surfaces as null status', () async {
      final (fake, client) = await boot(
        version: 3.5,
        key: localKey,
        clientKey: '0123456789abcdef', // client holds a different key
      );
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });
      expect(fake.localKey, localKey); // fake holds the trusted key

      // Handshake HMAC fails → connection dropped → queryStatus null.
      final snap = await client.queryStatus();
      expect(snap, isNull);
      // Phase 4: the failure is classified as auth, not plain unreachable.
      expect(client.lastFailure, TuyaFailureKind.authFailed);
    });
  });

  group('Phase 4: failure classification & diagnostics', () {
    test('a dead host is classified unreachable, not an auth failure',
        () async {
      final (fake, unusedClient) = await boot(version: 3.5);
      final deadPort = fake.port;
      await fake.stop(); // port now closed → instant connection refused
      addTearDown(unusedClient.dispose);

      final client = LiveTuyaBulbClient(
        config: LightDeviceConfig(
          ip: '127.0.0.1',
          localKey: localKey,
          version: 3.5,
          deviceId: 'fake-bulb-device',
        ),
        port: deadPort,
        connectionTimeout: const Duration(seconds: 1),
      );
      addTearDown(client.dispose);

      expect(await client.queryStatus(), isNull);
      expect(client.lastFailure, TuyaFailureKind.unreachable);
    });

    test('diagnostics expose the DP map and the parsed 55AA retcode',
        () async {
      final (fake, client) = await boot(version: 3.4);
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });

      expect(client.lastFailure, isNull);
      expect(client.lastRetcode, isNull);
      expect(client.dpMap['switch'], '20');
      expect(client.dpMap['brightness'], '22');

      final snap = await client.queryStatus();
      expect(snap, isNotNull);
      // The fake's 55AA responses carry a plaintext retcode prefix of 0.
      expect(client.lastRetcode, 0);
      expect(client.lastFailure, isNull);
    });
  });

  group('Phase 4.1: real-device session stability', () {
    test('a silent device during negotiation is unreachable, not an auth failure',
        () async {
      // Regression: tinytuya's DecodeError *extends* TinyTuyaException, so the
      // first auth-classification rule mislabelled plain negotiation timeouts
      // as "wrong local key". A correct-key but slow/asleep bulb must read as
      // unreachable.
      final fake = FakeTuyaDevice(localKey: localKey, version: 3.5)
        ..blackholeNegotiation = true;
      await fake.start();
      addTearDown(fake.stop);

      final client = LiveTuyaBulbClient(
        config: LightDeviceConfig(
          ip: '127.0.0.1',
          localKey: localKey,
          version: 3.5,
          deviceId: 'fake-bulb-device',
        ),
        port: fake.port,
        connectionTimeout: const Duration(seconds: 1),
      );
      addTearDown(client.dispose);

      expect(await client.queryStatus(), isNull);
      expect(client.lastFailure, TuyaFailureKind.unreachable);
    });

    test('a device that drops the handshake fails fast as an auth error',
        () async {
      final fake = FakeTuyaDevice(localKey: localKey, version: 3.4)
        ..closeOnNegotiation = true;
      await fake.start();
      addTearDown(fake.stop);

      final client = LiveTuyaBulbClient(
        config: LightDeviceConfig(
          ip: '127.0.0.1',
          localKey: localKey,
          version: 3.4,
          deviceId: 'fake-bulb-device',
        ),
        port: fake.port,
        connectionTimeout: const Duration(seconds: 2),
      );
      addTearDown(client.dispose);

      final sw = Stopwatch()..start();
      expect(await client.queryStatus(), isNull);
      sw.stop();
      expect(client.lastFailure, TuyaFailureKind.authFailed);
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('firmware that never echoes our seqno still returns its status frame',
        () async {
      // Regression: the drain loop used to leak the mid-drain timeout instead
      // of falling back to the single (seqno-mismatched) frame it had seen.
      final (fake, client) = await boot(version: 3.3);
      fake.wrongSeqnoOffset = 0x1000;
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });

      final snap = await client.queryStatus();
      expect(snap, isNotNull);
      expect(snap!.isOn, isTrue);
    });
  });

  group('Bug #4: random per-message GCM IVs', () {
    test('consecutive v3.5 frames use different IVs and all decode', () async {
      final (fake, client) = await boot(version: 3.5);
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });

      // Warm-up query also produces a frame; then two control commands.
      await client.queryStatus();
      await client.setPower(false);
      await client.setPower(true);

      expect(fake.inboundIvs.length, greaterThanOrEqualTo(3));
      final unique = <String>{};
      for (final iv in fake.inboundIvs) {
        unique.add(iv.join(','));
      }
      // Random IVs: all should differ (collision chance ~2^-96).
      expect(unique.length, fake.inboundIvs.length);
      // And the device still applied both commands correctly.
      expect(fake.dps['20'], isTrue);
    });
  });

  group('Bug #2: stale seqno frames are drained', () {
    for (final version in [3.3, 3.5]) {
      test('v$version: wrong-seqno frame injected, command still succeeds',
          () async {
        final (fake, client) = await boot(version: version);
        addTearDown(() async {
          await client.dispose();
          await fake.stop();
        });
        fake.staleFramesBeforeResponse = 1;

        expect(await client.setPower(false), isTrue);
        expect(fake.dps['20'], isFalse);

        fake.staleFramesBeforeResponse = 0;
        final snap = await client.queryStatus();
        expect(snap, isNotNull);
        expect(snap!.isOn, isFalse);
      });
    }
  });

  group('Bug #3: corrupt frames are dropped, not fatal', () {
    test('v3.3: bad CRC32 frame is dropped, command still succeeds', () async {
      final (fake, client) = await boot(version: 3.3);
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });
      fake.corruptFramesBeforeResponse = 1;

      expect(await client.setPower(true), isTrue);
      expect(fake.dps['20'], isTrue);
    });

    test('v3.5: bad GCM tag frame is dropped, command still succeeds',
        () async {
      final (fake, client) = await boot(version: 3.5);
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });
      fake.corruptFramesBeforeResponse = 1;

      expect(await client.setPower(true), isTrue);
      expect(fake.dps['20'], isTrue);
    });

    test('v3.4: bad HMAC frame is dropped, command still succeeds', () async {
      final (fake, client) = await boot(version: 3.4);
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });
      fake.corruptFramesBeforeResponse = 1;

      expect(await client.setPower(true), isTrue);
      expect(fake.dps['20'], isTrue);
    });
  });

  group('golden wire-format sanity', () {
    test('fake device frames carry the expected prefix/suffix layout',
        () async {
      // Minimal check that both framings round-trip through the real client
      // parser: a 3.3 CRC frame with the standard check value embedded.
      final (fake, client) = await boot(version: 3.3);
      addTearDown(() async {
        await client.dispose();
        await fake.stop();
      });

      final snap = await client.queryStatus();
      expect(snap, isNotNull);
      // If CRC/suffix/payload slicing were off, the snapshot would be null.
      expect(snap!.brightnessPercent, 80);
    });

    test('dpQuery constant matches the fake device command id', () {
      expect(dpQuery, kDpQuery);
    });
  });
}