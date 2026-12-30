// SPDX-License-Identifier: MIT

import UIKit

/// The app's only window. An app built with the iOS 27 SDK does not launch without a scene delegate.
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let showTunnelActivityType = "InnoAccessShowTunnel" // also in Info.plist

    var window: UIWindow?
    var mainVC: MainViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        self.window = window

        let mainVC = MainViewController()
        window.rootViewController = mainVC
        window.makeKeyAndVisible()

        self.mainVC = mainVC

        // Launched for a file or a quick action: UIKit gives them only here, not to the methods below.
        if !connectionOptions.urlContexts.isEmpty {
            self.scene(scene, openURLContexts: connectionOptions.urlContexts)
        } else if let shortcutItem = connectionOptions.shortcutItem {
            _ = perform(shortcutItem)
        } else if let tunnelName = session.stateRestorationActivity?.userInfo?["tunnel"] as? String {
            mainVC.showTunnelDetailForTunnel(named: tunnelName, animated: false, shouldToggleStatus: false)
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            mainVC?.importFromDisposableFile(url: context.url)
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        mainVC?.refreshTunnelConnectionStatuses()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        guard let allTunnelNames = mainVC?.allTunnelNames() else { return }
        UIApplication.shared.shortcutItems = QuickActionItem.createItems(allTunnelNames: allTunnelNames)
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(perform(shortcutItem))
    }

    /// The tunnel on the screen, to show it again after iOS ended the app in the background.
    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        guard let mainVC = mainVC, let tunnelsListVC = mainVC.tunnelsListVC, let tunnel = tunnelsListVC.detailDisplayedTunnel else { return nil }
        let isListOnTop = mainVC.isCollapsed && tunnelsListVC.viewIfLoaded?.window != nil
        guard !isListOnTop else { return nil }
        let activity = NSUserActivity(activityType: Self.showTunnelActivityType)
        activity.userInfo = ["tunnel": tunnel.name]
        return activity
    }

    private func perform(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard shortcutItem.type == QuickActionItem.type else { return false }
        mainVC?.showTunnelDetailForTunnel(named: shortcutItem.localizedTitle, animated: false, shouldToggleStatus: true)
        return true
    }
}
