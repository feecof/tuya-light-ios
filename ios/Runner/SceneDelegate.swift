import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
    override func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        super.scene(scene, willConnectTo: session, options: connectionOptions)
        if let shortcutItem = connectionOptions.shortcutItem {
            TuyaNativeStore.shared.enqueueOrDispatchQuickAction(shortcutItem.type)
        }
    }

    override func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        TuyaNativeStore.shared.enqueueOrDispatchQuickAction(shortcutItem.type)
        super.windowScene(windowScene, performActionFor: shortcutItem, completionHandler: completionHandler)
    }
}
