// SPDX-License-Identifier: MIT

// Runs ManagedTunnel with the real Go library on a real utun interface; only the system's setTunnelNetworkSettings is faked.
// See run.sh.

import Foundation
import NetworkExtension
import os

func wg_log(_ type: OSLogType, staticMessage msg: StaticString) { print("log: \(msg)") }
func wg_log(_ type: OSLogType, message msg: String) { print("log: \(msg)") }

enum PacketTunnelProviderError: String, Error { // of NETunnelProviderProtocol+Extension.swift, which needs the keychain
    case couldNotStartBackend
    case couldNotSetNetworkSettings
}

final class FakeProvider: NEPacketTunnelProvider {
    var applied: NEPacketTunnelNetworkSettings?

    override func setTunnelNetworkSettings(_ settings: NETunnelNetworkSettings?, completionHandler: ((Error?) -> Void)? = nil) {
        applied = settings as? NEPacketTunnelNetworkSettings
        completionHandler?(nil)
    }
}

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok: \(what)" : "FAILED: \(what)")
    if !ok { exit(1) }
}

/// What the system does for a real extension.
func openUtun() {
    let fd = socket(PF_SYSTEM, SOCK_DGRAM, 2 /* SYSPROTO_CONTROL */)
    var info = ctl_info()
    withUnsafeMutableBytes(of: &info.ctl_name) { $0.copyBytes(from: "com.apple.net.utun_control".utf8) }
    check(fd >= 0 && ioctl(fd, CTLIOCGINFO, &info) == 0, "utun control")
    var addr = sockaddr_ctl()
    addr.sc_len = UInt8(MemoryLayout<sockaddr_ctl>.size)
    addr.sc_family = UInt8(AF_SYSTEM)
    addr.ss_sysaddr = 2 // AF_SYS_CONTROL
    addr.sc_id = info.ctl_id
    let connected = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_ctl>.size)) }
    }
    check(connected == 0, "utun interface")
}

setbuf(stdout, nil) // a crash must not lose the output

let key = PrivateKey()
// nobody listens there: the tunnel starts without the coordinator
let text = """
# a comment
# wgp-coordinator = https://portal.example.com
# wgp-coordinator-ip = 127.0.0.1
# wgp-coordinator-key = \(PrivateKey().publicKey.base64Key)
# wgp-jumper = node-a 127.0.0.1:9
[Interface]
PrivateKey = \(key.base64Key)
Address = 10.99.0.2/32
DNS = 10.99.0.1, example.com
MTU = 1380
[Peer]
PublicKey = \(PrivateKey().publicKey.base64Key)
AllowedIPs = 0.0.0.0/0
Endpoint = 127.0.0.1:9
"""

let parsed = try TunnelConfiguration(fromWgQuickConfig: text)
check(parsed.isManaged && parsed.managedLines.count == 4, "the managed lines are read")
let again = try TunnelConfiguration(fromWgQuickConfig: parsed.asWgQuickConfig())
check(again == parsed && again.managedLines == parsed.managedLines, "the managed lines are written")
let plain = try TunnelConfiguration(fromWgQuickConfig: text.replacingOccurrences(of: "# wgp-", with: "# "))
check(!plain.isManaged && plain != parsed, "a config without them is a plain tunnel")

openUtun()
let provider = FakeProvider()
let adapter = WireGuardAdapter(with: provider) { _, message in print("go: \(message)") }
check(adapter.interfaceName?.hasPrefix("utun") == true, "the adapter finds the interface")

for round in 1...2 { // the system may start a tunnel again in the same process
    let tunnel = ManagedTunnel(tunnelConfiguration: parsed, adapter: adapter, provider: provider)
    let started = DispatchSemaphore(value: 0)
    var startError: Error?
    tunnel.start { error in
        startError = error
        started.signal()
    }
    check(started.wait(timeout: .now() + 20) == .success && startError == nil, "start \(round)")
    let settings = provider.applied
    print("routes: \(settings?.ipv4Settings?.includedRoutes ?? []), excluded: \(settings?.ipv4Settings?.excludedRoutes ?? [])")
    check(settings?.mtu?.intValue ?? 0 >= 1280, "MTU")
    check(settings?.dnsSettings?.servers == ["10.99.0.1"] && settings?.dnsSettings?.searchDomains == ["example.com"], "DNS")
    check(settings?.ipv4Settings?.addresses == ["10.99.0.2"], "address")
    check(settings?.ipv4Settings?.includedRoutes?.contains { $0.destinationAddress == "0.0.0.0" } == true, "default route")

    var runtime: String?
    for _ in 0..<50 where runtime?.contains("public_key=") != true { // Go starts WireGuard after the settings
        usleep(100_000)
        runtime = tunnel.runtimeConfiguration()
    }
    check(runtime?.contains("endpoint=127.0.0.1:9") == true, "WireGuard runs")

    let stopping = Date()
    tunnel.stop()
    check(Date().timeIntervalSince(stopping) < 6 && tunnel.runtimeConfiguration() == nil, "stop \(round)")
    provider.applied = nil
}
