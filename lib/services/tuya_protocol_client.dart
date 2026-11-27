import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:tinytuya/tinytuya.dart';
import '../models/light_device_config.dart';

/// Normalized DPS snapshot decoded from a Tuya RGB+CCT bulb/batten.
class BulbDpsSnapshot {
  final bool? isOn;
  final String? mode; // 'white' or 'colour'
  final int? brightnessPercent; // 1..100
  final int? cctPercent; // 0..100
  final List<int>? rgb; // [r, g, b] 0..255
  final List<double>? hsv; // [h, s, v] 0..1
  final String? bulbType; // 'A', 'B', 'C', etc.

  const BulbDpsSnapshot({
    this.isOn,
    this.mode,
    this.brightnessPercent,
    this.cctPercent,
    this.rgb,
    this.hsv,
    this.bulbType,
  });
}

/// Abstract LAN bulb transport so controller logic is cleanly testable.
abstract class TuyaBulbClient {
  LightDeviceConfig get config;

  void updateConfig(LightDeviceConfig next);

  Future<BulbDpsSnapshot?> queryStatus();

  Future<bool> setPower(bool on);

  Future<bool> setWhite({
    required int brightnessPercent,
    required int cctPercent,
    bool ensureOn = true,
  });

  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  });

  Future<String?> discoverDeviceIp({int scanSeconds = 6});

  Future<void> dispose();
}

/// Production Tuya LAN client supporting v3.1-v3.5 (AES-128-GCM for v3.5).
///
/// Uses `tinytuya: ^0.1.1` for [BulbDevice] DP schema detection (`A`/`B`/`C`),
/// hex/HSV color encoding, [AESCipher], [Device.generatePayload], and UDP
/// [deviceScan], while managing a serialized persistent socket window and
/// avoiding the double-`dps` wrapping in `tinytuya` 0.1.1 `setMultipleValues`.
class LiveTuyaBulbClient implements TuyaBulbClient {
  static const int _prefix55aa = 0x000055AA;
  static const int _prefix6699 = 0x00006699;

  static final List<int> _prefix55aaBytes = [0x00, 0x00, 0x55, 0xAA];
  static final List<int> _prefix6699Bytes = [0x00, 0x00, 0x66, 0x99];
  static final Uint8List _protocol3xHeader = Uint8List(12);
  static final Set<int> _noHeaderCmds = {
    dpQuery,
    dpQueryNew,
    updatedps,
    heartBeat,
    sessKeyNegStart,
    sessKeyNegResp,
    sessKeyNegFinish,
    lanExtStream,
  };

  late LightDeviceConfig _config;
  late BulbDevice _bulbHelper;

  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  final List<int> _rxBuffer = [];
  final List<Completer<void>> _rxWaiters = [];

  Completer<void>? _mutex;
  Timer? _idleCloseTimer;

  int _seqno = 1;
  late String _sessionKey;
  Uint8List? _localNonce;
  Uint8List? _remoteNonce;
  bool _sessionNegotiated = false;

  final Duration connectionTimeout;
  final Duration idleSocketTtl;

  LiveTuyaBulbClient({
    required LightDeviceConfig config,
    this.connectionTimeout = const Duration(seconds: 3),
    this.idleSocketTtl = const Duration(milliseconds: 2500),
  }) {
    _config = config;
    _rebuildHelper();
  }

  @override
  LightDeviceConfig get config => _config;

  @override
  void updateConfig(LightDeviceConfig next) {
    final connectionChanged = next.ip != _config.ip ||
        next.deviceId != _config.deviceId ||
        next.localKey != _config.localKey ||
        next.version != _config.version;
    _config = next;
    if (connectionChanged) {
      unawaited(_closeSocketSafe());
      _rebuildHelper();
    }
  }

