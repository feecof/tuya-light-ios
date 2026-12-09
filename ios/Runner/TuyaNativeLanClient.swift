import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Network

enum TuyaNativeError: LocalizedError {
    case notConfigured
    case invalidLocalKey
    case unreachable
    case authFailed
    case invalidColor(String)
    case invalidWhiteShade(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Room Light isn't configured yet. Open the app once to import your local key."
        case .invalidLocalKey:
            return "The saved local key is invalid. Check Setup in the Room Light app."
        case .unreachable:
            return "Could not reach the light on your Wi-Fi network."
        case .authFailed:
            return "The light rejected the saved local key."
        case .invalidColor(let text):
            return "Could not understand color \"\(text)\". Try a color name like red, lavender, teal, or #FF6B2B."
        case .invalidWhiteShade(let text):
            return "Could not understand white shade \"\(text)\". Try warm glow, candle, 3000K, daylight, or 0–100%."
        }
    }
}

struct TuyaRgbColor {
    let r: Int
    let g: Int
    let b: Int
}

enum TuyaColorParser {
    private static let namedColors: [String: TuyaRgbColor] = [
        "red": TuyaRgbColor(r: 255, g: 30, b: 30),
        "crimson": TuyaRgbColor(r: 220, g: 20, b: 60),
        "ember": TuyaRgbColor(r: 255, g: 107, b: 43),
        "sunset": TuyaRgbColor(r: 255, g: 138, b: 101),
        "sunset peach": TuyaRgbColor(r: 255, g: 138, b: 101),
        "peach": TuyaRgbColor(r: 255, g: 160, b: 122),
        "coral": TuyaRgbColor(r: 255, g: 112, b: 82),
        "orange": TuyaRgbColor(r: 255, g: 120, b: 0),
        "amber": TuyaRgbColor(r: 255, g: 147, b: 41),
        "candle": TuyaRgbColor(r: 255, g: 147, b: 41),
        "gold": TuyaRgbColor(r: 255, g: 185, b: 56),
        "warm gold": TuyaRgbColor(r: 255, g: 179, b: 71),
        "yellow": TuyaRgbColor(r: 255, g: 225, b: 30),
        "lime": TuyaRgbColor(r: 164, g: 235, b: 52),
        "green": TuyaRgbColor(r: 40, g: 215, b: 90),
        "sage": TuyaRgbColor(r: 73, g: 160, b: 120),
        "sage mist": TuyaRgbColor(r: 73, g: 160, b: 120),
        "mint": TuyaRgbColor(r: 92, g: 224, b: 165),
        "teal": TuyaRgbColor(r: 25, g: 185, b: 175),
        "cyan": TuyaRgbColor(r: 40, g: 215, b: 245),
        "aqua": TuyaRgbColor(r: 40, g: 215, b: 245),
        "sky": TuyaRgbColor(r: 95, g: 185, b: 255),
        "sky blue": TuyaRgbColor(r: 95, g: 185, b: 255),
        "blue": TuyaRgbColor(r: 45, g: 115, b: 245),
        "deep ocean": TuyaRgbColor(r: 45, g: 111, b: 168),
        "ocean": TuyaRgbColor(r: 45, g: 111, b: 168),
        "navy": TuyaRgbColor(r: 35, g: 65, b: 175),
        "indigo": TuyaRgbColor(r: 95, g: 65, b: 225),
        "purple": TuyaRgbColor(r: 160, g: 75, b: 245),
        "violet": TuyaRgbColor(r: 155, g: 105, b: 240),
        "lavender": TuyaRgbColor(r: 155, g: 126, b: 222),
        "soft lavender": TuyaRgbColor(r: 155, g: 126, b: 222),
        "magenta": TuyaRgbColor(r: 235, g: 55, b: 185),
        "pink": TuyaRgbColor(r: 255, g: 105, b: 170),
        "rose": TuyaRgbColor(r: 217, g: 107, b: 138),
        "dusty rose": TuyaRgbColor(r: 217, g: 107, b: 138),
    ]

