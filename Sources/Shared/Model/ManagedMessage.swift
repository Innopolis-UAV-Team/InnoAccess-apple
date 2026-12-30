// SPDX-License-Identifier: MIT

import Foundation

/// What the app asks the extension of a managed tunnel: this byte, then the text. The extension answers with text.
enum ManagedMessage: UInt8 {
    case runtimeConfiguration // the only one a plain tunnel knows
    case status // the answer is wgpclient.Live as JSON
    case chooseNode // a node id, or "any"
    case chooseExit // a peer id, "none" or "default"
    case reportSpeed // clientapi.SpeedStats as JSON

    /// The answer to a choice or report that worked; any other is an error message.
    static let done = "OK"
}
