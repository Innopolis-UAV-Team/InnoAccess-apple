// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation

public final class TunnelConfiguration {
    public var name: String?
    public var interface: InterfaceConfiguration
    public var peers: [PeerConfiguration]
    /// The "# wgp-" lines of a wg-portal config: the coordinator, the nodes and the user's settings.
    public var managedLines = [String]()

    public static let managedPrefix = "# wgp-"

    /// Whether the managed client runs this tunnel; without a coordinator it is a plain tunnel.
    public var isManaged: Bool {
        return managedLines.contains { $0.hasPrefix(Self.managedPrefix + "coordinator ") }
    }

    public init(name: String?, interface: InterfaceConfiguration, peers: [PeerConfiguration]) {
        self.interface = interface
        self.peers = peers
        self.name = name

        let peerPublicKeysArray = peers.map { $0.publicKey }
        let peerPublicKeysSet = Set<PublicKey>(peerPublicKeysArray)
        if peerPublicKeysArray.count != peerPublicKeysSet.count {
            fatalError("Two or more peers cannot have the same public key")
        }
    }
}

extension TunnelConfiguration: Equatable {
    public static func == (lhs: TunnelConfiguration, rhs: TunnelConfiguration) -> Bool {
        return lhs.name == rhs.name &&
            lhs.interface == rhs.interface &&
            lhs.managedLines == rhs.managedLines &&
            Set(lhs.peers) == Set(rhs.peers)
    }
}
