import Flutter
import Foundation
import Security
import UIKit

#if canImport(AppIntents)
import AppIntents
#endif

struct NativeDeviceConfig: Codable {
    var name: String
    var deviceId: String
    var ip: String
    var localKey: String
    var version: Double
    var bulbType: String?

    enum CodingKeys: String, CodingKey {
        case name
        case deviceId = "id"
        case ip
        case localKey = "local_key"
        case version
        case bulbType = "bulb_type"
    }
}

struct NativeCustomScene: Codable, Hashable {
    var id: String
    var name: String
    var mode: String
    var brightness: Int
    var cctPercent: Int
    var isCandleAssist: Bool
    var color: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case mode
        case brightness
        case cctPercent = "cct_percent"
        case isCandleAssist = "is_candle_assist"
        case color
    }
}

final class TuyaNativeStore: @unchecked Sendable {
    static let shared = TuyaNativeStore()

    private let keychainService = "com.local.tuya.tuyaLight.native"
    private let keychainAccount = "device_config_v1"
    private let scenesDefaultsKey = "tuya_custom_scenes_v1"

    private var channel: FlutterMethodChannel?
    private var pendingQuickAction: String?

    private init() {}

    func attachChannel(registry: FlutterPluginRegistry) {
        guard let registrar = registry.registrar(forPlugin: "TuyaLightIosBridge") else {
            return
        }
        let ch = FlutterMethodChannel(
            name: "com.local.tuyalight/ios",
            binaryMessenger: registrar.messenger()
        )
        ch.setMethodCallHandler { [weak self] call, result in
            self?.handleMethodCall(call, result: result)
        }
        self.channel = ch
    }

    private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "syncDeviceConfig":
            guard let args = call.arguments as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: args),
                  let config = try? JSONDecoder().decode(NativeDeviceConfig.self, from: data) else {
                result(nil)
                return
            }
            saveDeviceConfig(config)
            result(nil)

        case "clearDeviceConfig":
            clearDeviceConfig()
            result(nil)

        case "syncCustomScenes":
            if let args = call.arguments as? [String: Any],
               let rawScenes = args["scenes"] as? [[String: Any]],
               let data = try? JSONSerialization.data(withJSONObject: rawScenes),
               let scenes = try? JSONDecoder().decode([NativeCustomScene].self, from: data) {
                saveCustomScenes(scenes)
                refreshQuickActions(scenes: scenes)
            }
            result(nil)

        case "consumePendingQuickAction":
            let action = pendingQuickAction
            pendingQuickAction = nil
            result(action)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    func enqueueOrDispatchQuickAction(_ actionId: String) {
        if let ch = channel {
            ch.invokeMethod("onQuickAction", arguments: actionId)
        } else {
            pendingQuickAction = actionId
        }
    }

    // MARK: - Keychain persistence

    func loadDeviceConfig() -> NativeDeviceConfig? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(NativeDeviceConfig.self, from: data)
    }

    func saveDeviceConfig(_ config: NativeDeviceConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(newItem as CFDictionary, nil)
        }
    }

    func clearDeviceConfig() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Custom Scenes & Quick Actions

    func loadCustomScenes() -> [NativeCustomScene] {
        guard let data = UserDefaults.standard.data(forKey: scenesDefaultsKey),
              let scenes = try? JSONDecoder().decode([NativeCustomScene].self, from: data) else {
            return []
        }
        return scenes
    }

    func saveCustomScenes(_ scenes: [NativeCustomScene]) {
        if let data = try? JSONEncoder().encode(scenes) {
            UserDefaults.standard.set(data, forKey: scenesDefaultsKey)
        }
        #if canImport(AppIntents)
        if #available(iOS 16.0, *) {
            RoomLightShortcutsProvider.updateAppShortcutParameters()
        }
        #endif
    }

    func refreshQuickActions(scenes: [NativeCustomScene]? = nil) {
        let activeScenes = scenes ?? loadCustomScenes()
        DispatchQueue.main.async {
            var items: [UIApplicationShortcutItem] = [
                UIApplicationShortcutItem(
                    type: "toggle_power",
                    localizedTitle: "Toggle Light",
                    localizedSubtitle: "Turn On or Off",
                    icon: UIApplicationShortcutIcon(systemImageName: "power")
                ),
                UIApplicationShortcutItem(
                    type: "warm_glow",
                    localizedTitle: "Warm Glow",
                    localizedSubtitle: "3000K Cozy White",
                    icon: UIApplicationShortcutIcon(systemImageName: "sun.min")
                ),
                UIApplicationShortcutItem(
                    type: "candle_amber",
                    localizedTitle: "Candle Amber",
                    localizedSubtitle: "2000K Wind-Down",
                    icon: UIApplicationShortcutIcon(systemImageName: "flame")
                ),
            ]
            if let first = activeScenes.first {
                items.append(
                    UIApplicationShortcutItem(
                        type: "scene:\(first.id)",
                        localizedTitle: first.name,
                        localizedSubtitle: "Custom Scene · \(first.brightness)%",
                        icon: UIApplicationShortcutIcon(systemImageName: "bookmark.fill")
                    )
                )
            } else {
                items.append(
                    UIApplicationShortcutItem(
                        type: "nightlight",
                        localizedTitle: "Nightlight (15%)",
                        localizedSubtitle: "Dim to 15%",
                        icon: UIApplicationShortcutIcon(systemImageName: "moon.stars")
                    )
                )
            }
            UIApplication.shared.shortcutItems = items
        }
    }
}
