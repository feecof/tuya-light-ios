/// Independent in-process fake Tuya LAN device for protocol tests.
///
/// Speaks the same wire protocol as real Tuya bulbs over TCP:
///   - v3.3 and below: 55AA frames, AES-ECB payload, CRC32 end format.
///   - v3.4: 55AA frames, AES-ECB payload, HMAC-SHA256 end format,
///     session-key negotiation.
///   - v3.5: 6699 frames, AES-128-GCM (IV-prefixed) payload, session-key
///     negotiation.
///
/// The framing/CRC logic here is deliberately implemented independently of
/// `LiveTuyaBulbClient` so protocol regressions in the client show up as
/// test failures instead of matching bugs. Crypto primitives (AES, GCM)
/// come from tinytuya's `AESCipher` / the `crypto` package.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:tinytuya/tinytuya.dart';

/// Command IDs (mirrors Tuya LAN protocol, see tinytuya command_types).
const int kSessKeyNegStart = 3;
const int kSessKeyNegResp = 4;
const int kSessKeyNegFinish = 5;
const int kControl = 7;
const int kDpQuery = 0x0a;
/// v3.4/3.5 command overrides tinytuya uses: control -> controlNew,
/// dpQuery -> dpQueryNew (payload shape changes accordingly).
const int kControlNew = 0x0d;
const int kDpQueryNew = 0x10;

class FakeTuyaDevice {
  FakeTuyaDevice({
    this.localKey = 'abcdef0123456789',
    this.version = 3.5,
    this.deviceId = 'fake-bulb-device',
    Map<String, dynamic>? initialDps,
  }) : dps = Map<String, dynamic>.of(initialDps ?? defaultBulbDps);

  final String localKey;
  final double version;
  final String deviceId;

  /// Default DP map matching the Type B bulb layout the app pre-seeds
  /// (switch 20, mode 21, brightness 22, colourtemp 23, colour 24).
  /// Colour is tinytuya-0.1.1 hsv16: 12 hex digits hhhhssssvvvv (0..1000
  /// each, hue scaled /360). '016803e803e8' = pure red at full s/v.
  static const Map<String, dynamic> defaultBulbDps = {
    '20': true,
    '21': 'white',
    '22': 800,
    '23': 400,
    '24': '016803e803e8',
  };

  /// Current device state; control commands from the client are merged in.
  final Map<String, dynamic> dps;

  /// Test hooks: junk frames injected before every response.
  /// `stale` frames carry a wrong seqno (valid integrity), `corrupt` frames
  /// carry a tampered integrity tag.
  int staleFramesBeforeResponse = 0;
  int corruptFramesBeforeResponse = 0;

  /// IVs observed on inbound 6699 frames (Bug #4: must be random/unique).
  final List<Uint8List> inboundIvs = [];

  /// DPS maps received via control commands, in order.
  final List<Map<String, dynamic>> inboundControlDps = [];

  /// Phase 4.1 hooks — misbehaving real-world devices:
  /// `blackholeNegotiation`: never answer the session-key handshake (models a
  /// slow/asleep bulb with a CORRECT key → must classify as unreachable).
  bool blackholeNegotiation = false;
  /// `closeOnNegotiation`: gracefully close the connection when the handshake
  /// starts (models a device rejecting a wrong key with a FIN → auth failure,
  /// surfaced fast).
  bool closeOnNegotiation = false;
  /// `wrongSeqnoOffset`: when non-zero, query/control responses carry this
  /// added to the expected seqno (models firmware that never echoes it).
  int wrongSeqnoOffset = 0;

  ServerSocket? _server;
  final List<_FakeConn> _conns = [];
  final Random _rng = Random.secure();

