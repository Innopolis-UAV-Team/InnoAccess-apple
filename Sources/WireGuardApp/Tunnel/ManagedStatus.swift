// SPDX-License-Identifier: MIT

import Foundation
import Network

/// One item of a picker.
struct ManagedChoice: Equatable {
    let name: String
    let id: String
}

/// What a managed tunnel does now: the parts of wgpclient.Live the app shows.
struct ManagedStatus: Decodable, Equatable {
    struct Node: Decodable, Equatable {
        let id: String

        enum CodingKeys: String, CodingKey {
            case id = "NodeId"
        }
    }

    struct Exit: Decodable, Equatable {
        let id: String
        let name: String
        let isDefault: Bool

        enum CodingKeys: String, CodingKey {
            case id = "PeerId"
            case name = "Name"
            case isDefault = "IsDefault"
        }
    }

    let jumper: String // the node in use, with its address
    let node: String // its id; empty if neither the config nor the coordinator named it
    let nodeIp: String // inside the tunnel; empty before the coordinator's first answer
    let transport: String
    let nodes: [Node]?
    let exits: [Exit]?
    let preferredNode: String
    let assignedExit: String

    enum CodingKeys: String, CodingKey {
        case jumper = "Jumper"
        case node = "NodeId"
        case nodeIp = "JumperIp"
        case transport = "Transport"
        case nodes = "Jumpers"
        case exits = "Exits"
        case preferredNode = "PreferredJumper"
        case assignedExit = "AssignedExit"
    }

    /// The node in use without its address; empty before the tunnel has one.
    var nodeName: String {
        return jumper.components(separatedBy: " (")[0]
    }

    var nodeChoices: [ManagedChoice] {
        guard let nodes = nodes else { return [] }
        return [ManagedChoice(name: tr("any"), id: "any")] + nodes.map { ManagedChoice(name: $0.id, id: $0.id) }
    }

    var exitChoices: [ManagedChoice] {
        guard nodes != nil else { return [] } // nothing is known yet
        let exits = self.exits ?? []
        let defaultName = exits.first { $0.isDefault }.map { tr(format: "default (%@)", $0.name) } ?? tr("default")
        return [ManagedChoice(name: defaultName, id: "default")] + exits.map { ManagedChoice(name: $0.name, id: $0.id) }
            + [ManagedChoice(name: tr("none (direct)"), id: "none")]
    }
}

struct SpeedTestError: LocalizedError {
    let errorDescription: String?
}

struct CoordinatorError: LocalizedError {
    let errorDescription: String?
}

/// Asks the portal for its key, trusting TLS, and gives on the main queue the lines that make a plain config managed, like
/// wgpclient.ManageText. The address may lack its https://; the system refuses plain HTTP.
func requestCoordinatorLines(address: String, completionHandler: @escaping (Result<[String], Error>) -> Void) {
    var base = address.contains("://") ? address : "https://" + address
    while base.hasSuffix("/") { base.removeLast() }
    guard let url = URL(string: base + "/api/v1/client/key"), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
        DispatchQueue.main.async {
            completionHandler(.failure(CoordinatorError(errorDescription: tr(format: "%@ is not an https address.", address))))
        }
        return
    }
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    URLSession.shared.dataTask(with: request) { data, response, error in
        let result = Result<[String], Error> {
            if let error = error { throw error }
            guard (response as? HTTPURLResponse)?.statusCode == 200, let lines = coordinatorLines(base: base, answer: data ?? Data()) else {
                throw CoordinatorError(errorDescription: tr(format: "%@ is not a VPN portal.", base))
            }
            return lines
        }
        DispatchQueue.main.async { completionHandler(result) }
    }.resume()
}

/// The lines for the portal's answer; nil if the answer is not a portal's.
func coordinatorLines(base: String, answer: Data) -> [String]? {
    struct KeyResponse: Decodable {
        let key: String
        let ips: [String]?

        enum CodingKeys: String, CodingKey {
            case key = "Key"
            case ips = "Ips"
        }
    }
    guard let response = try? JSONDecoder().decode(KeyResponse.self, from: answer), let key = PublicKey(base64Key: response.key) else { return nil }
    let ips = response.ips ?? []
    let isAddress = { (ip: String) in
        ip.allSatisfy { $0.isHexDigit || $0 == "." || $0 == ":" } && (IPv4Address(ip) != nil || IPv6Address(ip) != nil)
    }
    guard ips.allSatisfy(isAddress) else { return nil }
    let prefix = TunnelConfiguration.managedPrefix + "coordinator"
    return ["\(prefix) = \(base)"] + ips.map { "\(prefix)-ip = \($0)" } + ["\(prefix)-key = \(key.base64Key)"]
}

/// Downloads from the node through the tunnel for at most 10 s or 100 MB, like wgpclient.SpeedTest, and returns the bits per
/// second. The app does it because what the extension sends bypasses its tunnel. Not with URLSession, which refuses plain HTTP.
func measureDownload(from nodeIp: String, completionHandler: @escaping (Result<Double, Error>) -> Void) {
    let connection = NWConnection(host: NWEndpoint.Host(nodeIp), port: 51999, using: .tcp)
    let queue = DispatchQueue(label: "SpeedTest")
    var head = Data()
    var bodyStart: Date?
    var received = 0
    var isFinished = false

    func finish(_ error: Error? = nil) {
        guard !isFinished else { return }
        isFinished = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        if let error = error {
            completionHandler(.failure(error))
        } else if let bodyStart = bodyStart, received > 0 {
            completionHandler(.success(Double(received) * 8 / max(Date().timeIntervalSince(bodyStart), 0.001)))
        } else {
            completionHandler(.failure(SpeedTestError(errorDescription: tr("The node does not answer."))))
        }
    }

    func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { data, _, isComplete, error in
            if bodyStart != nil {
                received += data?.count ?? 0
            } else if let data = data {
                head.append(data)
                if let end = head.range(of: Data("\r\n\r\n".utf8)) {
                    let statusLine = String(decoding: head.prefix { $0 != 13 }, as: UTF8.self)
                    guard statusLine.contains(" 200 ") else {
                        finish(SpeedTestError(errorDescription: tr(format: "The node answered: %@", statusLine)))
                        return
                    }
                    bodyStart = Date()
                    received = head.count - end.upperBound
                }
            }
            if isComplete || error != nil {
                finish(error)
            } else if !isFinished {
                receive()
            }
        }
    }

    connection.stateUpdateHandler = { state in
        switch state {
        case .failed(let error), .waiting(let error): finish(error) // waiting: it would try again
        default: break
        }
    }
    connection.start(queue: queue)
    connection.send(content: Data("GET /download?bytes=100000000 HTTP/1.0\r\n\r\n".utf8), completion: .contentProcessed { _ in })
    receive()
    queue.asyncAfter(deadline: .now() + 10) { finish() } // out of time is a result
}