  void _rebuildHelper() {
    _sessionKey = _config.localKey;
    _sessionNegotiated = false;
    _bulbHelper = BulbDevice(
      deviceId: _config.deviceId,
      address: _config.ip,
      localKey: _config.localKey,
      version: _config.version,
    );
    // Pre-seed Type B defaults (standard for Wipro Next 24W Smart RGB+CCT Batten)
    // and let status() auto-override to Type A/C if hardware reports otherwise.
    _applyBulbPreset('B');
  }

  void _applyBulbPreset(String type) {
    final Map<String, dynamic> preset;
    switch (type) {
      case 'A':
        preset = BulbDevice.defaultDpSetA;
        break;
      case 'C':
        preset = BulbDevice.defaultDpSetC;
        break;
      case 'B':
      default:
        preset = BulbDevice.defaultDpSetB;
        break;
    }
    _bulbHelper.bulbType = type;
    _bulbHelper.bulbConfigured = true;
    _bulbHelper.dpset = {
      for (final entry in preset.entries)
        entry.key: entry.value is int && !entry.key.startsWith('value_')
            ? entry.value.toString()
            : entry.value,
    };
    _bulbHelper.hasBrightness = _bulbHelper.dpset['brightness'] != null;
    _bulbHelper.hasColourtemp = _bulbHelper.dpset['colourtemp'] != null;
    _bulbHelper.hasColour = _bulbHelper.dpset['colour'] != null;
  }

  Future<T> _synchronized<T>(Future<T> Function() action) async {
    while (_mutex != null) {
      await _mutex!.future;
    }
    final lock = Completer<void>();
    _mutex = lock;
    _idleCloseTimer?.cancel();
    try {
      return await action();
    } finally {
      if (!lock.isCompleted) {
        lock.complete();
      }
      if (identical(_mutex, lock)) {
        _mutex = null;
      }
      _scheduleIdleClose();
    }
  }

  void _scheduleIdleClose() {
    _idleCloseTimer?.cancel();
    if (_socket == null) return;
    _idleCloseTimer = Timer(idleSocketTtl, () {
      if (_mutex == null && _socket != null) {
        unawaited(_closeSocketSafe());
      }
    });
  }

  @override
  Future<BulbDpsSnapshot?> queryStatus() {
    return _synchronized(() async {
      final generated = _bulbHelper.generatePayload(command: dpQuery);
      final response = await _sendAndDecodeWithRetry(
        _OutboundPacket(cmd: generated.cmd, payload: generated.payload),
      );
      if (response == null || response.containsKey('Error')) {
        return null;
      }
      return _parseSnapshot(response);
    });
  }

  @override
  Future<bool> setPower(bool on) {
    return _synchronized(() async {
      final switchDp = (_bulbHelper.dpset['switch'] ?? '20').toString();
      return _sendDps({switchDp: on});
    });
  }

  @override
  Future<bool> setWhite({
    required int brightnessPercent,
    required int cctPercent,
    bool ensureOn = true,
  }) {
    return _synchronized(() async {
      final dpset = _bulbHelper.dpset;
      final valueMin = (dpset['value_min'] as int?) ?? 10;
      final valueMax = (dpset['value_max'] as int?) ?? 1000;

      final bPct = brightnessPercent.clamp(1, 100);
      final cPct = cctPercent.clamp(0, 100);

      final rawB = math.max(valueMin, (valueMax * bPct / 100.0).round());
      final rawC = (valueMax * cPct / 100.0).round().clamp(0, valueMax);

      final dps = <String, dynamic>{};
      if (ensureOn && dpset['switch'] != null) {
        dps[dpset['switch'].toString()] = true;
      }
      if (dpset['mode'] != null) {
        dps[dpset['mode'].toString()] = BulbDevice.dpsModeWhite;
      }
      if (dpset['brightness'] != null) {
        dps[dpset['brightness'].toString()] = rawB;
      }
      if (dpset['colourtemp'] != null) {
        dps[dpset['colourtemp'].toString()] = rawC;
      }
      return _sendDps(dps);
    });
  }

