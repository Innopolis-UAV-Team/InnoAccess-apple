// SPDX-License-Identifier: MIT

import Foundation
import Network
import NetworkExtension

/// Runs a managed config of wg-portal. Go chooses the node and the transport (api-managed.go) and asks this class to apply
/// the network settings it needs, again after every change of routes.
final class ManagedTunnel {
    /// NEPacketTunnelProvider.setTunnelNetworkSettings
    typealias SetNetworkSettings = (NEPacketTunnelNetworkSettings, @escaping (Error?) -> Void) -> Void

    private struct Settings: Decodable {
        let mtu: Int
        let routes: [String]?
        let excluded: [String]?

        enum CodingKeys: String, CodingKey {
            case mtu = "Mtu"
            case routes = "Routes"
            case excluded = "Excluded"
        }
    }

    private let tunnelConfiguration: TunnelConfiguration
    private let adapter: WireGuardAdapter // passes on Go's log and knows the interface
    private let setNetworkSettings: SetNetworkSettings
    private let networkMonitor = NWPathMonitor()
    private let finished = DispatchSemaphore(value: 0)

    init(tunnelConfiguration: TunnelConfiguration, adapter: WireGuardAdapter, setNetworkSettings: @escaping SetNetworkSettings) {
        self.tunnelConfiguration = tunnelConfiguration
        self.adapter = adapter
        self.setNetworkSettings = setNetworkSettings
    }

    /// The completion handler is called once, when the first settings are applied.
    func start(completionHandler: @escaping (PacketTunnelProviderError?) -> Void) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        if let error = wgManagedStart(tunnelConfiguration.asWgQuickConfig(), statePath(), version) {
            wg_log(.error, message: "Starting the managed tunnel failed: \(String(cString: error))")
            free(error)
            completionHandler(.couldNotStartBackend)
            return
        }

        networkMonitor.pathUpdateHandler = { path in
            wg_log(.debug, message: "Network change: \(path.status), \(path.availableInterfaces)")
            wgManagedNetworkChanged(path.status == .unsatisfied ? 0 : 1)
        }
        networkMonitor.start(queue: DispatchQueue(label: "ManagedTunnelNetworkMonitor"))

        Thread.detachNewThread {
            var isStarted = false
            while let json = wgManagedNext() {
                autoreleasepool {
                    let error = self.apply(Data(bytes: json, count: strlen(json)))
                    free(json)
                    if let error = error {
                        wg_log(.error, message: "The network settings were not applied: \(error)")
                    }
                    wgManagedGive(error == nil ? self.adapter.tunnelFileDescriptor ?? -1 : -1)
                    if !isStarted {
                        isStarted = true
                        completionHandler(error == nil ? nil : .couldNotSetNetworkSettings)
                    }
                }
            }
            if !isStarted {
                completionHandler(.couldNotStartBackend)
            }
            self.finished.signal()
        }
    }

    /// Only after a start that did not fail at once.
    func stop() {
        networkMonitor.cancel()
        wgManagedStop()
        finished.wait() // up to 5 s, for settings that are being applied
    }

    /// Answers a message of the app. A choice waits for the coordinator, up to 30 s.
    func answer(_ message: ManagedMessage, _ text: String = "") -> String? {
        switch message {
        case .runtimeConfiguration: return string(wgManagedGetConfig())
        case .status: return string(wgManagedStatus())
        case .chooseNode: return string(wgManagedChoose("node", text)) ?? ManagedMessage.done
        case .chooseExit: return string(wgManagedChoose("exit", text)) ?? ManagedMessage.done
        case .reportSpeed: return string(wgManagedReportSpeed(text)) ?? ManagedMessage.done
        }
    }

    private func string(_ fromGo: UnsafeMutablePointer<CChar>?) -> String? {
        guard let fromGo = fromGo else { return nil }
        defer { free(fromGo) }
        return String(cString: fromGo)
    }

    private func apply(_ json: Data) -> Error? {
        do {
            let settings = try JSONDecoder().decode(Settings.self, from: json)
            var interface = tunnelConfiguration.interface
            interface.mtu = UInt16(settings.mtu)
            var peer = PeerConfiguration(publicKey: interface.privateKey.publicKey) // only its networks are used
            peer.allowedIPs = (settings.routes ?? []).compactMap { IPAddressRange(from: $0) }
            peer.excludeIPs = (settings.excluded ?? []).compactMap { IPAddressRange(from: $0) }
            let networkSettings = PacketTunnelSettingsGenerator(
                tunnelConfiguration: TunnelConfiguration(name: nil, interface: interface, peers: [peer]),
                resolvedEndpoints: [nil]).generateNetworkSettings()

            var systemError: Error?
            let applied = DispatchSemaphore(value: 0)
            setNetworkSettings(networkSettings) { error in
                systemError = error
                applied.signal()
            }
            if applied.wait(timeout: .now() + 5) == .timedOut { // WireGuardAdapter does the same: it may never be called
                wg_log(.error, staticMessage: "setTunnelNetworkSettings timed out after 5 seconds; proceeding anyway")
                return nil
            }
            return systemError
        } catch {
            return error
        }
    }

    /// The coordinator's last answers, one file per key: the tunnel starts with them when the coordinator is unreachable.
    private func statePath() -> String {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("managed-\(tunnelConfiguration.interface.privateKey.publicKey.hexKey).json").path
    }
}