  int get port => _server!.port;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((socket) {
      final conn = _FakeConn(this, socket);
      _conns.add(conn);
      socket.listen(
        conn.feed,
        onDone: () => _conns.remove(conn),
        onError: (_) => _conns.remove(conn),
        cancelOnError: false,
      );
    });
  }

  Future<void> stop() async {
    for (final conn in List.of(_conns)) {
      conn.socket.destroy();
    }
    _conns.clear();
    await _server?.close();
    _server = null;
  }

  Uint8List randomBytes(int n) =>
      Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

  Uint8List _hmac(Uint8List key, Uint8List data) =>
      Uint8List.fromList(crypto.Hmac(crypto.sha256, key).convert(data).bytes);

  /// Standard CRC-32 (poly 0xEDB88320), independent of the client's copy.
  static int crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final b in data) {
      crc ^= b;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (0xEDB88320 ^ (crc >> 1)) : (crc >> 1);
      }
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

/// Per-connection state: rx buffer + negotiated session key.
class _FakeConn {
  _FakeConn(this.device, this.socket);

  final FakeTuyaDevice device;
  final Socket socket;

  Uint8List _buffer = Uint8List(0);
  late String _sessionKey = device.localKey;
  Uint8List? _localNonce;
  Uint8List? _remoteNonce;

  void feed(Uint8List data) {
    _buffer = Uint8List.fromList([..._buffer, ...data]);
    _drainFrames();
  }

  void _drainFrames() {
    while (true) {
      if (_buffer.length < 4) return;
      final is6699 = _matchesPrefix(0x66, 0x99);
      final is55aa = _matchesPrefix(0x55, 0xAA);
      if (!is6699 && !is55aa) {
        // Unsolicited byte: drop one and resync.
        _buffer = _buffer.sublist(1);
        continue;
      }
      final headerLen = is6699 ? 18 : 16;
      if (_buffer.length < headerLen) return;
      final bd = ByteData.sublistView(_buffer);
      final seq = bd.getUint32(is6699 ? 6 : 4, Endian.big);
      final cmd = bd.getUint32(is6699 ? 10 : 8, Endian.big);
      final msgLen = bd.getUint32(is6699 ? 14 : 12, Endian.big);
      // 55AA: msgLen already includes the end format (CRC/HMAC + suffix).
      // 6699: msgLen covers iv‖ct‖tag; the 4-byte suffix is extra.
      final total = headerLen + msgLen + (is6699 ? 4 : 0);
      if (msgLen > 8192 || _buffer.length < total) return;
      final frame = _buffer.sublist(0, total);
      _buffer = _buffer.sublist(total);
      _handleFrame(frame, is6699, seq, cmd);
    }
  }

  bool _matchesPrefix(int b2, int b3) =>
      _buffer[0] == 0 && _buffer[1] == 0 && _buffer[2] == b2 && _buffer[3] == b3;

  Future<void> _handleFrame(Uint8List frame, bool is6699, int seq, int cmd) async {
    try {
      if (is6699) {
        await _handle6699(frame, seq, cmd);
      } else {
        await _handle55aa(frame, seq, cmd);
      }
    } catch (_) {
      // Malformed/failed-auth frame: real devices just ignore; we drop the
      // connection so the client observes an auth/protocol failure.
      socket.destroy();
    }
  }

  Future<void> _handle6699(Uint8List frame, int seq, int cmd) async {
    final total = frame.length;
    // Suffix check.
    if (frame[total - 4] != 0x00 ||
        frame[total - 3] != 0x00 ||
        frame[total - 2] != 0x99 ||
        frame[total - 1] != 0x66) {
      throw const FormatException('bad 6699 suffix');
    }
    final encPayload = frame.sublist(18, total - 4);
    if (encPayload.length < 28) throw const FormatException('short payload');
    final iv = encPayload.sublist(0, 12);
    final body = encPayload.sublist(12);
    final tag = body.sublist(body.length - 16);
    final ct = body.sublist(0, body.length - 16);
    final aad = frame.sublist(4, 18);
    device.inboundIvs.add(Uint8List.fromList(iv));

    final cipher = AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
    final plain = await cipher.decrypt(
      enc: ct,
      useBase64: false,
      decodeText: false,
      useIv: true,
      iv: iv,
      header: aad,
      tag: tag,
    ) as Uint8List;

    await _dispatch(cmd, seq, plain);
  }

