import Foundation
import SealedMessage

public enum ServerError: Error, Equatable {
    /// No network, no answer in time, or a connection that cannot be trusted.
    case unreachable
    case unauthorized
    case invalidInvite
    case notFound
    case deviceExists
    case outOfOrder(last: Int64)
    case notActive
    /// The server is there but does not work, or answers something else than the contract.
    case broken
    /// The request itself is wrong: repeating it cannot help.
    case refused(String)
}

public enum SharingState: String, Codable, Sendable { case active, paused, blocked }

/// What this phone declares about itself.
public enum DeclaredStatus: Equatable, Sendable {
    case active
    /// Without seconds the pause has no end.
    case paused(seconds: Int?)
    case blocked
}

public struct Share: Equatable, Sendable {
    public let id: DeviceID
    public let confirmedByMe, confirmedByPeer: Bool
}

/// One answer of `GET /v1/positions`. All times are Unix seconds of the server.
public struct Snapshot: Equatable, Sendable {
    public struct Status: Codable, Equatable, Sendable {
        public var state: SharingState
        public var since: Int64
        public var until: Int64?
    }

    public struct Peer: Equatable, Sendable {
        public var id: DeviceID
        public var status: Status
        public var box: Data?
        public var receivedAt: Int64?
    }

    public var now: Int64
    public var me: Status
    public var peers: [Peer]
}

public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

/// The calls of protocol/README.md, section 2.
public struct ServerClient: Sendable {
    private let server: ServerAddress
    private let token: Secret
    private let transport: Transport

    public init(server: ServerAddress, token: Secret, transport: @escaping Transport = ServerClient.network) {
        self.server = server
        self.token = token
        self.transport = transport
    }

    public func register(_ id: DeviceID, invite: Secret) async throws(ServerError) {
        struct Body: Encodable { let invite, id, token: String }
        try await call("POST", "devices", Body(invite: invite.hex, id: id.hex, token: token.hex), isOpen: true)
    }

    public func deleteDevice() async throws(ServerError) { try await call("DELETE", "devices/me") }

    public func newInvite() async throws(ServerError) -> Secret {
        struct Answer: Decodable { let invite: String }
        guard let invite = Secret(hex: try await ask("POST", "invites", as: Answer.self).invite) else { throw .broken }
        return invite
    }

    public func shares() async throws(ServerError) -> [Share] {
        struct Answer: Decodable {
            struct Item: Decodable { let id: String; let confirmedByMe, confirmedByPeer: Bool }
            let shares: [Item]
        }
        return try list(await ask("GET", "shares", as: Answer.self).shares) { item in
            DeviceID(hex: item.id).map {
                Share(id: $0, confirmedByMe: item.confirmedByMe, confirmedByPeer: item.confirmedByPeer)
            }
        }
    }

    /// True when the other phone has confirmed too.
    public func confirm(_ id: DeviceID) async throws(ServerError) -> Bool {
        struct Answer: Decodable { let active: Bool }
        return try await ask("POST", "shares/\(id.hex)/confirm", as: Answer.self).active
    }

    public func removeShare(_ id: DeviceID) async throws(ServerError) { try await call("DELETE", "shares/\(id.hex)") }

    public func declare(_ status: DeclaredStatus, order: Int64) async throws(ServerError) {
        struct Body: Encodable { let order: Int64; let state: SharingState; var seconds: Int? }
        let body = switch status {
        case .active: Body(order: order, state: .active)
        case .paused(let seconds): Body(order: order, state: .paused, seconds: seconds)
        case .blocked: Body(order: order, state: .blocked)
        }
        try await call("PUT", "status", body)
    }

    /// Returns the phones that do not share with this one: their boxes were not kept.
    public func send(_ boxes: [DeviceID: Data], order: Int64) async throws(ServerError) -> [DeviceID] {
        struct Item: Encodable { let to: String; let box: Data }
        struct Body: Encodable { let order: Int64; let positions: [Item] }
        struct Answer: Decodable { let notShared: [String] }
        let body = Body(order: order, positions: boxes.map { Item(to: $0.key.hex, box: $0.value) })
        return try list(await ask("PUT", "positions", body, as: Answer.self).notShared, DeviceID.init(hex:))
    }

