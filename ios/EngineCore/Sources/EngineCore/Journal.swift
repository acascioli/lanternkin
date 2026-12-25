import Foundation
import Synchronization

/// The only details the diary accepts. There is no key for a position.
public enum DetailKey: String, Sendable {
    case source, accuracy, reason, ok, ms, message, cause, background, mode, age
}

/// Local diary of what the engine did. It never contains coordinates.
public final class Journal: Sendable {
    private struct State {
        /// Lines not on disk yet: before the first unlock after a restart the file cannot be opened.
        var waiting = ""
        var lastPrune: Date?
    }

    private static let keep: TimeInterval = 72 * 3_600
    private static let pruneEvery: TimeInterval = 3_600

    private let file: URL
    private let clock: @Sendable () -> Date
    private let state = Mutex(State())

    public init(folder: URL, clock: @escaping @Sendable () -> Date = { .now }) {
        file = folder.appending(path: "journal.jsonl")
        self.clock = clock
    }

    public func record(
        _ type: String,
        _ engineState: EngineState,
        batteryPct: Int,
        charging: Bool,
        _ detail: [(DetailKey, String)] = []
    ) {
        let now = clock()
        let fields = detail.map { "\(quote($0.rawValue)):\(quote(mask($1)))" }.joined(separator: ",")
        let line = "{\"at\":\(milliseconds(now)),\"type\":\(quote(type)),\"state\":\"\(engineState.rawValue.uppercased())\","
            + "\"battery\":\(batteryPct),\"charging\":\(charging),\"detail\":{\(fields)}}\n"
        state.withLock { state in
            state.waiting += line
            if state.lastPrune.map({ now.timeIntervalSince($0) >= Self.pruneEvery }) ?? true { prune(now, &state) }
            flush(&state)
        }
    }

    /// The diary file, holding the last 72 hours.
    public func export() -> URL {
        state.withLock { state in
            flush(&state)
            prune(clock(), &state)
        }
        return file
    }

    public func erase() {
        state.withLock { state in
            state.waiting = ""
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func flush(_ state: inout State) {
        guard !state.waiting.isEmpty else { return }
        do {
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(state.waiting.utf8))
            state.waiting = ""
        } catch {
            // Kept in memory: the next line tries again.
        }
    }

    private func prune(_ now: Date, _ state: inout State) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let oldest = milliseconds(now) - Int64(Self.keep * 1_000)
        let fresh = text.split(separator: "\n").filter { (timestamp($0) ?? .min) >= oldest }
        let kept = fresh.map { $0 + "\n" }.joined()
        if (try? Data(kept.utf8).write(to: file, options: .atomic)) != nil { state.lastPrune = now }
    }
}

private func milliseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1_000).rounded())
}

private func timestamp(_ line: Substring) -> Int64? {
    let prefix = "{\"at\":"
    guard line.hasPrefix(prefix) else { return nil }
    return Int64(line.dropFirst(prefix.count).prefix { $0.isNumber })
}

/// Hides any number precise enough to be a coordinate.
private func mask(_ text: String) -> String {
    text.replacing(#/\d+[.,]\d{4,}/#, with: "#")
}

private func quote(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case _ where scalar.value < 32: out += String(format: "\\u%04x", scalar.value)
        default: out.unicodeScalars.append(scalar)
        }
    }
    return out + "\""
}