  Future<void> _handle55aa(Uint8List frame, int seq, int cmd) async {
    final bd = ByteData.sublistView(frame);
    final msgLen = bd.getUint32(12, Endian.big);
    final endFmtSize = device.version >= 3.4 ? 36 : 8;
    if (msgLen < endFmtSize) throw const FormatException('short msgLen');
    final total = 16 + msgLen; // end format includes the 4-byte suffix
    if (frame[total - 4] != 0x00 ||
        frame[total - 3] != 0x00 ||
        frame[total - 2] != 0xAA ||
        frame[total - 1] != 0x55) {
      throw const FormatException('bad 55AA suffix');
    }
    // End format = MAC (endFmtSize-4 bytes) + 4-byte suffix.
    final macStart = 16 + msgLen - endFmtSize;
    final body = frame.sublist(0, macStart);
    final mac = frame.sublist(macStart, macStart + endFmtSize - 4);
    if (device.version >= 3.4) {
      final expected = device._hmac(
        Uint8List.fromList(_sessionKey.codeUnits),
        body,
      );
      if (!_eq(expected, mac)) throw const FormatException('HMAC mismatch');
    } else {
      final crcBytes = ByteData(4)..setUint32(0, FakeTuyaDevice.crc32(body), Endian.big);
      if (!_eq(crcBytes.buffer.asUint8List(), mac)) {
        throw const FormatException('CRC mismatch');
      }
    }

    var payload = frame.sublist(16, 16 + msgLen - endFmtSize);
    if (device.version >= 3.4) {
      // 3.4: whole payload (incl. version header, when present) is
      // ECB-encrypted. Header-less commands (session negotiation, queries)
      // decrypt to their raw form — only strip when the version prefix is
      // actually there.
      final cipher = AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
      payload = await cipher.decrypt(
        enc: payload,
        useBase64: false,
        decodeText: false,
      ) as Uint8List;
      final verBytes = utf8.encode(device.version.toStringAsFixed(1));
      if (payload.length >= verBytes.length + 12 &&
          _startsWith(payload, verBytes, 0)) {
        payload = payload.sublist(verBytes.length + 12);
      }
    } else {
      // 3.2/3.3: plaintext version header precedes ECB-encrypted JSON.
      final verBytes = utf8.encode(device.version.toStringAsFixed(1));
      if (payload.length >= verBytes.length + 12 &&
          _startsWith(payload, verBytes, 0)) {
        payload = payload.sublist(verBytes.length + 12);
      }
      if (payload.isNotEmpty) {
        final cipher =
            AESCipher(Uint8List.fromList(device.localKey.codeUnits));
        payload = await cipher.decrypt(
          enc: payload,
          useBase64: false,
          decodeText: false,
        ) as Uint8List;
      }
    }

    await _dispatch(cmd, seq, payload);
  }

  Future<void> _dispatch(int cmd, int seq, Uint8List plain) async {
    switch (cmd) {
      case kSessKeyNegStart:
        await _onNegotiateStart(seq, plain);
      case kSessKeyNegFinish:
        await _onNegotiateFinish(plain);
      case kDpQuery:
      case kDpQueryNew:
        await _respondQuery(seq);
      case kControl:
      case kControlNew:
        await _onControl(seq, plain);
      default:
        break; // ignore unknown commands
    }
  }

