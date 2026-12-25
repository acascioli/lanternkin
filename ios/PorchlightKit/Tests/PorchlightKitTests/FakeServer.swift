import Foundation
import Synchronization

@testable import PorchlightKit

/// Answers with what the test prepared, and remembers the requests.
final class FakeServer: Sendable {
    struct Request: Equatable, Sendable, CustomStringConvertible {
        let call: String
        let token: String?
        let body: String
        var description: String { call }
        var json: [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }
    }

    enum Answer: Sendable {
        case status(Int, String)
        case offline
        /// The request arrives and the answer is lost.
        case lost
        static let ok = Answer.status(204, "")
        static func problem(_ status: Int, _ code: String) -> Answer { .status(status, #"{"error":"\#(code)"}"#) }
    }

    private struct State {
        var requests: [Request] = []
        /// Answers by "METHOD path"; the last one of a list is repeated.
        var answers: [String: [Answer]] = [:]
        var isOffline = false
        var before: (@Sendable (Request) async -> Void)?
    }

    private let state = Mutex(State())

    var requests: [Request] { state.withLock { $0.requests } }
    var calls: [String] { requests.map(\.call) }
    func forget() { state.withLock { $0.requests = [] } }
    func answer(_ call: String, _ answers: Answer...) { state.withLock { $0.answers[call] = answers } }
    var isOffline: Bool {
        get { state.withLock { $0.isOffline } }
        set { state.withLock { $0.isOffline = newValue } }
    }
    /// Runs while a request is travelling.
    func whileTravelling(_ work: (@Sendable (Request) async -> Void)?) { state.withLock { $0.before = work } }

    var transport: Transport {
        { [self] request in
            let seen = Request(
                call: "\(request.httpMethod!) \(request.url!.path())",
                token: request.value(forHTTPHeaderField: "Authorization"),
                body: request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            )
            await state.withLock { $0.before }?(seen)
            if Task.isCancelled { throw URLError(.cancelled) }
            let answer = state.withLock { state -> Answer in
                if state.isOffline { return .offline }
                state.requests.append(seen)
                guard var list = state.answers[seen.call], let first = list.first else { return Self.usual(seen) }
                if list.count > 1 { list.removeFirst() }
                state.answers[seen.call] = list
                return first
            }
            guard case .status(let status, let body) = answer else { throw URLError(.notConnectedToInternet) }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    private static func usual(_ request: Request) -> Answer {
        switch request.call {
        case "POST /v1/devices": .status(201, "")
        case "POST /v1/invites": .status(201, #"{"invite":"\#(String(repeating: "ab", count: 32))","expiresAt":600}"#)
        case "PUT /v1/positions": .status(200, #"{"notShared":[]}"#)
        case let call where call.hasSuffix("/confirm"): .status(200, #"{"active":true}"#)
        default: .ok
        }
    }
}