    static func parseColor(_ raw: String) -> TuyaRgbColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }

        let hexClean = trimmed.replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: " ", with: "")
        if hexClean.count == 6, let val = Int(hexClean, radix: 16) {
            return TuyaRgbColor(
                r: (val >> 16) & 0xFF,
                g: (val >> 8) & 0xFF,
                b: val & 0xFF
            )
        }

        let lower = trimmed.lowercased()
            .replacingOccurrences(of: "-", with: " ")
        if let exact = namedColors[lower] {
            return exact
        }
        // Substring match so phrases like "soft blue" or "dark red" still resolve cleanly.
        for (name, color) in namedColors where lower.contains(name) {
            return color
        }
        return nil
    }

    /// Parses white shade strings ("warm glow", "2700K", "4500", "25%", "daylight").
    /// Returns `(cctPercent, isCandleAssist)`.
    static func parseWhiteShade(_ raw: String) -> (cctPercent: Int, isCandleAssist: Bool)? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return nil }

        if lower.contains("candle") || lower.contains("2000") {
            return (0, true)
        }
        if lower.contains("max warm") || lower.contains("warmest") {
            return (0, false)
        }
        if lower.contains("warm glow") {
            return (14, false)
        }
        if lower.contains("eggshell") {
            return (26, false)
        }
        if lower.contains("linen") {
            return (40, false)
        }
        if lower.contains("neutral") {
            return (55, false)
        }
        if lower.contains("daylight") || lower.contains("coolest") || lower.contains("bright white") {
            return (100, false)
        }
        if lower.contains("cool") {
            return (80, false)
        }
        if lower.contains("soft") || lower.contains("warm") || lower.contains("cozy") {
            return (14, false)
        }

        // Numeric Kelvin (2700..6500) or percentage (0..100).
        let digits = lower.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        if let num = Int(digits) {
            if num >= 2000 && num <= 7000 {
                let pct = Int(((Double(num) - 2700.0) / 3800.0 * 100.0).rounded())
                return (max(0, min(100, pct)), false)
            }
            if num >= 0 && num <= 100 {
                return (num, false)
            }
        }
        return nil
    }

    static func scaleByBrightness(_ color: TuyaRgbColor, brightnessPercent: Int) -> TuyaRgbColor {
        let hsv = rgbToHsv(r: Double(color.r) / 255.0, g: Double(color.g) / 255.0, b: Double(color.b) / 255.0)
        let v = max(0.01, Double(max(1, min(100, brightnessPercent))) / 100.0)
        let rgb = hsvToRgb(h: hsv.h, s: hsv.s, v: v)
        return TuyaRgbColor(
            r: max(0, min(255, Int((rgb.r * 255.0).rounded()))),
            g: max(0, min(255, Int((rgb.g * 255.0).rounded()))),
            b: max(0, min(255, Int((rgb.b * 255.0).rounded())))
        )
    }

    static func rgbToHexvalue(r: Int, g: Int, b: Int, hexFormat: String) -> String {
        let rc = max(0, min(255, r))
        let gc = max(0, min(255, g))
        let bc = max(0, min(255, b))
        let hsv = rgbToHsv(r: Double(rc) / 255.0, g: Double(gc) / 255.0, b: Double(bc) / 255.0)
        if hexFormat == "rgb8" {
            let h = Int(hsv.h * 360.0)
            let s = Int(hsv.s * 255.0)
            let v = Int(hsv.v * 255.0)
            return String(format: "%02x%02x%02x%04x%02x%02x", rc, gc, bc, h, s, v)
        }
        let h = Int(hsv.h * 360.0)
        let s = Int(hsv.s * 1000.0)
        let v = Int(hsv.v * 1000.0)
        return String(format: "%04x%04x%04x", h, s, v)
    }

    private static func rgbToHsv(r: Double, g: Double, b: Double) -> (h: Double, s: Double, v: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        var h = 0.0
        if delta > 0 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                h = ((b - r) / delta) + 2.0
            } else {
                h = ((r - g) / delta) + 4.0
            }
            h /= 6.0
            if h < 0 { h += 1.0 }
        }
        let s = maxC == 0 ? 0.0 : delta / maxC
        return (h, s, maxC)
    }

    private static func hsvToRgb(h: Double, s: Double, v: Double) -> (r: Double, g: Double, b: Double) {
        if s <= 0 { return (v, v, v) }
        let hh = (h.truncatingRemainder(dividingBy: 1.0) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
        let i = Int(floor(hh))
        let f = hh - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - s * f)
        let t = v * (1.0 - s * (1.0 - f))
        switch i % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}

/// Thread-safe one-shot continuation helper for NWConnection callbacks.
private final class OnceContinuation<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(throwing: error)
    }
}

struct TuyaDpLayout {
    let type: String
    let switchDp: String
    let modeDp: String?
    let brightDp: String
    let cctDp: String
    let colourDp: String?
    let valueMin: Int
    let valueMax: Int
    let hexFormat: String

    static func forType(_ bulbType: String?) -> TuyaDpLayout {
        switch bulbType {
        case "A":
            return TuyaDpLayout(
                type: "A",
                switchDp: "1",
                modeDp: "2",
                brightDp: "3",
                cctDp: "4",
                colourDp: "5",
                valueMin: 25,
                valueMax: 255,
                hexFormat: "rgb8"
            )
        case "C":
            return TuyaDpLayout(
                type: "C",
                switchDp: "1",
                modeDp: nil,
                brightDp: "2",
                cctDp: "3",
                colourDp: nil,
                valueMin: 25,
                valueMax: 255,
                hexFormat: "rgb8"
            )
        default:
            return TuyaDpLayout(
                type: "B",
                switchDp: "20",
                modeDp: "21",
                brightDp: "22",
                cctDp: "23",
                colourDp: "24",
                valueMin: 10,
                valueMax: 1000,
                hexFormat: "hsv16"
            )
        }
    }