  Future<void> _onNegotiateStart(int seq, Uint8List plain) async {
    if (device.blackholeNegotiation) return; // never answer the handshake
    if (device.closeOnNegotiation) {
      await socket.close(); // FIN: client should fail fast as auth rejection
      return;
    }
    if (plain.length < 16) throw const FormatException('short nonce');
    _localNonce = plain.sublist(0, 16);
    _remoteNonce = device.randomBytes(16);
    final hmac = device._hmac(
      Uint8List.fromList(device.localKey.codeUnits),
      _localNonce!,
    );
    if (device.version >= 3.5) {
      final respPlain = Uint8List.fromList([
        0, 0, 0, 0,
        ..._remoteNonce!,
        ...hmac,
      ]);
      await _send6699(seq, kSessKeyNegResp, respPlain);
    } else {
      final cipher =
          AESCipher(Uint8List.fromList(device.localKey.codeUnits));
      final enc = await cipher.encrypt(
        raw: Uint8List.fromList([..._remoteNonce!, ...hmac]),
        useBase64: false,
        usePad: true,
      ) as Uint8List;
      // Plaintext retcode prefix: the client strips 4 retcode bytes from
      // 55AA payloads (when the first byte isn't '{') before decrypting.
      await _send55aa(
        seq,
        kSessKeyNegResp,
        Uint8List.fromList([0, 0, 0, 0, ...enc]),
      );
    }
  }

