#if canImport(AppIntents)
import AppIntents
import Foundation

@available(iOS 16.0, *)
enum LightPresetOption: String, AppEnum, CaseIterable {
    case maxWarm
    case candleAmber
    case warmGlow
    case eggshell
    case softLinen
    case neutralTask
    case ember
    case sunsetPeach
    case warmGold
    case dustyRose
    case softLavender
    case deepOcean
    case sageMist

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "Light Preset"
    }

    static var caseDisplayRepresentations: [LightPresetOption: DisplayRepresentation] {
        [
            .maxWarm: "Max Warm",
            .candleAmber: "Candle Amber",
            .warmGlow: "Warm Glow",
            .eggshell: "Eggshell",
            .softLinen: "Soft Linen",
            .neutralTask: "Neutral Task",
            .ember: "Ember",
            .sunsetPeach: "Sunset Peach",
            .warmGold: "Warm Gold",
            .dustyRose: "Dusty Rose",
            .softLavender: "Soft Lavender",
            .deepOcean: "Deep Ocean",
            .sageMist: "Sage Mist",
        ]
    }

    var cctPercent: Int? {
        switch self {
        case .maxWarm: return 0
        case .warmGlow: return 14
        case .eggshell: return 26
        case .softLinen: return 40
        case .neutralTask: return 55
        default: return nil
        }
    }

    var rgbColor: TuyaRgbColor? {
        switch self {
        case .candleAmber: return TuyaRgbColor(r: 255, g: 147, b: 41)
        case .ember: return TuyaRgbColor(r: 255, g: 107, b: 43)
        case .sunsetPeach: return TuyaRgbColor(r: 255, g: 138, b: 101)
        case .warmGold: return TuyaRgbColor(r: 255, g: 179, b: 71)
        case .dustyRose: return TuyaRgbColor(r: 217, g: 107, b: 138)
        case .softLavender: return TuyaRgbColor(r: 155, g: 126, b: 222)
        case .deepOcean: return TuyaRgbColor(r: 45, g: 111, b: 168)
        case .sageMist: return TuyaRgbColor(r: 73, g: 160, b: 120)
        default: return nil
        }
    }

    var spokenLabel: String {
        switch self {
        case .maxWarm: return "Max Warm"
        case .candleAmber: return "Candle Amber"
        case .warmGlow: return "Warm Glow"
        case .eggshell: return "Eggshell"
        case .softLinen: return "Soft Linen"
        case .neutralTask: return "Neutral Task"
        case .ember: return "Ember"
        case .sunsetPeach: return "Sunset Peach"
        case .warmGold: return "Warm Gold"
        case .dustyRose: return "Dusty Rose"
        case .softLavender: return "Soft Lavender"
        case .deepOcean: return "Deep Ocean"
        case .sageMist: return "Sage Mist"
        }
    }
}

@available(iOS 16.0, *)
struct CustomSceneEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "Custom Scene"
    }

    static var defaultQuery = CustomSceneQuery()

    let id: String
    let name: String
    let subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(subtitle)"
        )
    }

    init(scene: NativeCustomScene) {
        self.id = scene.id
        self.name = scene.name
        if scene.isCandleAssist {
            self.subtitle = "2000K · \(scene.brightness)%"
        } else if scene.mode == "colour" {
            self.subtitle = "\(scene.color) · \(scene.brightness)%"
        } else {
            let k = Int((2700.0 + 3800.0 * Double(scene.cctPercent) / 100.0).rounded())
            self.subtitle = "\(k)K · \(scene.brightness)%"
        }
    }
}

@available(iOS 16.0, *)
struct CustomSceneQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [CustomSceneEntity] {
        let wanted = Set(identifiers)
        return TuyaNativeStore.shared.loadCustomScenes()
            .filter { wanted.contains($0.id) }
            .map(CustomSceneEntity.init)
    }

    func entities(matching string: String) async throws -> [CustomSceneEntity] {
        let q = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = TuyaNativeStore.shared.loadCustomScenes()
        if q.isEmpty { return all.map(CustomSceneEntity.init) }
        return all
            .filter { $0.name.lowercased().contains(q) }
            .map(CustomSceneEntity.init)
    }

    func suggestedEntities() async throws -> [CustomSceneEntity] {
        TuyaNativeStore.shared.loadCustomScenes().map(CustomSceneEntity.init)
    }
}

