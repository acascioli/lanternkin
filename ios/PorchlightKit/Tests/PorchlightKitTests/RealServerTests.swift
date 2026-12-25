#if os(macOS)
import Foundation
import SealedMessage
import Testing

@testable import PorchlightKit

private let go = ["/opt/homebrew/bin/go", "/usr/local/go/bin/go", "/usr/local/bin/go", "/usr/bin/go"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

/// The server of this repository, with an empty database, on a free port.
private final class LocalServer {
    private static let folder = URL(filePath: #filePath).appending(path: "../../../../../server").standardized
    private let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let process = Process()
    let address: ServerAddress

    init() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let port = Int.random(in: 20_000...50_000)
        address = ServerAddress("http://127.0.0.1:\(port)")!
        let build = Process()
        build.executableURL = URL(filePath: go!)
        build.arguments = ["build", "-o", home.appending(path: "server").path, "."]
        build.currentDirectoryURL = Self.folder
        try build.run()
        build.waitUntilExit()
        try #require(build.terminationStatus == 0)
        prepare(process, "serve", ["LISTEN": "127.0.0.1:\(port)"])
        try process.run()
        for _ in 0..<100 {
            if (try? await URLSession.shared.data(from: address.url)) != nil { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw URLError(.cannotConnectToHost)
    }

    deinit {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: home)
    }

    func firstInvite() throws -> Secret {
        let command = Process(), output = Pipe()
        prepare(command, "invite", [:])
        command.standardOutput = output
        try command.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return try #require(Secret(hex: String(text.prefix(64))))
    }

    private func prepare(_ process: Process, _ command: String, _ settings: [String: String]) {
        process.executableURL = home.appending(path: "server")
        process.arguments = [command]
        process.environment = settings.merging(["DATABASE": home.appending(path: "test.db").path]) { $1 }
    }
}

@Suite(.enabled(if: go != nil, "Go is not installed")) struct RealServerTests {
    @Test func twoPhonesPairShareAndSayGoodbye() async throws {
        let server = try await LocalServer()
        let anna = Phone(), marco = Phone()
        let annaStore = anna.launch(), marcoStore = marco.launch()
        let annaPairing = Pairing(accounts: annaStore), marcoPairing = Pairing(accounts: marcoStore)

        let first = PairingCode.first(server: server.address, invite: try server.firstInvite())
        #expect(try await annaPairing.scan(first.text, myName: "Anna") == .registered)

        guard case .person(let annaCard, isKnown: false, sameName: nil) =
            try await marcoPairing.scan(annaPairing.myCode().text, myName: "Marco") else { throw Problem.notReady }
        #expect(annaCard.name == "Anna")
        #expect(try await marcoPairing.confirm(annaCard) == false)
        guard case .person(let marcoCard, isKnown: false, sameName: nil) =
            try await annaPairing.scan(marcoPairing.myCode().text, myName: "Anna") else { throw Problem.notReady }
        #expect(try await annaPairing.confirm(marcoCard))

        // Anna sends, Marco reads.
        let annaAccount = try ready(annaStore), marcoAccount = try ready(marcoStore)
        let annaClient = ServerClient(server: server.address, token: annaAccount.token)
        let marcoClient = ServerClient(server: server.address, token: marcoAccount.token)
        let order = try annaStore.nextOrder()
        let sent = position(counter: order)
        let box = try PositionMessage.seal(sent, from: annaAccount.identity, to: marcoCard.contact)
        #expect(try await annaClient.send([marcoCard.contact.id: box], order: order) == [])
        let peer = try #require(try await marcoClient.positions().peers.first)
        #expect(peer.id == annaCard.contact.id)
        #expect(try PositionMessage.open(#require(peer.box), from: annaCard.contact, to: marcoAccount.identity, after: -1) == sent)

        await #expect(throws: ServerError.outOfOrder(last: order)) { try await annaClient.declare(.active, order: 1) }
        try await annaClient.declare(.paused(seconds: 60), order: annaStore.nextOrder())
        await #expect(throws: ServerError.notActive) { try await annaClient.send([marcoCard.contact.id: box], order: annaStore.nextOrder()) }
        #expect(try await marcoClient.positions().peers.first?.status.state == .paused)

        try await marcoPairing.revoke(annaCard.contact.id)
        #expect(try await annaClient.shares().isEmpty)
        #expect(marcoStore.people.all.isEmpty)
    }
}
#endif
