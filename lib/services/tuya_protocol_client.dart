import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show visibleForTesting;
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

  /// Raw DPS key/value map reported by the bulb (helpful for discovering
  /// firmware-specific DPs such as countdown or power-on memory).
  final Map<String, dynamic>? rawDps;

  const BulbDpsSnapshot({
    this.isOn,
    this.mode,
    this.brightnessPercent,
    this.cctPercent,
    this.rgb,
    this.hsv,
    this.bulbType,
    this.rawDps,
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

/// Why the most recent LAN exchange with a bulb failed.
enum TuyaFailureKind {
  /// No TCP route / timeout — the device did not answer on the saved IP.
  unreachable,

  /// The device answered but rejected our credentials (bad local key, or a
  /// failed v3.4/v3.5 session-key negotiation HMAC).
  authFailed,
}

/// Optional live diagnostics surface for the settings Diagnostics panel.
///
/// Kept separate from [TuyaBulbClient] so the core transport interface stays
/// small and test doubles only opt in when they want to exercise the
/// diagnostics-driven UI paths.
abstract interface class TuyaClientDiagnostics {
  /// Why the most recent exchange failed; null when healthy or unknown.
  TuyaFailureKind? get lastFailure;

  /// Device retcode parsed from the last 55AA response frame (0 = success),
  /// or null when unavailable (6699 frames, no response yet).
  int? get lastRetcode;

  /// Current DP role→ID map used to build commands (e.g. switch→'20').
  Map<String, dynamic> get dpMap;

  /// Raw DPS map from the most recent status response, or null if none yet.
  Map<String, dynamic>? get lastRawDps;
}

/// Production Tuya LAN client supporting v3.1-v3.5 (AES-128-GCM for v3.5).
///
/// Uses `tinytuya: ^0.1.1` for [BulbDevice] DP schema detection (`A`/`B`/`C`),
/// hex/HSV color encoding, [AESCipher], [Device.generatePayload], and UDP
/// [deviceScan], while managing a serialized persistent socket window and
/// avoiding the double-`dps` wrapping in `tinytuya` 0.1.1 `setMultipleValues`.
class LiveTuyaBulbClient implements TuyaBulbClient, TuyaClientDiagnostics {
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
  static bool _udpScanActive = false;

  late LightDeviceConfig _config;
  late BulbDevice _bulbHelper;

  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  final List<int> _rxBuffer = [];
  final List<Completer<void>> _rxWaiters = [];

  /// Set when the peer closed the current socket; lets [_recvExact] fail fast
  /// instead of playing retry games against a dead stream.
  bool _peerClosed = false;

  Completer<void>? _mutex;
  Timer? _idleCloseTimer;
  Future<String?>? _inFlightDiscovery;

  int _seqno = 1;
  late String _sessionKey;
  Uint8List? _localNonce;
  Uint8List? _remoteNonce;
  bool _sessionNegotiated = false;

  TuyaFailureKind? _lastFailure;
  int? _lastRetcode;
  Map<String, dynamic>? _lastRawDps;

  @override
  TuyaFailureKind? get lastFailure => _lastFailure;

  @override
  int? get lastRetcode => _lastRetcode;

  @override
  Map<String, dynamic> get dpMap =>
      Map<String, dynamic>.unmodifiable(_bulbHelper.dpset);

  @override
  Map<String, dynamic>? get lastRawDps => _lastRawDps;

  final Duration connectionTimeout;
  final Duration idleSocketTtl;

  /// TCP port to connect to (Tuya LAN default 6668). Overridable for tests
  /// that run a fake device on an ephemeral loopback port.
  final int port;

  /// Per-frame wait window used while draining stale/corrupt frames that
  /// arrive ahead of the real response (Bug #2/#3). Kept short for snappy
  /// real-hardware behaviour; tests running under parallel load can widen it
  /// to avoid CPU-starvation flakes.
  @visibleForTesting
  Duration staleDrainWindow = const Duration(milliseconds: 220);

  LiveTuyaBulbClient({
    required LightDeviceConfig config,
    this.connectionTimeout = const Duration(seconds: 2),
    this.idleSocketTtl = const Duration(milliseconds: 2500),
    this.port = tcpPort,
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
      _lastRawDps = null;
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
        expectJsonPayload: true,
      );
      if (response == null || response.containsKey('Error')) {
        return null;
      }
      try {
        return _parseSnapshot(response);
      } catch (_) {
        // Unexpected firmware payload shape: treat as "no status" rather than
        // letting the error escape as an unhandled async failure.
        return null;
      }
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
    final rawSnapshot = Map<String, dynamic>.unmodifiable(dps);
    _lastRawDps = rawSnapshot;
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

    final isOn =
        switchDp != null ? coerceBoolDp(dps[switchDp]) : null;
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
      rawDps: rawSnapshot,
    );
  }

  /// Coerces a switch DP value to bool. Some firmwares report the switch as
  /// int 0/1 (or numeric/string) instead of a JSON bool; a strict `as bool?`
  /// cast would throw and kill the whole status query.
  static bool? coerceBoolDp(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.toLowerCase().trim();
      if (lower == 'true') return true;
      if (lower == 'false') return false;
      final asNum = num.tryParse(lower);
      if (asNum != null) return asNum != 0;
    }
    return null;
  }

  @override
  Future<String?> discoverDeviceIp({int scanSeconds = 6}) {
    final active = _inFlightDiscovery;
    if (active != null) return active;
    final future = _discoverDeviceIpImpl(scanSeconds: scanSeconds);
    _inFlightDiscovery = future;
    future.whenComplete(() {
      if (identical(_inFlightDiscovery, future)) {
        _inFlightDiscovery = null;
      }
    });
    return future;
  }

  /// Automatic Zero-Touch IP Relocation:
  /// Runs Tuya UDP broadcast discovery AND a fast parallel TCP-6668 `/24`
  /// LAN sweep concurrently (handles Windows Wi-Fi / iOS APs where UDP
  /// broadcasts are dropped), returning as soon as either finds and verifies
  /// the target device matching `local_key`.
  Future<String?> _discoverDeviceIpImpl({int scanSeconds = 6}) async {
    final udpTime = scanSeconds.clamp(1, 2);
    final winner = Completer<String?>();
    var remainingBranches = 2;

    void finishBranch(String? ip) {
      if (ip != null && ip.isNotEmpty && !winner.isCompleted) {
        winner.complete(ip);
        return;
      }
      remainingBranches--;
      if (remainingBranches <= 0 && !winner.isCompleted) {
        winner.complete(null);
      }
    }

    unawaited(
      _udpScanMatchingIps(udpTime).then((ips) async {
        for (final ip in ips) {
          if (winner.isCompleted) return;
          final verified = await _verifyCandidateIp(ip);
          if (verified != null) {
            finishBranch(verified);
            return;
          }
        }
        finishBranch(null);
      }).catchError((_) => finishBranch(null)),
    );

    unawaited(
      _tcpDiscoverMatchingIp(
        preferredIp: _config.ip,
        isCancelled: () => winner.isCompleted,
      ).then(finishBranch).catchError((_) => finishBranch(null)),
    );

    return winner.future;
  }

  Future<List<String>> _udpScanMatchingIps(int scanTime) async {
    if (_udpScanActive) return const [];
    _udpScanActive = true;
    try {
      final found = await deviceScan(scanTime: scanTime, verbose: false);
      // Only filter by gwId when we have a real device ID; with a missing or
      // legacy-placeholder ID, accept any responder and let _verifyCandidateIp
      // (full local_key auth) be the authority.
      final filterByGwId = _config.hasTrustedDeviceId;
      final matches = <String>[];
      for (final d in found) {
        if (d.ip.isEmpty) continue;
        if (!filterByGwId) {
          matches.add(d.ip);
          continue;
        }
        final gwId = d.gwId ?? d.rawData['id']?.toString();
        if (gwId == _config.deviceId) {
          matches.add(d.ip);
        }
      }
      return matches;
    } catch (_) {
      // UDP bind on 6666/6667/7000 can throw or be blocked on Windows/iOS.
      return const [];
    } finally {
      _udpScanActive = false;
    }
  }

  Future<String?> _verifyCandidateIp(String candidateIp) async {
    final probe = LiveTuyaBulbClient(
      config: _config.copyWith(ip: candidateIp),
      connectionTimeout: const Duration(milliseconds: 1200),
      idleSocketTtl: const Duration(milliseconds: 500),
    );
    try {
      final snap = await probe.queryStatus();
      if (snap != null) return candidateIp;
    } catch (_) {
      // Wrong device / unauthenticated local_key / offline.
    } finally {
      await probe.dispose();
    }
    return null;
  }

  Future<String?> _tcpDiscoverMatchingIp({
    required String preferredIp,
    required bool Function() isCancelled,
  }) async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final prefixes = <String>[];
      final selfHostsByPrefix = <String, Set<int>>{};

      for (final iface in interfaces) {
        if (!isPrivateLanAdapterName(iface.name)) {
          continue;
        }
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!isPrivateLanIpv4(ip)) continue;
          final parts = ip.split('.');
          if (parts.length != 4) continue;
          final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
          if (!prefixes.contains(prefix)) {
            prefixes.add(prefix);
          }
          final host = int.tryParse(parts[3]);
          if (host != null) {
            selfHostsByPrefix.putIfAbsent(prefix, () => <int>{}).add(host);
          }
        }
      }

      // Order prefixes: preferredIp's subnet first, then 192.168.*, then others.
      prefixes.sort((a, b) {
        final aIs192 = a.startsWith('192.168.');
        final bIs192 = b.startsWith('192.168.');
        if (aIs192 != bIs192) return aIs192 ? -1 : 1;
        return 0;
      });
      final prefParts = preferredIp.split('.');
      if (prefParts.length == 4 && isPrivateLanIpv4(preferredIp)) {
        final prefPrefix = '${prefParts[0]}.${prefParts[1]}.${prefParts[2]}';
        if (prefixes.remove(prefPrefix)) {
          prefixes.insert(0, prefPrefix);
        }
      }

      // Scan and verify one /24 subnet at a time so primary LAN hits return fast
      // without waiting on secondary adapters.
      for (final prefix in prefixes) {
        if (isCancelled()) return null;
        final selfHosts = selfHostsByPrefix[prefix] ?? const <int>{};
        final candidates = <String>[
          for (var host = 1; host <= 254; host++)
            if (!selfHosts.contains(host)) '$prefix.$host',
        ];

        final hits = <String>[];
        const batchSize = 48;
        for (var i = 0; i < candidates.length; i += batchSize) {
          if (isCancelled()) return null;
          final slice = candidates.sublist(
            i,
            i + batchSize > candidates.length ? candidates.length : i + batchSize,
          );
          final batchResults = await Future.wait(slice.map(_probePort6668));
          for (final ip in batchResults) {
            if (ip != null) hits.add(ip);
          }
        }

        if (hits.isEmpty) continue;
        final ordered = <String>[
          ...hits.where((ip) => ip != preferredIp),
          if (hits.contains(preferredIp)) preferredIp,
        ];

        const verifyBatch = 4;
        for (var i = 0; i < ordered.length; i += verifyBatch) {
          if (isCancelled()) return null;
          final slice = ordered.sublist(
            i,
            i + verifyBatch > ordered.length ? ordered.length : i + verifyBatch,
          );
          final verified = await Future.wait(slice.map(_verifyCandidateIp));
          for (final ip in verified) {
            if (ip != null) return ip;
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _probePort6668(String ip) async {
    try {
      final socket = await Socket.connect(
        ip,
        tcpPort,
        timeout: const Duration(milliseconds: 350),
      );
      socket.destroy();
      return ip;
    } catch (_) {
      return null;
    }
  }

  /// Returns false for cellular, VPN, loopback, and virtual hypervisor adapters
  /// that do not carry direct smart-bulb LAN traffic.
  static bool isPrivateLanAdapterName(String ifaceName) {
    final lower = ifaceName.toLowerCase();
    const blockedTokens = <String>[
      'pdp_ip',
      'utun',
      'awdl',
      'llw',
      'bridge',
      'tailscale',
      'wireguard',
      'loopback',
      'vethernet',
      'wsl',
      'hyper-v',
      'vmware',
      'virtualbox',
      'vbox',
      'docker',
      'zerotier',
      'cloudflare',
      'warp',
      'nord',
      'mullvad',
      'proton',
      'openvpn',
      'bluetooth',
      'teredo',
      'isatap',
    ];
    for (final token in blockedTokens) {
      if (lower.contains(token)) return false;
    }
    if (lower.startsWith('tun') || lower.startsWith('tap')) {
      return false;
    }
    return true;
  }

  /// Returns whether [ip] is an RFC 1918 private IPv4 LAN address.
  static bool isPrivateLanIpv4(String ip) {
    final p = ip.split('.');
    if (p.length != 4) return false;
    final a = int.tryParse(p[0]) ?? -1;
    final b = int.tryParse(p[1]) ?? -1;
    if (a == 192 && b == 168) return true;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }

  Future<Map<String, dynamic>?> _sendAndDecodeWithRetry(
    _OutboundPacket payload, {
    bool expectJsonPayload = false,
    int attempt = 0,
  }) async {
    final hadSocket = _socket != null;
    try {
      await _ensureConnected();
      // _encodePacket assigns seq = _seqno++ internally; capture the value it
      // will use so inbound frames can be correlated (Bug #2).
      final sentSeq = _seqno;
      final packet = await _encodePacket(payload);
      _rxBuffer.clear();
      _socket!.add(packet);
      await _socket!.flush();

      final frame = await _readResponseFrame(
        sentSeq,
        expectJsonPayload: expectJsonPayload,
      );
      final retcode = frame.retcode;
      if (retcode != null) {
        _lastRetcode = retcode;
      }

      if (frame.payload.isEmpty) {
        _lastFailure = null;
        return {'success': true};
      }
      final decoded = await _decodePayload(frame.payload);
      if (!expectJsonPayload && decoded.isEmpty) {
        _lastFailure = null;
        return {'success': true};
      }
      _lastFailure = null;
      return decoded;
    } catch (err) {
      await _closeSocketSafe();
      // Phase 4: remember *why* the exchange failed so the UI can tell
      // "wrong local key" apart from "device unreachable". Only dedicated
      // TuyaAuthExceptions (device actively rejected our credentials) count as
      // auth failures — tinytuya's DecodeError *extends* TinyTuyaException, so
      // keying off that family would mislabel ordinary timeouts as wrong-key.
      _lastFailure = err is TuyaAuthException
          ? TuyaFailureKind.authFailed
          : TuyaFailureKind.unreachable;
      // Only retry once when an existing persistent socket dropped mid-flight;
      // fresh connection timeouts fail fast so Zero-Touch IP Relocation begins immediately.
      if (attempt < 1 && hadSocket) {
        return _sendAndDecodeWithRetry(
          payload,
          expectJsonPayload: expectJsonPayload,
          attempt: attempt + 1,
        );
      }
      return null;
    }
  }

  /// Reads one response frame, tolerating stale (seqno-mismatch), corrupt
  /// (CRC/HMAC/GCM failure), and unsolicited frames — dropping each and
  /// reading the next, bounded. Tolerant fallback: if the device never echoes
  /// a matching seqno, the first plausible frame is still returned.
  Future<_TuyaFrame> _readResponseFrame(
    int sentSeq, {
    required bool expectJsonPayload,
  }) async {
    _TuyaFrame? best;
    for (var i = 0; i < 4; i++) {
      _TuyaFrame frame;
      try {
        frame = await _readFrame(
          readTimeout: i == 0 ? null : staleDrainWindow,
        );
      } on FrameIntegrityError {
        // Corrupt frame: drop it and wait for the next one (Bug #3).
        continue;
      } catch (_) {
        // Timeout/decode hiccup mid-drain — e.g. a firmware that never echoes
        // our seqno and sent a single status frame. Fall through to the
        // tolerant fallback below instead of failing the whole exchange.
        break;
      }

      // Devices that don't echo seqno report 0 — accept those.
      if (frame.seqno == 0 || frame.seqno == sentSeq) {
        final matched = frame;
        if (expectJsonPayload && matched.payload.isEmpty) {
          // Some firmwares answer queries with an empty ack frame first, then
          // the real payload — give it one short chance to arrive.
          try {
            final followUp = await _readFrame(
              readTimeout: const Duration(milliseconds: 220),
            );
            if (followUp.seqno == 0 || followUp.seqno == sentSeq) {
              return followUp;
            }
          } catch (_) {
            // Keep the initial empty frame if no follow-up status arrives.
          }
        }
        return matched;
      }

      // Stale/unsolicited frame: remember as last resort, keep draining.
      best ??= frame;
    }
    final fallback = best;
    if (fallback == null) {
      throw DecodeError('No intact response frame received');
    }
    return fallback;
  }

  Future<void> _ensureConnected() async {
    if (_socket != null) return;
    if (_config.version > 3.1 && _config.localKey.length < 16) {
      throw TuyaAuthException('Invalid local key length');
    }

    _sessionKey = _config.localKey;
    _sessionNegotiated = false;

    _socket = await Socket.connect(
      _config.ip,
      port,
      timeout: connectionTimeout,
    );
    _socket!.setOption(SocketOption.tcpNoDelay, true);
    _peerClosed = false;

    final sock = _socket!;
    _subscription = sock.listen(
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
      onDone: () {
        // Ignore a stale close from a socket we already replaced.
        if (!identical(_socket, sock)) return;
        _peerClosed = true;
        _wakeWaiters();
      },
      cancelOnError: false,
    );

    if (_config.version >= 3.4 && !_sessionNegotiated) {
      final bool ok;
      try {
        ok = await _negotiateSessionKey();
      } catch (e) {
        await _closeSocketSafe();
        if (_isPeerRejection(e)) {
          // Device actively dropped us mid-handshake → wrong local key.
          throw TuyaAuthException('Session key negotiation failed: $e');
        }
        // Silent/slow device (power-save Wi-Fi, flaky LAN): keep the original
        // error so it classifies as unreachable — never a false "Wrong local
        // key" for a correct key (Phase 4.1 hotfix).
        rethrow;
      }
      if (!ok) {
        await _closeSocketSafe();
        throw TuyaAuthException('Session key negotiation failed');
      }
      _sessionNegotiated = true;
    }
  }

  /// A peer reset/close during the handshake means the device rejected our
  /// credentials. A silent timeout does not — it may just be a slow, asleep
  /// bulb that still has the correct key.
  static bool _isPeerRejection(Object e) {
    if (e is SocketException) return true;
    return e is DecodeError &&
        e.message.contains('Connection closed by device');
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
    final expectedHmac = hmacSha256(_config.localKey, _localNonce!);
    final receivedHmac = payload.sublist(offset + 16, offset + 48);
    if (!_bytesEqual(expectedHmac, receivedHmac)) return false;

    final step3Hmac = hmacSha256(_config.localKey, _remoteNonce!);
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
      // Random per-message GCM IV (Bug #4): tinytuya's default derives the IV
      // from a timestamp, which can repeat; the receiver reads the IV from the
      // frame prefix, so the wire format is unchanged.
      final rng = math.Random.secure();
      final iv =
          Uint8List.fromList(List<int>.generate(12, (_) => rng.nextInt(256)));
      final encrypted = await cipher.encrypt(
        raw: payload,
        useBase64: false,
        usePad: false,
        useIv: true,
        iv: iv,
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
        final crc = crc32(body);
        final crcBytes = ByteData(4)..setUint32(0, crc, Endian.big);
        out.add(crcBytes.buffer.asUint8List());
      }
      out.add([0x00, 0x00, 0xAA, 0x55]);
    }

    return out.toBytes();
  }

  Future<_TuyaFrame> _readFrame({Duration? readTimeout}) async {
    const minLen = 20;
    var data = await _recvExact(minLen, timeout: readTimeout);

    var off55 = findPattern(data, _prefix55aaBytes);
    var off66 = findPattern(data, _prefix6699Bytes);

    while (off55 != 0 && off66 != 0) {
      if (off55 < 0 && off66 < 0) {
        data = Uint8List.fromList([
          ...data.sublist(data.length - 3),
          ...await _recvExact(minLen - 3, timeout: readTimeout),
        ]);
      } else {
        final off = off66 >= 0 ? off66 : off55;
        data = Uint8List.fromList([
          ...data.sublist(off),
          ...await _recvExact(minLen - (data.length - off), timeout: readTimeout),
        ]);
      }
      off55 = findPattern(data, _prefix55aaBytes);
      off66 = findPattern(data, _prefix6699Bytes);
    }

    final is6699 = off66 == 0;
    final headerBd = ByteData.sublistView(data);
    final int cmd;
    final int seqno;
    final int payloadLen;
    final int totalLen;

    if (is6699) {
      seqno = headerBd.getUint32(6, Endian.big);
      cmd = headerBd.getUint32(10, Endian.big);
      payloadLen = headerBd.getUint32(14, Endian.big);
      totalLen = payloadLen + 18 + 4;
    } else {
      seqno = headerBd.getUint32(4, Endian.big);
      cmd = headerBd.getUint32(8, Endian.big);
      payloadLen = headerBd.getUint32(12, Endian.big);
      totalLen = payloadLen + 16;
    }

    if (payloadLen > 4096) {
      throw DecodeError('Invalid Tuya frame length: $payloadLen');
    }

    final remaining = totalLen - data.length;
    if (remaining > 0) {
      data = Uint8List.fromList([
        ...data,
        ...await _recvExact(remaining, timeout: readTimeout),
      ]);
    }

    if (is6699) {
      // Suffix check (Bug #3): frame must end with 00 00 99 66.
      if (!_startsWithAt(data, const [0x00, 0x00, 0x99, 0x66], totalLen - 4)) {
        throw const FrameIntegrityError('bad 6699 suffix');
      }
      final encPayload = data.sublist(18, totalLen - 4);
      if (encPayload.length < 28) {
        throw const FrameIntegrityError('6699 payload too short');
      }
      final iv = encPayload.sublist(0, 12);
      final body = encPayload.sublist(12);
      final tag = body.sublist(body.length - 16);
      final ciphertext = body.sublist(0, body.length - 16);
      final aad = data.sublist(4, 18);

      final cipher = AESCipher(Uint8List.fromList(_sessionKey.codeUnits));
      Uint8List plain;
      try {
        plain = await cipher.decrypt(
          enc: ciphertext,
          useBase64: false,
          decodeText: false,
          useIv: true,
          iv: iv,
          header: aad,
          tag: tag,
        ) as Uint8List;
      } catch (_) {
        // GCM tag mismatch: route to drop-and-read-next instead of failing
        // the whole command (Bug #3).
        throw const FrameIntegrityError('6699 GCM tag mismatch');
      }

      if (plain.length > 4 && plain[0] != 0x7B && plain[4] == 0x7B) {
        plain = plain.sublist(4);
      }
      return _TuyaFrame(cmd: cmd, payload: plain, seqno: seqno);
    } else {
      final hmacKey = _config.version >= 3.4
          ? Uint8List.fromList(_sessionKey.codeUnits)
          : null;
      final endFmtSize = hmacKey != null ? 36 : 8;
      if (payloadLen < endFmtSize) {
        throw const FrameIntegrityError('55AA payload shorter than end format');
      }
      // Suffix check (Bug #3): frame must end with 00 00 AA 55.
      if (!_startsWithAt(
          data, const [0x00, 0x00, 0xAA, 0x55], totalLen - 4)) {
        throw const FrameIntegrityError('bad 55AA suffix');
      }
      // CRC32 / HMAC verification over header+payload minus the end format
      // (matches Python tinytuya `unpack_message` crc_good semantics).
      final crcStart = 16 + payloadLen - endFmtSize;
      final bodyBytes = data.sublist(0, crcStart);
      final expected =
          data.sublist(crcStart, crcStart + (hmacKey != null ? 32 : 4));
      final Uint8List actual;
      if (hmacKey != null) {
        actual = hmacSha256(_sessionKey, bodyBytes);
      } else {
        actual = (ByteData(4)
              ..setUint32(0, crc32(bodyBytes), Endian.big))
            .buffer
            .asUint8List();
      }
      if (!_bytesEqual(expected, actual)) {
        throw FrameIntegrityError(
          hmacKey != null ? '55AA HMAC mismatch' : '55AA CRC32 mismatch',
        );
      }
      var retcodeLen = 0;
      int? retcode;
      if (data[16] != 0x7B) {
        retcodeLen = 4;
        if (data.length >= 20) {
          retcode =
              ByteData.sublistView(data, 16, 20).getUint32(0, Endian.big);
        }
      }
      final start = 16 + retcodeLen;
      final end = 16 + payloadLen - endFmtSize;
      final plain = end > start ? data.sublist(start, end) : Uint8List(0);
      return _TuyaFrame(
        cmd: cmd,
        payload: plain,
        seqno: seqno,
        retcode: retcode,
      );
    }
  }

  Future<Map<String, dynamic>> _decodePayload(Uint8List payload) async {
    var data = payload;
    if (data.isEmpty || data.every((b) => b == 0)) {
      return {};
    }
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

  Future<Uint8List> _recvExact(int length, {Duration? timeout}) async {
    final result = <int>[];
    var tries = timeout != null ? 1 : 2;
    final effectiveTimeout = timeout ?? connectionTimeout;
    while (result.length < length) {
      if (_rxBuffer.isEmpty) {
        if (_peerClosed) {
          throw DecodeError('Connection closed by device');
        }
        final waiter = Completer<void>();
        _rxWaiters.add(waiter);
        try {
          await waiter.future.timeout(effectiveTimeout);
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
          if (_peerClosed) {
            throw DecodeError('Connection closed by device');
          }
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

  /// HMAC-SHA256 used by the v3.4/v3.5 handshake and frame MACs.
  static Uint8List hmacSha256(String key, Uint8List data) {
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

  /// First index of [pattern] in [data], or -1.
  static int findPattern(Uint8List data, List<int> pattern) {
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

  /// Standard CRC-32 (polynomial 0xEDB88320), as used by Tuya 55AA frames.
  static int crc32(Uint8List data) {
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
  final int seqno;
  final Uint8List payload;

  /// Device retcode parsed from 55AA frames (null for 6699 frames and when
  /// the payload starts directly with '{').
  final int? retcode;

  const _TuyaFrame({
    required this.cmd,
    required this.payload,
    this.seqno = 0,
    this.retcode,
  });
}

/// Thrown when an inbound frame fails integrity checks (bad suffix, CRC32,
/// HMAC, or GCM tag). Callers should drop the frame and read the next one
/// rather than failing the whole command.
class FrameIntegrityError implements Exception {
  final String reason;
  const FrameIntegrityError(this.reason);
  @override
  String toString() => 'FrameIntegrityError: $reason';
}

/// Raised when the device actively rejects our credentials (bad local key,
/// handshake drop).
///
/// Deliberately *not* a tinytuya `TinyTuyaException` subclass: tinytuya's
/// `DecodeError` also extends `TinyTuyaException`, so failure classification
/// keys off this dedicated type — otherwise ordinary timeouts would be
/// mislabelled as "wrong local key" (Phase 4.1 hotfix).
class TuyaAuthException implements Exception {
  final String message;
  TuyaAuthException(this.message);
  @override
  String toString() => 'TuyaAuthException: $message';
}
