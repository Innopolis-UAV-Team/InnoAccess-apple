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

    /// The value of a line such as "# wgp-stats = on".
    public func managedValue(_ key: String) -> String? {
        return managedLines.last { Self.managedKey($0) == key }?.split(separator: "=", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
    }

    /// A copy with another value for a line.
    public func withManagedValue(_ key: String, _ value: String) -> TunnelConfiguration {
        let copy = TunnelConfiguration(name: name, interface: interface, peers: peers)
        copy.managedLines = managedLines.filter { Self.managedKey($0) != key } + ["\(Self.managedPrefix)\(key) = \(value)"]
        return copy
    }

    private static func managedKey(_ line: String) -> String {
        return line.dropFirst(managedPrefix.count).prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces)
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
