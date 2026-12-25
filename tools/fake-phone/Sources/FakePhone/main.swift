// A phone made of files, to try the app with other people. It uses the same
// code as the app. Its key is NOT protected: only for tests.
import EngineCore
import Foundation
import PorchlightKit
import SealedMessage

let usage = """
    Usage: FakePhone <folder> <command>
      scan <name> <code>                                      read a code, and agree with whoever it belongs to
      code                                                    print my code
      send <lat> <lon> <accuracy m> <moving|still> <battery> [minutes ago]
      figure <number>                                         choose my figure, 0 for none
      pause <minutes>, resume                                 stop and start again
      people                                                  who I see
      revoke <name>                                           stop sharing with somebody
    """

struct FileVault: SecretVault {
    let file: URL
    func read() throws(VaultError) -> Data? { try? Data(contentsOf: file) }
    func write(_ data: Data) throws(VaultError) {
        do { try data.write(to: file, options: .atomic) } catch { throw .failed(0) }
    }
    func delete() throws(VaultError) { try? FileManager.default.removeItem(at: file) }
}

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

let words = CommandLine.arguments.dropFirst()
guard words.count >= 2 else { fail(usage) }
let folder = URL(filePath: words[1])
let rest = Array(words.dropFirst(2))
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

let accounts = AccountStore(vault: FileVault(file: folder.appending(path: "account.json")), previous: MemoryVault(), people: PeopleStore(folder: folder))
_ = accounts.load()
let pairing = Pairing(accounts: accounts)
let pause = PauseStore(folder: folder)
let sharing = Sharing(accounts: accounts, pause: pause, folder: folder, clock: { ProcessInfo.processInfo.systemUptime }) { report in
    print(report.kind, report.error.map { "\($0)" } ?? "ok")
}

switch (words[2], rest.count) {
case ("scan", 2):
    switch try await pairing.scan(rest[1], myName: rest[0]) {
    case .registered: print("registered")
    case .person(let card, _, let old):
        let isActive = try await pairing.confirm(card, replacing: old?.id)
        print(isActive ? "sharing with \(card.name)" : "\(card.name) still has to read my code")
    }
case ("code", 0):
    print(try await pairing.myCode().text)
case ("send", 5...6):
    guard let lat = Double(rest[0]), let lon = Double(rest[1]), let accuracy = Double(rest[2]), let battery = UInt8(rest[4]) else { fail(usage) }
    let age = rest.count > 5 ? (Double(rest[5]) ?? 0) * 60 : 0
    let fix = Fix(lat: lat, lon: lon, accuracyM: accuracy, at: .now - age)
    let isMoving = rest[3] == "moving"
    guard await sharing.submit(fix, isMoving ? .moving : .arrival, isMoving: isMoving, battery: battery) else { fail("not sent") }
case ("figure", 1):
    guard let number = UInt8(rest[0]), number == 0 || Figure(rawValue: number) != nil else { fail(usage) }
    try accounts.change { $0.figure = Figure(rawValue: number) }
case ("pause", 1):
    try await sharing.startPause(until: .now + (Double(rest[0]) ?? 60) * 60)
case ("resume", 0):
    try await sharing.endPause()
case ("people", 0):
    let inbox = Inbox(accounts: accounts, folder: folder, clock: { ProcessInfo.processInfo.systemUptime })
    print("the server says I am", try await inbox.refresh())
    for person in accounts.people.all {
        let status = PersonStatus(inbox.presence(of: person), person.last, .italian)
        print(person.card.name, person.figure.map { "(\($0))" } ?? "", "|", status.sentence, "|", status.facts.map { "\($0.label) \($0.value)" }.joined(separator: ", "))
    }
case ("revoke", 1):
    guard let person = accounts.people.all.first(where: { $0.card.name == rest[0] }) else { fail("unknown") }
    try await pairing.revoke(person.id)
default:
    fail(usage)
}
