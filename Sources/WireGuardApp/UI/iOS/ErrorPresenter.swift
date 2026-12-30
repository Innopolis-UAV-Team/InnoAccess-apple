// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import UIKit
import os.log

class ErrorPresenter: ErrorPresenterProtocol {
    static func showErrorAlert(title: String, message: String, from sourceVC: AnyObject?, onPresented: (() -> Void)?, onDismissal: (() -> Void)?) {
        guard let sourceVC = sourceVC as? UIViewController else { return }

        let okAction = UIAlertAction(title: "OK", style: .default) { _ in
            onDismissal?()
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(okAction)

        sourceVC.present(alert, animated: true, completion: onPresented)
    }

    static func askCoordinator(from sourceVC: AnyObject?, completionHandler: @escaping (String?) -> Void) {
        guard var presenter = sourceVC as? UIViewController else {
            completionHandler(nil)
            return
        }
        let alert = UIAlertController(title: tr("VPN portal"), message: tr("This config does not name your VPN's portal. Enter the portal's address to get node failover, exits and the other ways to connect. Leave it empty for a plain WireGuard tunnel."), preferredStyle: .alert)
        alert.addTextField { textField in
            textField.placeholder = "https://vpn.example.com"
            textField.keyboardType = .URL
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: tr("actionCancel"), style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: tr("macSheetButtonImport"), style: .default) { _ in completionHandler(alert.textFields?.first?.text ?? "") })

        // A question that does not appear would be an import that does nothing: over an open sheet, or after the closing one.
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed { presenter = presented }
        if let transition = presenter.presentedViewController?.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in presenter.present(alert, animated: true) }
        } else {
            presenter.present(alert, animated: true)
        }
    }
}