    public func positions() async throws(ServerError) -> Snapshot {
        struct Status: Decodable { let state: SharingState; let since: Int64; let until: Int64? }
        struct Peer: Decodable {
            let id: String
            let state: SharingState
            let since: Int64
            let until, receivedAt: Int64?
            let box: Data?
        }
        struct Answer: Decodable { let now: Int64; let `self`: Status; let peers: [Peer] }
        let answer = try await ask("GET", "positions", as: Answer.self)
        return Snapshot(
            now: answer.now,
            me: .init(state: answer.`self`.state, since: answer.`self`.since, until: answer.`self`.until),
            peers: try list(answer.peers) { peer in
                DeviceID(hex: peer.id).map {
                    .init(
                        id: $0, status: .init(state: peer.state, since: peer.since, until: peer.until),
                        box: peer.box, receivedAt: peer.receivedAt
                    )
                }
            }
        )
    }

    /// `token` is how Apple reaches this phone, `alerts` whether it shows notifications.
    public func setWake(_ token: Data, alerts: Bool) async throws(ServerError) {
        struct Body: Encodable { let token: String; let alerts: Bool }
        try await call("PUT", "wake", Body(token: token.map { String(format: "%02x", $0) }.joined(), alerts: alerts))
    }

    /// Asks these phones for a fresh position, or shows a notification on them.
    public func ask(_ ids: [DeviceID], alert: Bool) async throws(ServerError) -> (now: Int64, asks: [AskAnswer]) {
        struct Body: Encodable { let ids: [String]; let alert: Bool }
        struct Answer: Decodable {
            struct Item: Decodable { let id, result: String; let askedAt: Int64? }
            let now: Int64
            let asks: [Item]
        }
        let answer = try await ask("POST", "asks", Body(ids: ids.map(\.hex), alert: alert), as: Answer.self)
        return (answer.now, try list(answer.asks) { item in
            DeviceID(hex: item.id).map { AskAnswer(id: $0, result: .init(rawValue: item.result) ?? .failed, askedAt: item.askedAt) }
        })
    }

    /// Whether this server can reach the other phones: not when it is an old one, or has no key of Apple. Asking
    /// nobody is refused by those that can. Nil without a clear answer.
    public func canAsk() async -> Bool? {
        do throws(ServerError) {
            _ = try await ask([], alert: false)
            return true
        } catch .notFound {
            return false
        } catch .refused {
            return true
        } catch {
            return nil
        }
    }

    // MARK: One request

    private func list<Item, Value>(_ items: [Item], _ value: (Item) -> Value?) throws(ServerError) -> [Value] {
        let values = items.compactMap(value)
        guard values.count == items.count else { throw .broken }
        return values
    }

    private func ask<Answer: Decodable>(
        _ method: String, _ path: String, _ body: (any Encodable)? = nil, as type: Answer.Type
    ) async throws(ServerError) -> Answer {
        let data = try await call(method, path, body)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw .broken }
        return answer
    }

    @discardableResult
    private func call(
        _ method: String, _ path: String, _ body: (any Encodable)? = nil, isOpen: Bool = false
    ) async throws(ServerError) -> Data {
        var request = URLRequest(url: server.url.appending(path: "/v1/" + path))
        request.httpMethod = method
        if !isOpen { request.setValue("Bearer \(token.hex)", forHTTPHeaderField: "Authorization") }
        if let body {
            guard let data = try? JSONEncoder().encode(body) else { throw .refused("encoding") }
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let answer: (Data, URLResponse)
        do { answer = try await transport(request) } catch { throw .unreachable }
        guard let status = (answer.1 as? HTTPURLResponse)?.statusCode else { throw .broken }
        guard !(200...299).contains(status) else { return answer.0 }
        throw Self.error(status, answer.0)
    }

    /// Numbers of requests are milliseconds since 1970, and 2^53 - 1 is the last that a server takes. This phone goes
    /// on from the one it is told: a false one, near the end, would leave it without numbers for ever.
    private static let believable: ClosedRange<Int64> = 0...(1 << 52)

    private static func error(_ status: Int, _ data: Data) -> ServerError {
        struct Answer: Decodable { let error: String; let last: Int64? }
        // Without a readable body it is not our server speaking, but Caddy or a network in between.
        guard (400...499).contains(status), let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            return .broken
        }
        return switch answer.error {
        case "unauthorized": .unauthorized
        case "invalid_invite": .invalidInvite
        case "not_found": .notFound
        case "device_exists": .deviceExists
        case "out_of_order": answer.last.flatMap { believable.contains($0) ? .outOfOrder(last: $0) : nil } ?? .broken
        case "not_active": .notActive
        default: .refused(answer.error)
        }
    }

    // MARK: Network

    /// Nothing is written to the disk, and a redirect never carries the token elsewhere.
    public static let network: Transport = { request in
        try await session.data(for: request, delegate: NoRedirects.shared)
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.timeoutIntervalForResource = 15
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        return URLSession(configuration: settings)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        static let shared = NoRedirects()

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}
