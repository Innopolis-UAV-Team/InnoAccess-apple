// SPDX-License-Identifier: MIT

import Foundation

/// The part of a tunnel's screen that only a managed tunnel has, on both systems: its node, what the user can choose, and
/// the speed test.
class ManagedTunnelViewModel {
    enum Setting: CaseIterable {
        case node
        case exit
        case transport
        case stats

        var title: String {
            switch self {
            case .node: return tr("Preferred node")
            case .exit: return tr("Exit")
            case .transport: return tr("Connect over")
            case .stats: return tr("Quality statistics")
            }
        }
    }

    /// wgpclient.StatsDisclaimer: keep the same text. The app has no Go library to ask.
    static let statsDisclaimer = """
        When this is on, every 30 seconds the app sends connection quality figures to your VPN server: ping times, packet loss, how long connections last, how fast they were and how much data each carried in total, which VPN node and connection method was used, and your operating system. It never sends what you browse, which sites or apps you use, or how much traffic each of them used.

        Your server looks up which internet provider (network number, "ASN") the report came from, to tell which networks interfere with the VPN, and keeps only that provider's name in these statistics, never your IP address. A provider appears by name only once at least 5 users have reported from it; until then it counts as "other". If you are the only user on a small network, your reports can still be told apart from others'. Turn this off if that matters to you.

        To count users per provider, the server remembers for 24 hours, in memory only, which provider you reported from. It does not store your figures with your name.
        """

    private static let transports = [
        ManagedChoice(name: tr("Automatic"), id: "auto"),
        ManagedChoice(name: "WireGuard", id: "plain"),
        ManagedChoice(name: "AmneziaWG", id: "awg"),
        ManagedChoice(name: tr("WebSocket over TLS"), id: "tls")
    ]
    private static let statsChoices = [
        ManagedChoice(name: tr("not shared"), id: "off"),
        ManagedChoice(name: tr("shared with the VPN server"), id: "on")
    ]

    private let tunnelsManager: TunnelsManager
    private let tunnel: TunnelContainer
    private var status: ManagedStatus? // nil: not connected, or no answer yet
    private var isActive = false
    private(set) var isTestingSpeed = false

    init(tunnelsManager: TunnelsManager, tunnel: TunnelContainer) {
        self.tunnelsManager = tunnelsManager
        self.tunnel = tunnel
    }

    var nodeDescription: String {
        guard isActive else { return tr("not connected") }
        guard let status = status, !status.nodeName.isEmpty else { return tr("connecting…") }
        return tr(format: "%1$@ over %2$@", status.nodeName, Self.transportName(status.transport))
    }

    var speedTestTitle: String {
        return isTestingSpeed ? tr("Testing for up to 10 s…") : tr("Test speed (up to 100 MB)")
    }

    var canTestSpeed: Bool {
        return !isTestingSpeed && !(status?.nodeIp ?? "").isEmpty
    }

    /// What the user can choose, and the index of the present choice. Empty: the tunnel must be connected for it.
    func choices(for setting: Setting) -> (choices: [ManagedChoice], selected: Int) {
        let choices: [ManagedChoice]
        let selected: String?
        switch setting {
        case .node:
            choices = status?.nodeChoices ?? []
            selected = status?.preferredNode
        case .exit:
            choices = status?.exitChoices ?? []
            selected = status?.assignedExit
        case .transport:
            choices = Self.transports
            selected = tunnel.tunnelConfiguration?.managedValue("strategy")
        case .stats:
            choices = Self.statsChoices
            selected = tunnel.tunnelConfiguration?.managedValue("stats")
        }
        return (choices, choices.firstIndex { $0.id == selected } ?? 0)
    }

    /// Asks the extension what the tunnel does now.
    func refresh(onChange: @escaping () -> Void) {
        tunnel.sendManagedMessage(.status) { [weak self] answer in
            guard let self = self else { return }
            let status = answer.flatMap { try? JSONDecoder().decode(ManagedStatus.self, from: Data($0.utf8)) }
            let isActive = self.tunnel.status == .active
            guard status != self.status || isActive != self.isActive else { return }
            self.status = status
            self.isActive = isActive
            onChange()
        }
    }

    /// The completion handler gets an error message, or nil. Turning the statistics on needs the user's consent first.
    func choose(_ choice: ManagedChoice, for setting: Setting, completionHandler: @escaping (String?) -> Void) {
        let (choices, selected) = choices(for: setting)
        guard choices.indices.contains(selected), choices[selected] != choice else {
            completionHandler(nil)
            return
        }
        switch setting {
        case .node: send(.chooseNode, choice.id, completionHandler: completionHandler)
        case .exit: send(.chooseExit, choice.id, completionHandler: completionHandler)
        case .transport: save("strategy", choice.id, completionHandler: completionHandler)
        case .stats: save("stats", choice.id, completionHandler: completionHandler)
        }
    }

    /// The completion handler gets the title and the text to show.
    func testSpeed(completionHandler: @escaping (String, String) -> Void) {
        guard canTestSpeed, let status = status else { return }
        isTestingSpeed = true
        measureDownload(from: status.nodeIp) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isTestingSpeed = false
                switch result {
                case .failure(let error):
                    completionHandler(tr("The speed test failed"), error.localizedDescription)
                case .success(let bps):
                    completionHandler(tr(format: "Speed of %@", self.tunnel.name),
                                      tr(format: "%1$.1f Mbit/s from node %2$@ over %3$@", bps / 1e6, status.node, Self.transportName(status.transport)))
                    self.report(["Jumper": status.node, "Transport": status.transport, "Bps": bps])
                }
            }
        }
    }

    /// The extension passes it on only if the user shares the statistics.
    private func report(_ speed: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: speed) else { return }
        send(.reportSpeed, String(decoding: json, as: UTF8.self)) { error in
            if let error = error {
                wg_log(.error, message: "The speed test was not reported: \(error)")
            }
        }
    }

    private static func transportName(_ id: String) -> String {
        return transports.first { $0.id == id }?.name ?? "WireGuard"
    }

    private func send(_ message: ManagedMessage, _ text: String, completionHandler: @escaping (String?) -> Void) {
        tunnel.sendManagedMessage(message, text) { answer in
            completionHandler(answer == ManagedMessage.done ? nil : answer ?? tr("The VPN is not connected."))
        }
    }

    /// Saves a "# wgp-" line of the config; a running tunnel restarts with it.
    private func save(_ key: String, _ value: String, completionHandler: @escaping (String?) -> Void) {
        guard let changed = tunnel.tunnelConfiguration?.withManagedValue(key, value) else { return }
        tunnelsManager.modify(tunnel: tunnel, tunnelConfiguration: changed, onDemandOption: tunnel.onDemandOption) { error in
            completionHandler(error?.alertText.message)
        }
    }
}