@available(iOS 16.0, *)
struct TurnOnLightIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Light On"
    static var description = IntentDescription("Turns on your Room light over local Wi-Fi.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            try await client.setPower(true, layout: layout)
        }
        return .result(dialog: "Turned the light on.")
    }
}

@available(iOS 16.0, *)
struct TurnOffLightIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Light Off"
    static var description = IntentDescription("Turns off your Room light over local Wi-Fi.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            try await client.setPower(false, layout: layout)
        }
        return .result(dialog: "Turned the light off.")
    }
}

@available(iOS 16.0, *)
struct ToggleLightIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Light"
    static var description = IntentDescription("Toggles your Room light on or off.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var turnedOn = true
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            turnedOn = try await client.togglePower(layout: layout)
        }
        return .result(dialog: turnedOn ? "Turned the light on." : "Turned the light off.")
    }
}

@available(iOS 16.0, *)
struct SetLightPresetIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Light Preset"
    static var description = IntentDescription("Applies a built-in white shade or night-safe color preset.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Preset")
    var preset: LightPresetOption

    @Parameter(title: "Brightness")
    var brightness: Int?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let targetBrightness = max(1, min(100, brightness ?? 70))
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            if let cct = preset.cctPercent {
                try await client.setWhite(brightnessPercent: targetBrightness, cctPercent: cct, layout: layout)
            } else if let rgb = preset.rgbColor {
                let scaled = TuyaColorParser.scaleByBrightness(rgb, brightnessPercent: targetBrightness)
                try await client.setColor(r: scaled.r, g: scaled.g, b: scaled.b, layout: layout)
            }
        }
        return .result(dialog: "Set light to \(preset.spokenLabel).")
    }
}

@available(iOS 16.0, *)
struct ApplyCustomSceneIntent: AppIntent {
    static var title: LocalizedStringResource = "Apply Custom Scene"
    static var description = IntentDescription("Applies one of your saved custom scenes from Room Light.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Scene")
    var scene: CustomSceneEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let matched = TuyaNativeStore.shared.loadCustomScenes().first(where: { $0.id == scene.id }) else {
            return .result(dialog: "That custom scene could not be found.")
        }
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            if matched.isCandleAssist || matched.mode == "colour" {
                let rgb = TuyaColorParser.parseColor(matched.color) ?? TuyaRgbColor(r: 255, g: 107, b: 43)
                let scaled = TuyaColorParser.scaleByBrightness(rgb, brightnessPercent: matched.brightness)
                try await client.setColor(r: scaled.r, g: scaled.g, b: scaled.b, layout: layout)
            } else {
                try await client.setWhite(
                    brightnessPercent: matched.brightness,
                    cctPercent: matched.cctPercent,
                    layout: layout
                )
            }
        }
        return .result(dialog: "Activated \(matched.name).")
    }
}

@available(iOS 16.0, *)
struct SetWhiteLightIntent: AppIntent {
    static var title: LocalizedStringResource = "Set White Shade"
    static var description = IntentDescription("Sets the light to any white shade, Kelvin temperature (2700K–6500K), or warmth percentage.")
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "White Shade",
        requestValueDialog: IntentDialog("Which white shade or Kelvin (for example warm glow, 3000K, or daylight)?")
    )
    var shade: String

    @Parameter(title: "Brightness")
    var brightness: Int?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let parsed = TuyaColorParser.parseWhiteShade(shade) else {
            throw TuyaNativeError.invalidWhiteShade(shade)
        }
        let targetBrightness = max(1, min(100, brightness ?? 70))
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            if parsed.isCandleAssist {
                let scaled = TuyaColorParser.scaleByBrightness(
                    TuyaRgbColor(r: 255, g: 147, b: 41),
                    brightnessPercent: targetBrightness
                )
                try await client.setColor(r: scaled.r, g: scaled.g, b: scaled.b, layout: layout)
            } else {
                try await client.setWhite(
                    brightnessPercent: targetBrightness,
                    cctPercent: parsed.cctPercent,
                    layout: layout
                )
            }
        }
        return .result(dialog: "Set light to \(shade) at \(targetBrightness)% brightness.")
    }
}

