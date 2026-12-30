// SPDX-License-Identifier: MIT

// Runs ManagedTunnel with the real Go library on a real utun interface; only the system's setTunnelNetworkSettings is faked.
// See run.sh.

import Foundation
import Network
import NetworkExtension
import os

func wg_log(_ type: OSLogType, staticMessage msg: StaticString) { print("log: \(msg)") }
func wg_log(_ type: OSLogType, message msg: String) { print("log: \(msg)") }

enum PacketTunnelProviderError: String, Error { // of NETunnelProviderProtocol+Extension.swift, which needs the keychain
    case couldNotStartBackend
    case couldNotSetNetworkSettings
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

let shared = parsed.withManagedValue("stats", "on").withManagedValue("strategy", "awg").withManagedValue("strategy", "tls")
check(shared.managedValue("stats") == "on" && shared.managedValue("strategy") == "tls" && shared.managedLines.count == 6, "a setting is saved once")
check(shared != parsed && parsed.managedValue("stats") == nil && shared.managedValue("jumper") == "node-a 127.0.0.1:9", "the rest stays")

let connected = try JSONDecoder().decode(ManagedStatus.self, from: Data("""
    {"Jumper": "a (192.0.2.1:51820)", "NodeId": "a", "JumperIp": "10.99.0.1", "Transport": "awg", "Jumpers": [{"NodeId": "a", "Port": 1}, {"NodeId": "b"}],
     "Exits": [{"PeerId": "p1", "Name": "one", "IsDefault": false}, {"PeerId": "p2", "Name": "two", "IsDefault": true}],
     "PreferredJumper": "b", "AssignedExit": ""}
    """.utf8))
check(connected.nodeName == "a" && connected.nodeChoices.map { $0.id } == ["any", "a", "b"], "the nodes to choose from")
check(connected.exitChoices.map { $0.id } == ["default", "p1", "p2", "none"] && connected.exitChoices[0].name == "default (two)", "the exits")

let portalKey = "mdRsUdpitJshfdCfrMqqtIk16KE+Qx6WPUCEOPdHwVM="
let portalLines = coordinatorLines(base: "https://vpn.example.com", answer: Data(#"{"Key": "\#(portalKey)", "Ips": ["192.0.2.1", "2001:db8::1"]}"#.utf8))
check(portalLines == ["# wgp-coordinator = https://vpn.example.com", "# wgp-coordinator-ip = 192.0.2.1", "# wgp-coordinator-ip = 2001:db8::1",
                      "# wgp-coordinator-key = \(portalKey)"], "the portal's lines: \(portalLines ?? [])")
let imported = try TunnelConfiguration(fromWgQuickConfig: "[Interface]\nPrivateKey = \(portalKey)\nAddress = 10.99.0.2/32\n", called: "plain")
check(!imported.isManaged, "a plain config")
imported.managedLines = (portalLines ?? []) + imported.managedLines
check(try TunnelConfiguration(fromWgQuickConfig: imported.asWgQuickConfig(), called: "plain").isManaged, "a plain config becomes managed")
for answer in ["", "<html>", #"{"Key": "short", "Ips": null}"#, #"{"Key": "\#(portalKey)", "Ips": ["192.0.2.1\n# wgp-stats = on"]}"#] {
    check(coordinatorLines(base: "https://vpn.example.com", answer: Data(answer.utf8)) == nil, "no portal: \(answer)")
}

/// The speed test's result with a node that gives this answer.
var nodeAnswer = Data()
let node = try NWListener(using: .tcp, on: 51999)
node.newConnectionHandler = { connection in
    connection.start(queue: .global())
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1000) { request, _, _, _ in
        check(String(decoding: request ?? Data(), as: UTF8.self).hasPrefix("GET /download?bytes=100000000 HTTP/1.0\r\n"), "the request")
        connection.send(content: nodeAnswer, contentContext: .finalMessage, completion: .contentProcessed { _ in })
    }
}
func speed() -> Result<Double, Error>? {
    var result: Result<Double, Error>?
    let measured = DispatchSemaphore(value: 0)
    measureDownload(from: "127.0.0.1") {
        result = $0
        measured.signal()
    }
    check(measured.wait(timeout: .now() + 12) == .success, "the speed test ends")
    return result
}
if case .failure(let error)? = speed() { print("ok: nobody listens: \(error.localizedDescription)") } else { check(false, "nobody listens") }
let listening = DispatchSemaphore(value: 0)
node.stateUpdateHandler = { if case .ready = $0 { listening.signal() } }
node.start(queue: .global())
check(listening.wait(timeout: .now() + 5) == .success, "a node for the speed test")
nodeAnswer = Data("HTTP/1.0 200 OK\r\nContent-Length: 20000000\r\n\r\n".utf8) + Data(count: 20_000_000)
if case .success(let bps)? = speed() { print("ok: \(Int(bps / 1e6)) Mbit/s"); check(bps > 1e6, "a speed") } else { check(false, "the speed test") }
nodeAnswer = Data("HTTP/1.0 503 Service Unavailable\r\n\r\nbusy".utf8)
if case .failure(let error)? = speed() { check(error.localizedDescription.contains("503"), "a busy node") } else { check(false, "a busy node") }

openUtun()
// without the VPN entitlement the system creates no provider; the adapter only needs one for tunnels of its own
let adapter = WireGuardAdapter(with: NEPacketTunnelProvider()) { _, message in print("go: \(message)") }
check(adapter.interfaceName?.hasPrefix("utun") == true, "the adapter finds the interface")

for round in 1...2 { // the system may start a tunnel again in the same process
    var settings: NEPacketTunnelNetworkSettings?
    let tunnel = ManagedTunnel(tunnelConfiguration: parsed, adapter: adapter) { newSettings, completionHandler in
        settings = newSettings
        completionHandler(nil)
    }
    let started = DispatchSemaphore(value: 0)
    var startError: Error?
    tunnel.start { error in
        startError = error
        started.signal()
    }
    check(started.wait(timeout: .now() + 20) == .success && startError == nil, "start \(round)")
    print("routes: \(settings?.ipv4Settings?.includedRoutes ?? []), excluded: \(settings?.ipv4Settings?.excludedRoutes ?? [])")
    check(settings?.mtu?.intValue ?? 0 >= 1280, "MTU")
    check(settings?.dnsSettings?.servers == ["10.99.0.1"] && settings?.dnsSettings?.searchDomains == ["example.com"], "DNS")
    check(settings?.ipv4Settings?.addresses == ["10.99.0.2"], "address")
    check(settings?.ipv4Settings?.includedRoutes?.contains { $0.destinationAddress == "0.0.0.0" } == true, "default route")

    var runtime: String?
    for _ in 0..<50 where runtime?.contains("public_key=") != true { // Go starts WireGuard after the settings
        usleep(100_000)
        runtime = tunnel.answer(.runtimeConfiguration)
    }
    check(runtime?.contains("endpoint=127.0.0.1:9") == true, "WireGuard runs")

    var statusAnswer = tunnel.answer(.status)
    for _ in 0..<150 where statusAnswer == nil { // after the first health check
        usleep(100_000)
        statusAnswer = tunnel.answer(.status)
    }
    print("status: \(statusAnswer ?? "none")")
    let status = try JSONDecoder().decode(ManagedStatus.self, from: Data((statusAnswer ?? "").utf8))
    check(status.nodeName == "node-a" && status.nodeIp.isEmpty && status.transport == "plain", "the status, without the coordinator")
    check(status.nodeChoices.map { $0.id } == ["any", "node-a"], "the nodes of the config")
    let refusal = tunnel.answer(.chooseNode, "node-a")
    check(refusal != nil && refusal != ManagedMessage.done, "a choice needs the coordinator: \(refusal ?? "")")
    check(tunnel.answer(.reportSpeed, #"{"Jumper": "node-a", "Transport": "plain", "Bps": 1.5}"#) == ManagedMessage.done, "a report, not shared")

    let stopping = Date()
    tunnel.stop()
    check(Date().timeIntervalSince(stopping) < 6 && tunnel.answer(.status) == nil, "stop \(round)")
}