  Future<void> _onNegotiateFinish(Uint8List plain) async {
    final expected = device._hmac(
      Uint8List.fromList(device.localKey.codeUnits),
      _remoteNonce!,
    );
    if (!_eq(expected, plain)) {
      // Wrong local key: a real device would reject; drop the connection.
      throw const FormatException('session finish HMAC mismatch');
    }
    final xored = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      xored[i] = _localNonce![i] ^ _remoteNonce![i];
    }
    final cipher =
        AESCipher(Uint8List.fromList(device.localKey.codeUnits));
    if (device.version >= 3.5) {
      final enc = await cipher.encrypt(
        raw: xored,
        useBase64: false,
        usePad: false,
        useIv: true,
        iv: _localNonce!.sublist(0, 12),
      ) as Uint8List;
      // tinytuya output = nonce‖ct‖tag; session key = ct (16 bytes).
      _sessionKey = String.fromCharCodes(enc.sublist(12, 28));
    } else {
      final enc = await cipher.encrypt(
        raw: xored,
        useBase64: false,
        usePad: false,
      ) as Uint8List;
      _sessionKey = String.fromCharCodes(enc);
    }
  }

  Future<void> _onControl(int seq, Uint8List plain) async {
    if (plain.isNotEmpty) {
      // 3.5 control commands carry the plaintext version header inside the
      // GCM ciphertext; strip it before JSON decoding.
      final verBytes = utf8.encode(device.version.toStringAsFixed(1));
      if (plain.length >= verBytes.length + 12 &&
          _startsWith(plain, verBytes, 0)) {
        plain = plain.sublist(verBytes.length + 12);
      }
      final json = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      final Object? dpsField = json['dps'] ??
          (json['data'] is Map ? (json['data'] as Map)['dps'] : null);
      if (dpsField is Map) {
        final incoming = Map<String, dynamic>.from(dpsField);
        device.dps.addAll(incoming);
        device.inboundControlDps.add(incoming);
      }
    }
    await _respondAck(seq, kControl);
  }

  Future<void> _respondQuery(int seq) async {
    await _injectJunk(seq);
    final respSeq = seq + device.wrongSeqnoOffset;
    final json = jsonEncode({'dps': device.dps});
    final body = utf8.encode(json);
    if (device.version >= 3.5) {
      await _send6699(
        respSeq,
        kDpQuery,
        Uint8List.fromList([0, 0, 0, 0, ...body]),
      );
    } else {
      final cipher =
          AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
      final enc = await cipher.encrypt(
        raw: Uint8List.fromList(body),
        useBase64: false,
        usePad: true,
      ) as Uint8List;
      await _send55aa(respSeq, kDpQuery, Uint8List.fromList([0, 0, 0, 0, ...enc]));
    }
  }

  Future<void> _respondAck(int seq, int cmd) async {
    await _injectJunk(seq);
    final respSeq = seq + device.wrongSeqnoOffset;
    if (device.version >= 3.5) {
      await _send6699(respSeq, cmd, Uint8List(0));
    } else {
      await _send55aa(respSeq, cmd, Uint8List(0));
    }
  }

  /// Sends junk frames ahead of the real response to exercise the client's
  /// stale-frame draining (Bug #2) and integrity-drop (Bug #3) paths.
  Future<void> _injectJunk(int seq) async {
    for (var i = 0; i < device.staleFramesBeforeResponse; i++) {
      if (device.version >= 3.5) {
        await _send6699(seq + 0x77, kDpQuery, Uint8List(0));
      } else {
        await _send55aa(seq + 0x77, kDpQuery, Uint8List(0));
      }
    }
    for (var i = 0; i < device.corruptFramesBeforeResponse; i++) {
      if (device.version >= 3.5) {
        final frame = await _build6699(seq + 0x77, kDpQuery, Uint8List(0));
        // Tamper with the GCM tag so decryption must fail.
        frame[frame.length - 5] ^= 0xFF;
        socket.add(frame);
      } else {
        final frame = await _build55aa(seq + 0x77, kDpQuery, Uint8List(0));
        // Tamper with the CRC bytes.
        frame[frame.length - 6] ^= 0xFF;
        socket.add(frame);
      }
    }
    await socket.flush();
  }

  Future<void> _send55aa(int seq, int cmd, Uint8List payload) async {
    socket.add(await _build55aa(seq, cmd, payload));
    await socket.flush();
  }

  Future<Uint8List> _build55aa(int seq, int cmd, Uint8List payload) async {
    final endFmtSize = device.version >= 3.4 ? 36 : 8;
    final msgLen = payload.length + endFmtSize;
    final header = ByteData(16)
      ..setUint32(0, 0x000055AA, Endian.big)
      ..setUint32(4, seq, Endian.big)
      ..setUint32(8, cmd, Endian.big)
      ..setUint32(12, msgLen, Endian.big);
    final out = BytesBuilder();
    out.add(header.buffer.asUint8List());
    out.add(payload);
    final body = out.toBytes();
    if (device.version >= 3.4) {
      out.add(device._hmac(
        Uint8List.fromList(_sessionKey.codeUnits),
        body,
      ));
    } else {
      final crcBytes =
          ByteData(4)..setUint32(0, FakeTuyaDevice.crc32(body), Endian.big);
      out.add(crcBytes.buffer.asUint8List());
    }
    out.add([0x00, 0x00, 0xAA, 0x55]);
    return out.toBytes();
  }

  Future<void> _send6699(int seq, int cmd, Uint8List plain) async {
    socket.add(await _build6699(seq, cmd, plain));
    await socket.flush();
  }

  Future<Uint8List> _build6699(int seq, int cmd, Uint8List plain) async {
    final iv = device.randomBytes(12);
    final cipher = AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
    // msgLen covers iv‖ct‖tag (12 + plain + 16). It must be set BEFORE
    // encryption: the GCM AAD is header bytes 4..18, which include it.
    final msgLen = 12 + plain.length + 16;
    final header = ByteData(18)
      ..setUint32(0, 0x00006699, Endian.big)
      ..setUint16(4, 0, Endian.big)
      ..setUint32(6, seq, Endian.big)
      ..setUint32(10, cmd, Endian.big)
      ..setUint32(14, msgLen, Endian.big);
    final headerBytes = header.buffer.asUint8List();
    final aad = headerBytes.sublist(4);
    // tinytuya returns nonce‖ct‖tag; wire layout is iv‖ct‖tag, so the whole
    // encrypted blob goes on the wire.
    final encrypted = await cipher.encrypt(
      raw: plain,
      useBase64: false,
      usePad: false,
      useIv: true,
      iv: iv,
      header: aad,
    ) as Uint8List;
    final out = BytesBuilder();
    out.add(headerBytes);
    out.add(encrypted);
    out.add([0x00, 0x00, 0x99, 0x66]);
    return out.toBytes();
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _startsWith(Uint8List data, List<int> prefix, int offset) {
    if (data.length < offset + prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (data[offset + i] != prefix[i]) return false;
    }
    return true;
  }
}