    static func detect(from dps: [String: Any]) -> TuyaDpLayout {
        if dps["20"] != nil || dps["21"] != nil || dps["22"] != nil {
            return .forType("B")
        }
        if dps["1"] != nil && dps["2"] is String {
            return .forType("A")
        }
        if dps["1"] != nil && dps["2"] is NSNumber {
            return .forType("C")
        }
        return .forType("B")
    }
}

/// Self-contained Tuya LAN client (v3.1-v3.5) for iOS Siri AppIntents so voice
/// commands run in the background without starting the Flutter engine.
final class TuyaNativeLanClient: @unchecked Sendable {
    private static let cmdSessStart: UInt32 = 3
    private static let cmdSessResp: UInt32 = 4
    private static let cmdSessFinish: UInt32 = 5
    private static let cmdControl: UInt32 = 7
    private static let cmdDpQuery: UInt32 = 10
    private static let cmdControlNew: UInt32 = 13
    private static let cmdDpQueryNew: UInt32 = 16
    private static let noHeaderCmds: Set<UInt32> = [10, 16, 18, 9, 3, 4, 5, 64]

    private var config: NativeDeviceConfig
    private var seqno: UInt32 = 1
    private var sessionKey: Data

    init(config: NativeDeviceConfig) throws {
        guard let keyData = config.localKey.data(using: .utf8),
              config.version <= 3.1 || keyData.count >= 16 else {
            throw TuyaNativeError.invalidLocalKey
        }
        self.config = config
        self.sessionKey = Data(keyData.prefix(16))
    }

    // MARK: - High-level Actions

    static func executeWithStoredConfig(
        _ action: (TuyaNativeLanClient, TuyaDpLayout) async throws -> Void
    ) async throws {
        guard var config = TuyaNativeStore.shared.loadDeviceConfig(),
              !config.localKey.isEmpty else {
            throw TuyaNativeError.notConfigured
        }

        if !config.ip.isEmpty {
            do {
                let client = try TuyaNativeLanClient(config: config)
                try await action(client, TuyaDpLayout.forType(config.bulbType))
                return
            } catch TuyaNativeError.authFailed {
                throw TuyaNativeError.authFailed
            } catch {
                // Fall through to LAN discovery if saved IP timed out.
            }
        }

        guard let foundIp = await discoverDeviceIp(config: config) else {
            throw TuyaNativeError.unreachable
        }
        config.ip = foundIp
        let client = try TuyaNativeLanClient(config: config)
        if let dps = try? await client.queryStatus() {
            config.bulbType = TuyaDpLayout.detect(from: dps).type
        }
        TuyaNativeStore.shared.saveDeviceConfig(config)
        try await action(client, TuyaDpLayout.forType(config.bulbType))
    }

    func queryStatus() async throws -> [String: Any] {
        let conn = try await connectAndNegotiate(timeout: 2.0)
        defer { conn.cancel() }

        let (cmd, jsonObj): (UInt32, [String: Any])
        if config.version >= 3.4 {
            cmd = Self.cmdDpQueryNew
            jsonObj = [:]
        } else {
            cmd = Self.cmdDpQuery
            let ts = String(Int(Date().timeIntervalSince1970))
            jsonObj = [
                "gwId": config.deviceId,
                "devId": config.deviceId,
                "uid": config.deviceId,
                "t": ts,
            ]
        }
        let body = try JSONSerialization.data(withJSONObject: jsonObj)
        let resp = try await sendAndReceive(conn: conn, cmd: cmd, payload: body, expectJson: true)
        if let dps = resp["dps"] as? [String: Any] {
            return dps
        }
        if let data = resp["data"] as? [String: Any],
           let dps = data["dps"] as? [String: Any] {
            return dps
        }
        return [:]
    }

    func setPower(_ on: Bool, layout: TuyaDpLayout) async throws {
        try await sendControl(dps: [layout.switchDp: on])
    }