  @override
  Future<bool> setColor({
    required int r,
    required int g,
    required int b,
    bool ensureOn = true,
  }) {
    return _synchronized(() async {
      final dpset = _bulbHelper.dpset;
      final hexFormat = (dpset['value_hexformat'] as String?) ?? 'hsv16';
      final hexValue = BulbDevice.rgbToHexvalue(
        r.clamp(0, 255),
        g.clamp(0, 255),
        b.clamp(0, 255),
        hexFormat,
      );

      final dps = <String, dynamic>{};
      if (ensureOn && dpset['switch'] != null) {
        dps[dpset['switch'].toString()] = true;
      }
      if (dpset['mode'] != null) {
        dps[dpset['mode'].toString()] = BulbDevice.dpsModeColour;
      }
      if (dpset['colour'] != null) {
        dps[dpset['colour'].toString()] = hexValue;
      }
      return _sendDps(dps);
    });
  }

  Future<bool> _sendDps(Map<String, dynamic> dps) async {
    if (dps.isEmpty) return false;
    final generated = _bulbHelper.generatePayload(
      command: control,
      data: dps,
    );
    final res = await _sendAndDecodeWithRetry(
      _OutboundPacket(cmd: generated.cmd, payload: generated.payload),
    );
    return res != null && !res.containsKey('Error');
  }

  BulbDpsSnapshot _parseSnapshot(Map<String, dynamic> rawResponse) {
    final Map<String, dynamic> normalized = Map<String, dynamic>.from(rawResponse);
    if (!normalized.containsKey('dps') &&
        normalized['data'] is Map &&
        (normalized['data'] as Map).containsKey('dps')) {
      normalized['dps'] =
          Map<String, dynamic>.from((normalized['data'] as Map)['dps'] as Map);
    }

    if (normalized['dps'] is! Map) {
      return BulbDpsSnapshot(bulbType: _bulbHelper.bulbType);
    }

    final dps = Map<String, dynamic>.from(normalized['dps'] as Map);
    // Let tinytuya's BulbDevice auto-detect Type A vs Type B vs Type C layout.
    _bulbHelper.bulbConfigured = false;
    _bulbHelper.detectBulb(response: {'dps': dps});

    final dpset = _bulbHelper.dpset;
    final valueMax = (dpset['value_max'] as int?) ?? 1000;
    final hexFormat = (dpset['value_hexformat'] as String?) ?? 'hsv16';

    final switchDp = dpset['switch']?.toString();
    final modeDp = dpset['mode']?.toString();
    final brightDp = dpset['brightness']?.toString();
    final cctDp = dpset['colourtemp']?.toString();
    final colourDp = dpset['colour']?.toString();

    final isOn = switchDp != null ? dps[switchDp] as bool? : null;
    final mode = modeDp != null ? dps[modeDp]?.toString() : null;

    int? brightnessPct;
    if (brightDp != null && dps[brightDp] is num && valueMax > 0) {
      final rawB = (dps[brightDp] as num).toDouble();
      brightnessPct = ((rawB / valueMax) * 100.0).round().clamp(1, 100);
    }

    int? cctPct;
    if (cctDp != null && dps[cctDp] is num && valueMax > 0) {
      final rawC = (dps[cctDp] as num).toDouble();
      cctPct = ((rawC / valueMax) * 100.0).round().clamp(0, 100);
    }

    List<int>? rgb;
    List<double>? hsv;
    if (colourDp != null && dps[colourDp] is String) {
      final colourHex = dps[colourDp] as String;
      try {
        rgb = BulbDevice.hexvalueToRgb(colourHex, hexformat: hexFormat);
        hsv = BulbDevice.hexvalueToHsv(colourHex, hexformat: hexFormat);
        if (mode == BulbDevice.dpsModeColour && hsv.length >= 3) {
          brightnessPct = (hsv[2] * 100.0).round().clamp(1, 100);
        }
      } catch (_) {
        // Ignore malformed colour string during partial status frames.
      }
    }

    return BulbDpsSnapshot(
      isOn: isOn,
      mode: mode,
      brightnessPercent: brightnessPct,
      cctPercent: cctPct,
      rgb: rgb,
      hsv: hsv,
      bulbType: _bulbHelper.bulbType,
    );
  }

