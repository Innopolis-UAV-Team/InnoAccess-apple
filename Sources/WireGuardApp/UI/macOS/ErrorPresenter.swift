// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Cocoa

class ErrorPresenter: ErrorPresenterProtocol {
    static func showErrorAlert(title: String, message: String, from sourceVC: AnyObject?, onPresented: (() -> Void)?, onDismissal: (() -> Void)?) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        onPresented?()
        if let sourceVC = sourceVC as? NSViewController {
            NSApp.activate(ignoringOtherApps: true)
            sourceVC.view.window!.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: sourceVC.view.window!) { _ in
                onDismissal?()
            }
        } else {
            alert.runModal()
            onDismissal?()
        }
    }

    static func askCoordinator(from sourceVC: AnyObject?, completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = tr("VPN portal")
        alert.informativeText = tr("This config does not name your VPN's portal. Enter the portal's address to get node failover, exits and the other ways to connect. Leave it empty for a plain WireGuard tunnel.")
        alert.addButton(withTitle: tr("macSheetButtonImport"))
        alert.addButton(withTitle: tr("actionCancel"))
        let addressField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        addressField.placeholderString = "https://vpn.example.com"
        alert.accessoryView = addressField
        alert.window.initialFirstResponder = addressField
        let answer = { (response: NSApplication.ModalResponse) in
            completionHandler(response == .alertFirstButtonReturn ? addressField.stringValue : nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window = (sourceVC as? NSViewController)?.view.window {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }
}