    func setWhite(brightnessPercent: Int, cctPercent: Int, layout: TuyaDpLayout) async throws {
        let bPct = max(1, min(100, brightnessPercent))
        let cPct = max(0, min(100, cctPercent))
        let rawB = max(layout.valueMin, Int((Double(layout.valueMax) * Double(bPct) / 100.0).rounded()))
        let rawC = max(0, min(layout.valueMax, Int((Double(layout.valueMax) * Double(cPct) / 100.0).rounded())))

        var dps: [String: Any] = [
            layout.switchDp: true,
            layout.brightDp: rawB,
            layout.cctDp: rawC,
        ]
        if let modeDp = layout.modeDp {
            dps[modeDp] = "white"
        }
        try await sendControl(dps: dps)
    }

    func setColor(r: Int, g: Int, b: Int, layout: TuyaDpLayout) async throws {
        guard let colourDp = layout.colourDp else {
            try await setWhite(brightnessPercent: 70, cctPercent: 14, layout: layout)
            return
        }
        let hexVal = TuyaColorParser.rgbToHexvalue(r: r, g: g, b: b, hexFormat: layout.hexFormat)
        var dps: [String: Any] = [
            layout.switchDp: true,
            colourDp: hexVal,
        ]
        if let modeDp = layout.modeDp {
            dps[modeDp] = "colour"
        }
        try await sendControl(dps: dps)
    }

    func setBrightness(_ brightnessPercent: Int, layout: TuyaDpLayout) async throws {
        let bPct = max(1, min(100, brightnessPercent))
        let currentDps = (try? await queryStatus()) ?? [:]
        let detected = currentDps.isEmpty ? layout : TuyaDpLayout.detect(from: currentDps)
        let mode = detected.modeDp.flatMap { currentDps[$0] as? String } ?? "white"
        if mode == "colour",
           let colourDp = detected.colourDp,
           let hex = currentDps[colourDp] as? String,
           let rgb = Self.hexToRgb(hex, format: detected.hexFormat) {
            let scaled = TuyaColorParser.scaleByBrightness(rgb, brightnessPercent: bPct)
            try await setColor(r: scaled.r, g: scaled.g, b: scaled.b, layout: detected)
            return
        }
        var cctPct = 14
        if let rawC = currentDps[detected.cctDp] as? NSNumber, detected.valueMax > 0 {
            cctPct = max(0, min(100, Int((rawC.doubleValue / Double(detected.valueMax) * 100.0).rounded())))
        }
        try await setWhite(brightnessPercent: bPct, cctPercent: cctPct, layout: detected)
    }

    func togglePower(layout: TuyaDpLayout) async throws -> Bool {
        let dps = try await queryStatus()
        let detected = dps.isEmpty ? layout : TuyaDpLayout.detect(from: dps)
        let currentlyOn = Self.coerceBool(dps[detected.switchDp]) ?? false
        let nextOn = !currentlyOn
        try await setPower(nextOn, layout: detected)
        return nextOn
    }

    // MARK: - Control & Transport