  @override
  Future<String?> discoverDeviceIp({int scanSeconds = 6}) async {
    try {
      final found = await deviceScan(scanTime: scanSeconds, verbose: false);
      for (final d in found) {
        if (d.gwId == _config.deviceId && d.ip.isNotEmpty) {
          return d.ip;
        }
      }
    } catch (_) {
      // UDP bind on 6666/6667/7000 can throw if another daemon holds one port.
    }
    return null;
  }

  Future<Map<String, dynamic>?> _sendAndDecodeWithRetry(
    _OutboundPacket payload, {
    int attempt = 0,
  }) async {
    try {
      await _ensureConnected();
      final packet = await _encodePacket(payload);
      _rxBuffer.clear();
      _socket!.add(packet);
      await _socket!.flush();

      final maxReads = _config.version >= 3.5 ? 4 : 2;
      _TuyaFrame? frame;
      for (var i = 0; i <= maxReads; i++) {
        frame = await _readFrame();
        if (frame.payload.isNotEmpty) {
          break;
        }
        if (i < maxReads) {
          await Future.delayed(
            Duration(milliseconds: _config.version >= 3.5 ? 40 : 25),
          );
        }
      }

      if (frame == null || frame.payload.isEmpty) {
        return {'success': true};
      }
      return await _decodePayload(frame.payload);
    } catch (_) {
      await _closeSocketSafe();
      if (attempt < 1) {
        return _sendAndDecodeWithRetry(payload, attempt: attempt + 1);
      }
      return null;
    }
  }

  Future<void> _ensureConnected() async {
    if (_socket != null) return;
    if (_config.version > 3.1 && _config.localKey.length < 16) {
      throw TinyTuyaException('Invalid local key length');
    }

    _sessionKey = _config.localKey;
    _sessionNegotiated = false;

    _socket = await Socket.connect(
      _config.ip,
      tcpPort,
      timeout: connectionTimeout,
    );
    _socket!.setOption(SocketOption.tcpNoDelay, true);

    _subscription = _socket!.listen(
      (data) {
        _rxBuffer.addAll(data);
        _wakeWaiters();
      },
      onError: (Object err) {
        while (_rxWaiters.isNotEmpty) {
          final w = _rxWaiters.removeAt(0);
          if (!w.isCompleted) w.completeError(err);
        }
      },
      onDone: _wakeWaiters,
      cancelOnError: false,
    );

    if (_config.version >= 3.4 && !_sessionNegotiated) {
      final ok = await _negotiateSessionKey();
      if (!ok) {
        await _closeSocketSafe();
        throw TinyTuyaException('Session key negotiation failed');
      }
      _sessionNegotiated = true;
    }
  }

  void _wakeWaiters() {
    while (_rxWaiters.isNotEmpty) {
      final w = _rxWaiters.removeAt(0);
      if (!w.isCompleted) w.complete();
    }
  }

  Future<void> _closeSocketSafe() async {
    _idleCloseTimer?.cancel();
    while (_rxWaiters.isNotEmpty) {
      final w = _rxWaiters.removeAt(0);
      if (!w.isCompleted) w.completeError(DecodeError('Socket closed'));
    }
    final sock = _socket;
    _socket = null;
    if (sock != null) {
      try {
        await sock.close();
      } catch (_) {}
    }
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    _rxBuffer.clear();
    _sessionNegotiated = false;
    _sessionKey = _config.localKey;
  }

  Future<bool> _negotiateSessionKey() async {
    final rng = math.Random.secure();
    _localNonce = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );
    _remoteNonce = null;

    final step1 = _OutboundPacket(cmd: sessKeyNegStart, payload: _localNonce!);
    final encStep1 = await _encodePacket(step1);
    _socket!.add(encStep1);
    await _socket!.flush();

    final resp = await _readFrame();
    if (resp.cmd != sessKeyNegResp) return false;

