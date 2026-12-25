import Foundation

/// `.distantFuture` means "until resumed", nil means not paused.
public func pauseActive(end: Date?, now: Date) -> Bool {
    guard let end else { return false }
    return now < end
}

/// The pause outlives the process and a restart. iOS can launch the app before
/// the first unlock, when preferences read as empty: that is why this is a file
/// without protection, and why a file that cannot be read counts as a pause.
public final class PauseStore: Sendable {
    private let file: URL

    public init(folder: URL) {
        file = folder.appending(path: "pause")
    }

    public var end: Date? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let text = try? String(contentsOf: file, encoding: .utf8), let seconds = TimeInterval(text) else {
            return .distantFuture
        }
        return Date(timeIntervalSince1970: seconds)
    }

    public var isActive: Bool { pauseActive(end: end, now: .now) }

    public func setEnd(_ end: Date?) throws {
        if let end {
            try Data("\(end.timeIntervalSince1970)".utf8).write(to: file, options: [.atomic, .noFileProtection])
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