@available(iOS 16.0, *)
struct SetColorLightIntent: AppIntent {
    static var title: LocalizedStringResource = "Set RGB Color"
    static var description = IntentDescription("Sets the light to any RGB color by name (red, lavender, teal…) or #RRGGBB hex.")
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "Color",
        requestValueDialog: IntentDialog("Which color or hex code (for example red, sunset peach, cyan, or #FF6B2B)?")
    )
    var color: String

    @Parameter(title: "Brightness")
    var brightness: Int?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let parsed = TuyaColorParser.parseColor(color) else {
            throw TuyaNativeError.invalidColor(color)
        }
        let targetBrightness = max(1, min(100, brightness ?? 70))
        let scaled = TuyaColorParser.scaleByBrightness(parsed, brightnessPercent: targetBrightness)
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            try await client.setColor(r: scaled.r, g: scaled.g, b: scaled.b, layout: layout)
        }
        return .result(dialog: "Set light to \(color) at \(targetBrightness)% brightness.")
    }
}

@available(iOS 16.0, *)
struct SetLightBrightnessIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Light Brightness"
    static var description = IntentDescription("Adjusts brightness (1–100%) in the light's current white or color mode.")
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "Brightness",
        requestValueDialog: IntentDialog("What brightness percentage from 1 to 100?")
    )
    var brightness: Int

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = max(1, min(100, brightness))
        try await TuyaNativeLanClient.executeWithStoredConfig { client, layout in
            try await client.setBrightness(target, layout: layout)
        }
        return .result(dialog: "Set brightness to \(target)%.")
    }
}

@available(iOS 16.0, *)
struct RoomLightShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TurnOnLightIntent(),
            phrases: [
                "Turn on \(.applicationName)",
                "Turn \(.applicationName) on",
            ],
            shortTitle: "Turn On",
            systemImageName: "lightbulb.fill"
        )
        AppShortcut(
            intent: TurnOffLightIntent(),
            phrases: [
                "Turn off \(.applicationName)",
                "Turn \(.applicationName) off",
            ],
            shortTitle: "Turn Off",
            systemImageName: "lightbulb.slash"
        )
        AppShortcut(
            intent: ToggleLightIntent(),
            phrases: [
                "Toggle \(.applicationName)",
            ],
            shortTitle: "Toggle Light",
            systemImageName: "power"
        )
        AppShortcut(
            intent: SetLightPresetIntent(),
            phrases: [
                "Set \(.applicationName) to \(\.$preset)",
            ],
            shortTitle: "Set Preset",
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: ApplyCustomSceneIntent(),
            phrases: [
                "Activate \(\.$scene) on \(.applicationName)",
                "Set \(.applicationName) scene \(\.$scene)",
            ],
            shortTitle: "My Scene",
            systemImageName: "bookmark.fill"
        )
        AppShortcut(
            intent: SetWhiteLightIntent(),
            phrases: [
                "Set \(.applicationName) white shade",
                "Change \(.applicationName) warmth",
            ],
            shortTitle: "White Shade",
            systemImageName: "thermometer.sun"
        )
        AppShortcut(
            intent: SetColorLightIntent(),
            phrases: [
                "Set \(.applicationName) color",
                "Change \(.applicationName) color",
            ],
            shortTitle: "RGB Color",
            systemImageName: "paintpalette"
        )
        AppShortcut(
            intent: SetLightBrightnessIntent(),
            phrases: [
                "Set \(.applicationName) brightness",
            ],
            shortTitle: "Brightness",
            systemImageName: "sun.min"
        )
    }
}
#endif