    var payload = resp.payload;
    if (_config.version >= 3.4 && _config.version < 3.5) {
      final cipher = AESCipher(Uint8List.fromList(_config.localKey.codeUnits));
      payload = await cipher.decrypt(
        enc: payload,
        useBase64: false,
        decodeText: false,
      ) as Uint8List;
    }

    var offset = 0;
    if (_config.version >= 3.5 &&
        payload.length >= 52 &&
        payload[0] == 0 &&
        payload[1] == 0 &&
        payload[2] == 0 &&
        payload[3] == 0) {
      offset = 4;
    }
    if (payload.length < offset + 48) return false;

    _remoteNonce = payload.sublist(offset, offset + 16);
    final expectedHmac = _hmacSha256(_config.localKey, _localNonce!);
    final receivedHmac = payload.sublist(offset + 16, offset + 48);
    if (!_bytesEqual(expectedHmac, receivedHmac)) return false;

    final step3Hmac = _hmacSha256(_config.localKey, _remoteNonce!);
    final step3 = _OutboundPacket(cmd: sessKeyNegFinish, payload: step3Hmac);
    final encStep3 = await _encodePacket(step3);
    _socket!.add(encStep3);
    await _socket!.flush();

    final xored = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      xored[i] = _localNonce![i] ^ _remoteNonce![i];
    }

    final cipher = AESCipher(Uint8List.fromList(_config.localKey.codeUnits));
    if (_config.version < 3.5) {
      final encrypted = await cipher.encrypt(
        raw: xored,
        useBase64: false,
        usePad: false,
      ) as Uint8List;
      _sessionKey = String.fromCharCodes(encrypted);
    } else {
      final iv = _localNonce!.sublist(0, 12);
      final encrypted = await cipher.encrypt(
        raw: xored,
        useBase64: false,
        usePad: false,
        useIv: true,
        iv: iv,
      ) as Uint8List;
      _sessionKey = String.fromCharCodes(encrypted.sublist(12, 28));
    }
    return true;
  }

  Future<Uint8List> _encodePacket(_OutboundPacket msg) async {
    final cipher = AESCipher.fromString(_sessionKey);
    final versionHeader = Uint8List.fromList([
      ..._config.version.toStringAsFixed(1).codeUnits,
      ..._protocol3xHeader,
    ]);

    var payload = msg.payload;
    Uint8List? hmacKey;

    if (_config.version >= 3.4) {
      hmacKey = Uint8List.fromList(_sessionKey.codeUnits);
      if (!_noHeaderCmds.contains(msg.cmd)) {
        payload = Uint8List.fromList([...versionHeader, ...payload]);
      }
      if (_config.version < 3.5) {
        payload = await cipher.encrypt(
          raw: payload,
          useBase64: false,
          usePad: true,
        ) as Uint8List;
      }
    } else if (_config.version >= 3.2) {
      payload = await cipher.encrypt(
        raw: payload,
        useBase64: false,
        usePad: true,
      ) as Uint8List;
      if (!_noHeaderCmds.contains(msg.cmd)) {
        payload = Uint8List.fromList([...versionHeader, ...payload]);
      }
    }

    final seq = _seqno++;
    final out = BytesBuilder();

    if (_config.version >= 3.5) {
      // Tuya v3.5 6699 frame: 18-byte header + IV(12) + ciphertext + tag(16) + 0x00009966
      final msgLen = payload.length + 12 + 16;
      final header = ByteData(18)
        ..setUint32(0, _prefix6699, Endian.big)
        ..setUint16(4, 0, Endian.big)
        ..setUint32(6, seq, Endian.big)
        ..setUint32(10, msg.cmd, Endian.big)
        ..setUint32(14, msgLen, Endian.big);

      final headerBytes = header.buffer.asUint8List();
      final aad = headerBytes.sublist(4);
      final encrypted = await cipher.encrypt(
        raw: payload,
        useBase64: false,
        usePad: false,
        useIv: true,
        header: aad,
      ) as Uint8List;

      out.add(headerBytes);
      out.add(encrypted);
      out.add([0x00, 0x00, 0x99, 0x66]);
    } else {
      // Tuya 55AA frame
      final endFmtSize = hmacKey != null ? 36 : 8;
      final msgLen = payload.length + endFmtSize;
      final header = ByteData(16)
        ..setUint32(0, _prefix55aa, Endian.big)
        ..setUint32(4, seq, Endian.big)
        ..setUint32(8, msg.cmd, Endian.big)
        ..setUint32(12, msgLen, Endian.big);

      out.add(header.buffer.asUint8List());
      out.add(payload);

      final body = out.toBytes();
      if (hmacKey != null) {
        final mac = crypto.Hmac(crypto.sha256, hmacKey).convert(body);
        out.add(mac.bytes);
      } else {
        final crc = _crc32(body);
        final crcBytes = ByteData(4)..setUint32(0, crc, Endian.big);
        out.add(crcBytes.buffer.asUint8List());
      }
      out.add([0x00, 0x00, 0xAA, 0x55]);
    }

    return out.toBytes();
  }

  Future<_TuyaFrame> _readFrame() async {
    const minLen = 28;
    var data = await _recvExact(minLen);

    var off55 = _findPattern(data, _prefix55aaBytes);
    var off66 = _findPattern(data, _prefix6699Bytes);

    while (off55 != 0 && off66 != 0) {
      if (off55 < 0 && off66 < 0) {
        data = Uint8List.fromList([
          ...data.sublist(data.length - 3),
          ...await _recvExact(minLen - 3),
        ]);
      } else {
        final off = off66 >= 0 ? off66 : off55;
        data = Uint8List.fromList([
          ...data.sublist(off),
          ...await _recvExact(minLen - (data.length - off)),
        ]);
      }
      off55 = _findPattern(data, _prefix55aaBytes);
      off66 = _findPattern(data, _prefix6699Bytes);
    }

    final is6699 = off66 == 0;
    final headerBd = ByteData.sublistView(data);
    final int cmd;
    final int payloadLen;
    final int totalLen;

    if (is6699) {
      cmd = headerBd.getUint32(10, Endian.big);
      payloadLen = headerBd.getUint32(14, Endian.big);
      totalLen = payloadLen + 18 + 4;
    } else {
      cmd = headerBd.getUint32(8, Endian.big);
      payloadLen = headerBd.getUint32(12, Endian.big);
      totalLen = payloadLen + 16;
    }

    if (payloadLen > 4096) {
      throw DecodeError('Invalid Tuya frame length: $payloadLen');
    }

    final remaining = totalLen - data.length;
    if (remaining > 0) {
      data = Uint8List.fromList([...data, ...await _recvExact(remaining)]);
    }

    if (is6699) {
      final encPayload = data.sublist(18, totalLen - 4);
      final iv = encPayload.sublist(0, 12);
      final body = encPayload.sublist(12);
      final tag = body.sublist(body.length - 16);
      final ciphertext = body.sublist(0, body.length - 16);
      final aad = data.sublist(4, 18);

      final cipher = AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
      var plain = await cipher.decrypt(
        enc: ciphertext,
        useBase64: false,
        decodeText: false,
        useIv: true,
        iv: iv,
        header: aad,
        tag: tag,
      ) as Uint8List;

      if (plain.length > 4 && plain[0] != 0x7B && plain[4] == 0x7B) {
        plain = plain.sublist(4);
      }
      return _TuyaFrame(cmd: cmd, payload: plain);
    } else {
      final hmacKey = _config.version >= 3.4
          ? Uint8List.fromList(_sessionKey.codeUnits)
          : null;
      final endFmtSize = hmacKey != null ? 36 : 8;
      var retcodeLen = 0;
      if (data[16] != 0x7B) {
        retcodeLen = 4;
      }
      final start = 16 + retcodeLen;
      final end = 16 + payloadLen - endFmtSize;
      final plain = end > start ? data.sublist(start, end) : Uint8List(0);
      return _TuyaFrame(cmd: cmd, payload: plain);
    }
  }

  Future<Map<String, dynamic>> _decodePayload(Uint8List payload) async {
    var data = payload;
    final verStr = _config.version.toStringAsFixed(1);
    final verBytes = utf8.encode(verStr);

    if (_config.version >= 3.4 && _config.version < 3.5) {
      final cipher = AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
      data = await cipher.decrypt(
        enc: data,
        useBase64: false,
        decodeText: false,
      ) as Uint8List;
      if (_startsWithAt(data, verBytes, 0) && data.length >= verBytes.length + 12) {
        data = data.sublist(verBytes.length + 12);
      }
    } else if (_config.version >= 3.2) {
      var offset = 0;
      if (_config.version >= 3.5 &&
          data.length >= 4 &&
          data[0] == 0 &&
          data[1] == 0 &&
          data[2] == 0 &&
          data[3] == 0 &&
          _startsWithAt(data, verBytes, 4)) {
        offset = 4;
      }
      if (_startsWithAt(data, verBytes, offset) &&
          data.length >= offset + verBytes.length + 12) {
        data = data.sublist(offset + verBytes.length + 12);
      } else if (offset > 0) {
        data = data.sublist(offset);
      }
      if (_config.version < 3.4 && data.isNotEmpty) {
        final cipher = AESCipher(Uint8List.fromList(_config.localKey.codeUnits));
        data = await cipher.decrypt(
          enc: data,
          useBase64: false,
          decodeText: false,
        ) as Uint8List;
      }
    }

    if (data.isEmpty || data.every((b) => b == 0)) {
      return {};
    }

    try {
      return jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
    } catch (e) {
      return {'Error': 'Payload decode error: $e'};
    }
  }

  Future<Uint8List> _recvExact(int length) async {
    final result = <int>[];
    var tries = 2;
    while (result.length < length) {
      if (_rxBuffer.isEmpty) {
        final waiter = Completer<void>();
        _rxWaiters.add(waiter);
        try {
          await waiter.future.timeout(connectionTimeout);
        } on TimeoutException {
          _rxWaiters.remove(waiter);
          tries--;
          if (tries == 0) {
            throw DecodeError('Timeout receiving Tuya frame');
          }
          continue;
        } catch (e) {
          _rxWaiters.remove(waiter);
          rethrow;
        }
        if (_rxBuffer.isEmpty) {
          tries--;
          if (tries == 0) {
            throw DecodeError('Connection closed by device');
          }
          await Future.delayed(const Duration(milliseconds: 10));
          continue;
        }
      }
      final needed = length - result.length;
      final take = needed < _rxBuffer.length ? needed : _rxBuffer.length;
      result.addAll(_rxBuffer.take(take));
      _rxBuffer.removeRange(0, take);
      tries = 2;
    }
    return Uint8List.fromList(result);
  }

  static Uint8List _hmacSha256(String key, Uint8List data) {
    final mac = crypto.Hmac(crypto.sha256, Uint8List.fromList(key.codeUnits))
        .convert(data);
    return Uint8List.fromList(mac.bytes);
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _startsWithAt(Uint8List data, List<int> prefix, int offset) {
    if (data.length < offset + prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (data[offset + i] != prefix[i]) return false;
    }
    return true;
  }

  static int _findPattern(Uint8List data, List<int> pattern) {
    for (var i = 0; i <= data.length - pattern.length; i++) {
      var ok = true;
      for (var j = 0; j < pattern.length; j++) {
        if (data[i + j] != pattern[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return i;
    }
    return -1;
  }

  static int _crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte;
      for (var j = 0; j < 8; j++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    return ~crc & 0xFFFFFFFF;
  }

  @override
  Future<void> dispose() => _closeSocketSafe();
}

class _OutboundPacket {
  final int cmd;
  final Uint8List payload;

  const _OutboundPacket({required this.cmd, required this.payload});
}

class _TuyaFrame {
  final int cmd;
  final Uint8List payload;

  const _TuyaFrame({required this.cmd, required this.payload});
}