    private func sendControl(dps: [String: Any]) async throws {
        let conn = try await connectAndNegotiate(timeout: 2.0)
        defer { conn.cancel() }

        let nowSec = Int(Date().timeIntervalSince1970)
        let (cmd, payloadObj): (UInt32, [String: Any])
        if config.version >= 3.4 {
            cmd = Self.cmdControlNew
            payloadObj = [
                "protocol": 5,
                "t": nowSec,
                "data": ["dps": dps],
            ]
        } else {
            cmd = Self.cmdControl
            payloadObj = [
                "devId": config.deviceId,
                "uid": config.deviceId,
                "t": String(nowSec),
                "dps": dps,
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: payloadObj)
        _ = try await sendAndReceive(conn: conn, cmd: cmd, payload: data, expectJson: false)
    }

    private func connectAndNegotiate(timeout: TimeInterval) async throws -> NWConnection {
        guard let port = NWEndpoint.Port(rawValue: 6668) else {
            throw TuyaNativeError.unreachable
        }
        let host = NWEndpoint.Host(config.ip)
        let params = NWParameters.tcp
        if let tcpOptions = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcpOptions.noDelay = true
        }
        let conn = NWConnection(host: host, port: port, using: params)

        try await Self.withTimeout(seconds: timeout) {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let box = OnceContinuation(cont)
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        box.resume(returning: ())
                    case .failed(let err):
                        box.resume(throwing: err)
                    case .cancelled:
                        box.resume(throwing: TuyaNativeError.unreachable)
                    default:
                        break
                    }
                }
                conn.start(queue: DispatchQueue.global(qos: .userInitiated))
            }
        }

        if config.version >= 3.4 {
            do {
                try await negotiateSessionKey(conn: conn)
            } catch TuyaNativeError.authFailed {
                conn.cancel()
                throw TuyaNativeError.authFailed
            } catch {
                conn.cancel()
                throw error
            }
        }
        return conn
    }

    private func negotiateSessionKey(conn: NWConnection) async throws {
        guard let keyData = config.localKey.data(using: .utf8) else {
            throw TuyaNativeError.invalidLocalKey
        }
        let localKeyBytes = Data(keyData.prefix(16))
        sessionKey = localKeyBytes

        let localNonce = randomBytes(count: 16)
        let pkt1 = try encodePacket(cmd: Self.cmdSessStart, payload: localNonce)
        try await sendRaw(conn: conn, data: pkt1)

        let resp = try await readFrame(conn: conn, timeout: 2.0)
        guard resp.cmd == Self.cmdSessResp else {
            throw TuyaNativeError.authFailed
        }

        var respPayload = resp.payload
        if config.version < 3.5 {
            respPayload = try aesEcbDecrypt(data: respPayload, key: localKeyBytes)
        }

        var offset = 0
        if config.version >= 3.5,
           respPayload.count >= 52,
           respPayload[0] == 0, respPayload[1] == 0, respPayload[2] == 0, respPayload[3] == 0 {
            offset = 4
        }
        guard respPayload.count >= offset + 48 else {
            throw TuyaNativeError.authFailed
        }

        let remoteNonce = respPayload.subdata(in: offset ..< (offset + 16))
        let receivedHmac = respPayload.subdata(in: (offset + 16) ..< (offset + 48))
        let expectedHmac = hmacSha256(key: localKeyBytes, data: localNonce)
        guard receivedHmac == expectedHmac else {
            throw TuyaNativeError.authFailed
        }

        let step3Hmac = hmacSha256(key: localKeyBytes, data: remoteNonce)
        let pkt3 = try encodePacket(cmd: Self.cmdSessFinish, payload: step3Hmac)
        try await sendRaw(conn: conn, data: pkt3)

        var xored = Data(count: 16)
        for i in 0 ..< 16 {
            xored[i] = localNonce[i] ^ remoteNonce[i]
        }

        if config.version < 3.5 {
            sessionKey = try aesEcbEncrypt(data: xored, key: localKeyBytes, pad: false)
        } else {
            let symKey = SymmetricKey(data: localKeyBytes)
            let iv = try AES.GCM.Nonce(data: localNonce.prefix(12))
            let sealed = try AES.GCM.seal(xored, using: symKey, nonce: iv)
            sessionKey = sealed.ciphertext
        }
    }

    private func sendAndReceive(
        conn: NWConnection,
        cmd: UInt32,
        payload: Data,
        expectJson: Bool
    ) async throws -> [String: Any] {
        let sentSeq = seqno
        let pkt = try encodePacket(cmd: cmd, payload: payload)
        try await sendRaw(conn: conn, data: pkt)

        var frame = try await readFrame(conn: conn, timeout: 2.0)
        for _ in 0 ..< 3 {
            if frame.seqno == 0 || frame.seqno == sentSeq { break }
            if let next = try? await readFrame(conn: conn, timeout: 0.22) {
                frame = next
            } else {
                break
            }
        }

        if expectJson && frame.payload.isEmpty {
            if let follow = try? await readFrame(conn: conn, timeout: 0.22),
               (follow.seqno == 0 || follow.seqno == sentSeq) {
                frame = follow
            }
        }

        if frame.payload.isEmpty { return [:] }
        return try decodePayload(frame.payload)
    }

    // MARK: - Packet Codec (v3.1..v3.5)

    private func encodePacket(cmd: UInt32, payload originalPayload: Data) throws -> Data {
        var payload = originalPayload
        let verStr = String(format: "%.1f", config.version)
        var verHeader = Data(verStr.utf8)
        verHeader.append(Data(repeating: 0, count: 12))

        var hmacKey: Data?
        if config.version >= 3.4 {
            hmacKey = sessionKey
            if !Self.noHeaderCmds.contains(cmd) {
                payload = verHeader + payload
            }
            if config.version < 3.5 {
                payload = try aesEcbEncrypt(data: payload, key: sessionKey, pad: true)
            }
        } else if config.version >= 3.2 {
            payload = try aesEcbEncrypt(data: payload, key: sessionKey, pad: true)
            if !Self.noHeaderCmds.contains(cmd) {
                payload = verHeader + payload
            }
        }

        let seq = seqno
        seqno &+= 1

        var out = Data()
        if config.version >= 3.5 {
            let msgLen = UInt32(payload.count + 12 + 16)
            var header = Data()
            appendBE(&header, UInt32(0x00006699))
            appendBE(&header, UInt16(0))
            appendBE(&header, seq)
            appendBE(&header, cmd)
            appendBE(&header, msgLen)

            let aad = header.subdata(in: 4 ..< 18)
            let ivData = randomBytes(count: 12)
            let symKey = SymmetricKey(data: sessionKey)
            let nonce = try AES.GCM.Nonce(data: ivData)
            let sealed = try AES.GCM.seal(payload, using: symKey, nonce: nonce, authenticating: aad)

            out.append(header)
            out.append(ivData)
            out.append(sealed.ciphertext)
            out.append(sealed.tag)
            out.append(contentsOf: [0x00, 0x00, 0x99, 0x66])
        } else {
            let endFmtSize = hmacKey != nil ? 36 : 8
            let msgLen = UInt32(payload.count + endFmtSize)
            var header = Data()
            appendBE(&header, UInt32(0x000055AA))
            appendBE(&header, seq)
            appendBE(&header, cmd)
            appendBE(&header, msgLen)

            out.append(header)
            out.append(payload)
            if let hKey = hmacKey {
                out.append(hmacSha256(key: hKey, data: out))
            } else {
                appendBE(&out, Self.crc32(out))
            }
            out.append(contentsOf: [0x00, 0x00, 0xAA, 0x55])
        }
        return out
    }

    private struct DecodedFrame {
        let cmd: UInt32
        let seqno: UInt32
        let payload: Data
    }

    private func readFrame(conn: NWConnection, timeout: TimeInterval) async throws -> DecodedFrame {
        var buffer = try await receiveExact(conn: conn, count: 20, timeout: timeout)
        let prefix55 = Data([0x00, 0x00, 0x55, 0xAA])
        let prefix66 = Data([0x00, 0x00, 0x66, 0x99])

        while buffer.prefix(4) != prefix55 && buffer.prefix(4) != prefix66 {
            if let range66 = buffer.range(of: prefix66) {
                let offset = range66.lowerBound
                let tail = buffer.subdata(in: offset ..< buffer.count)
                let needed = 20 - tail.count
                buffer = tail + (needed > 0 ? try await receiveExact(conn: conn, count: needed, timeout: timeout) : Data())
            } else if let range55 = buffer.range(of: prefix55) {
                let offset = range55.lowerBound
                let tail = buffer.subdata(in: offset ..< buffer.count)
                let needed = 20 - tail.count
                buffer = tail + (needed > 0 ? try await receiveExact(conn: conn, count: needed, timeout: timeout) : Data())
            } else {
                let tail = buffer.suffix(3)
                buffer = Data(tail) + (try await receiveExact(conn: conn, count: 17, timeout: timeout))
            }
        }

        let is6699 = buffer.prefix(4) == prefix66
        let seq: UInt32
        let cmd: UInt32
        let payloadLen: Int
        let totalLen: Int

        if is6699 {
            seq = readBE32(buffer, offset: 6)
            cmd = readBE32(buffer, offset: 10)
            payloadLen = Int(readBE32(buffer, offset: 14))
            totalLen = payloadLen + 18 + 4
        } else {
            seq = readBE32(buffer, offset: 4)
            cmd = readBE32(buffer, offset: 8)
            payloadLen = Int(readBE32(buffer, offset: 12))
            totalLen = payloadLen + 16
        }

        guard payloadLen <= 4096 else { throw TuyaNativeError.unreachable }
        if totalLen > buffer.count {
            buffer.append(try await receiveExact(conn: conn, count: totalLen - buffer.count, timeout: timeout))
        }

        if is6699 {
            guard buffer.subdata(in: (totalLen - 4) ..< totalLen) == Data([0x00, 0x00, 0x99, 0x66]) else {
                throw TuyaNativeError.authFailed
            }
            let enc = buffer.subdata(in: 18 ..< (totalLen - 4))
            guard enc.count >= 28 else { throw TuyaNativeError.authFailed }
            let ivData = enc.prefix(12)
            let body = enc.dropFirst(12)
            let tag = body.suffix(16)
            let ciphertext = body.dropLast(16)
            let aad = buffer.subdata(in: 4 ..< 18)

            let symKey = SymmetricKey(data: sessionKey)
            let box = try AES.GCM.SealedBox(
                nonce: try AES.GCM.Nonce(data: ivData),
                ciphertext: ciphertext,
                tag: tag
            )
            var plain = try AES.GCM.open(box, using: symKey, authenticating: aad)
            if plain.count > 4 && plain[0] != 0x7B && plain[4] == 0x7B {
                plain = Data(plain.dropFirst(4))
            }
            return DecodedFrame(cmd: cmd, seqno: seq, payload: plain)
        } else {
            let isHmac = config.version >= 3.4
            let endFmt = isHmac ? 36 : 8
            guard payloadLen >= endFmt,
                  buffer.subdata(in: (totalLen - 4) ..< totalLen) == Data([0x00, 0x00, 0xAA, 0x55]) else {
                throw TuyaNativeError.authFailed
            }
            let crcStart = 16 + payloadLen - endFmt
            let bodyBytes = buffer.subdata(in: 0 ..< crcStart)
            if isHmac {
                let expected = buffer.subdata(in: crcStart ..< (crcStart + 32))
                guard expected == hmacSha256(key: sessionKey, data: bodyBytes) else {
                    throw TuyaNativeError.authFailed
                }
            } else {
                let expected = readBE32(buffer, offset: crcStart)
                guard expected == Self.crc32(bodyBytes) else {
                    throw TuyaNativeError.authFailed
                }
            }
            let retcodeLen = buffer[16] != 0x7B ? 4 : 0
            let start = 16 + retcodeLen
            let end = 16 + payloadLen - endFmt
            let plain = end > start ? buffer.subdata(in: start ..< end) : Data()
            return DecodedFrame(cmd: cmd, seqno: seq, payload: plain)
        }
    }

    private func decodePayload(_ payload: Data) throws -> [String: Any] {
        var data = payload
        if data.isEmpty || data.allSatisfy({ $0 == 0 }) { return [:] }
        let verBytes = Data(String(format: "%.1f", config.version).utf8)

        if config.version >= 3.4 && config.version < 3.5 {
            data = try aesEcbDecrypt(data: data, key: sessionKey)
            if data.starts(with: verBytes) && data.count >= verBytes.count + 12 {
                data = data.dropFirst(verBytes.count + 12)
            }
        } else if config.version >= 3.2 {
            var offset = 0
            if config.version >= 3.5 && data.count >= 4 && data.prefix(4) == Data(repeating: 0, count: 4) {
                offset = 4
            }
            if data.dropFirst(offset).starts(with: verBytes) && data.count >= offset + verBytes.count + 12 {
                data = data.dropFirst(offset + verBytes.count + 12)
            } else if offset > 0 {
                data = data.dropFirst(offset)
            }
            if config.version < 3.4 && !data.isEmpty {
                let localKeyBytes = Data((config.localKey.data(using: .utf8) ?? Data()).prefix(16))
                data = try aesEcbDecrypt(data: data, key: localKeyBytes)
            }
        }

        if data.isEmpty || data.allSatisfy({ $0 == 0 }) { return [:] }
        let obj = try JSONSerialization.jsonObject(with: data)
        return (obj as? [String: Any]) ?? [:]
    }

    // MARK: - LAN Discovery Fallback

    private static func discoverDeviceIp(config: NativeDeviceConfig) async -> String? {
        guard let prefix = wifiSubnetPrefix() else { return nil }
        var openIps: [String] = []
        let hosts = Array(1 ... 254).map { "\(prefix).\($0)" }

        for start in stride(from: 0, to: hosts.count, by: 48) {
            let slice = Array(hosts[start ..< min(hosts.count, start + 48)])
            let hits = await withTaskGroup(of: String?.self) { group in
                for ip in slice {
                    group.addTask {
                        await probePort6668(ip: ip)
                    }
                }
                var out: [String] = []
                for await ip in group {
                    if let ip = ip { out.append(ip) }
                }
                return out
            }
            openIps.append(contentsOf: hits)
        }

        for ip in openIps {
            var candidateCfg = config
            candidateCfg.ip = ip
            if let client = try? TuyaNativeLanClient(config: candidateCfg),
               (try? await client.queryStatus()) != nil {
                return ip
            }
        }
        return nil
    }

    private static func probePort6668(ip: String) async -> String? {
        guard let port = NWEndpoint.Port(rawValue: 6668) else { return nil }
        let conn = NWConnection(host: NWEndpoint.Host(ip), port: port, using: .tcp)
        defer { conn.cancel() }
        do {
            try await withTimeout(seconds: 0.35) {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    let box = OnceContinuation(cont)
                    conn.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            box.resume(returning: ())
                        case .failed(let err):
                            box.resume(throwing: err)
                        case .cancelled:
                            box.resume(throwing: TuyaNativeError.unreachable)
                        default:
                            break
                        }
                    }
                    conn.start(queue: DispatchQueue.global(qos: .utility))
                }
            }
            return ip
        } catch {
            return nil
        }
    }

    private static func wifiSubnetPrefix() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackPrefix: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let name = String(cString: ptr.pointee.ifa_name).lowercased()
            if name.contains("pdp_ip") || name.contains("utun") || name.contains("awdl") || name.contains("llw") {
                continue
            }
            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: hostBuf)
                let parts = ip.split(separator: ".")
                guard parts.count == 4 else { continue }
                let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
                if name == "en0" { return prefix }
                fallbackPrefix = fallbackPrefix ?? prefix
            }
        }
        return fallbackPrefix
    }

    // MARK: - Low-level Socket & Crypto Helpers

    private func sendRaw(conn: NWConnection, data: Data) async throws {
        try await Self.withTimeout(seconds: 2.0) {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let box = OnceContinuation(cont)
                conn.send(content: data, completion: .contentProcessed { err in
                    if let err = err {
                        box.resume(throwing: err)
                    } else {
                        box.resume(returning: ())
                    }
                })
            }
        }
    }

    private func receiveExact(conn: NWConnection, count: Int, timeout: TimeInterval) async throws -> Data {
        try await Self.withTimeout(seconds: timeout) {
            var collected = Data()
            while collected.count < count {
                let remaining = count - collected.count
                let chunk: Data = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
                    let box = OnceContinuation(cont)
                    conn.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
                        if let error = error {
                            box.resume(throwing: error)
                            return
                        }
                        if let data = data, !data.isEmpty {
                            box.resume(returning: data)
                        } else if isComplete {
                            box.resume(throwing: TuyaNativeError.authFailed)
                        } else {
                            box.resume(throwing: TuyaNativeError.unreachable)
                        }
                    }
                }
                collected.append(chunk)
            }
            return collected
        }
    }

    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TuyaNativeError.unreachable
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private func hmacSha256(key: Data, data: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: symKey)
        return Data(mac)
    }

    private func aesEcbEncrypt(data: Data, key: Data, pad: Bool) throws -> Data {
        try ccAesEcb(data: data, key: key, operation: CCOperation(kCCEncrypt), pad: pad)
    }

    private func aesEcbDecrypt(data: Data, key: Data) throws -> Data {
        try ccAesEcb(data: data, key: key, operation: CCOperation(kCCDecrypt), pad: true)
    }

    private func ccAesEcb(data: Data, key: Data, operation: CCOperation, pad: Bool) throws -> Data {
        let outLength = data.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outLength)
        var numBytes = 0
        let options = CCOptions(kCCOptionECBMode) | CCOptions(pad ? kCCOptionPKCS7Padding : 0)

        let status = data.withUnsafeBytes { dataPtr in
            key.withUnsafeBytes { keyPtr in
                CCCrypt(
                    operation,
                    CCAlgorithm(kCCAlgorithmAES),
                    options,
                    keyPtr.baseAddress, kCCKeySizeAES128,
                    nil,
                    dataPtr.baseAddress, data.count,
                    &outBytes, outLength,
                    &numBytes
                )
            }
        }
        guard status == kCCSuccess else {
            throw TuyaNativeError.authFailed
        }
        return Data(outBytes.prefix(numBytes))
    }

    private func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    private func appendBE(_ data: inout Data, _ val: UInt32) {
        var big = val.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private func appendBE(_ data: inout Data, _ val: UInt16) {
        var big = val.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private func readBE32(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset]) << 24 |
        UInt32(data[offset + 1]) << 16 |
        UInt32(data[offset + 2]) << 8 |
        UInt32(data[offset + 3])
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1)
            }
        }
        return ~crc
    }

    private static func coerceBool(_ val: Any?) -> Bool? {
        if let b = val as? Bool { return b }
        if let n = val as? NSNumber { return n.intValue != 0 }
        if let s = val as? String {
            if s.lowercased() == "true" || s == "1" { return true }
            if s.lowercased() == "false" || s == "0" { return false }
        }
        return nil
    }

    private static func hexToRgb(_ hex: String, format: String) -> TuyaRgbColor? {
        if format == "rgb8", hex.count >= 6 {
            guard let r = Int(hex.prefix(2), radix: 16),
                  let g = Int(hex.dropFirst(2).prefix(2), radix: 16),
                  let b = Int(hex.dropFirst(4).prefix(2), radix: 16) else { return nil }
            return TuyaRgbColor(r: r, g: g, b: b)
        }
        if hex.count >= 12 {
            let hStr = String(hex.prefix(4))
            let sStr = String(hex.dropFirst(4).prefix(4))
            let vStr = String(hex.dropFirst(8).prefix(4))
            guard let h = Int(hStr, radix: 16),
                  let s = Int(sStr, radix: 16),
                  let v = Int(vStr, radix: 16) else { return nil }
            let rgb = hsvToRgbForHex(h: Double(h) / 360.0, s: Double(s) / 1000.0, v: Double(v) / 1000.0)
            return TuyaRgbColor(
                r: Int((rgb.r * 255.0).rounded()),
                g: Int((rgb.g * 255.0).rounded()),
                b: Int((rgb.b * 255.0).rounded())
            )
        }
        return nil
    }

    private static func hsvToRgbForHex(h: Double, s: Double, v: Double) -> (r: Double, g: Double, b: Double) {
        if s <= 0 { return (v, v, v) }
        let hh = h * 6.0
        let i = Int(floor(hh))
        let f = hh - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - s * f)
        let t = v * (1.0 - s * (1.0 - f))
        switch i % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}
