import Foundation
import SealedMessage
import Testing

@testable import PorchlightKit

private let start = Date(timeIntervalSince1970: 50_000)
/// The clock of the server is another one.
private let serverStart: Int64 = 9_000

private func answer(_ result: AskAnswer.Result, _ askedAt: Int64? = serverStart) -> AskAnswer {
    AskAnswer(id: Identity.create().id, result: result, askedAt: askedAt)
}

@Suite struct AskingTests {
    @Test func aRequestIsFirstOnItsWayAndThenWaits() {
        var asking = Asking()
        #expect(asking.step(now: start) == .ready)
        asking.begin()
        #expect(asking.step(now: start) == .travelling)
        asking.took(answer(.sent), isAlert: false, serverNow: serverStart, now: start)
        #expect(asking.step(now: start + 119) == .waiting(since: start))
    }

    @Test func afterTwoMinutesNobodyHasAnswered() {
        var asking = Asking()
        asking.took(answer(.sent), isAlert: false, serverNow: serverStart, now: start)
        #expect(asking.step(now: start + 120) == .unanswered(since: start))
    }

    @Test func theServerAllowsAnotherOneAfterTwentyMinutes() {
        var asking = Asking()
        asking.took(answer(.sent), isAlert: false, serverNow: serverStart, now: start)
        #expect(asking.step(now: start + 1_199) == .unanswered(since: start))
        #expect(asking.step(now: start + 1_200) == .ready)
    }

    /// Somebody else asked ten minutes ago: that request counts for me too.
    @Test func anEarlierRequestKeepsItsTime() {
        var asking = Asking()
        asking.took(answer(.recent, serverStart - 600), isAlert: false, serverNow: serverStart, now: start)
        #expect(asking.step(now: start) == .unanswered(since: start - 600))
    }

    /// The numbers come from the server, and nonsense must not stop the app.
    @Test(arguments: [(Int64.max, Int64.min), (.max, -1), (.min, .max), (0, .min)])
    func impossibleTimesCountAsNow(now: Int64, askedAt: Int64) {
        for isAlert in [false, true] {
            var asking = Asking()
            asking.took(answer(.sent, askedAt), isAlert: isAlert, serverNow: now, now: start)
            #expect(asking.step(now: start) == (isAlert ? .alerted(at: start) : .waiting(since: start)))
        }
    }

    @Test func anAlertIsToldForHalfAnHour() {
        var asking = Asking()
        asking.took(answer(.sent), isAlert: false, serverNow: serverStart, now: start)
        asking.took(answer(.sent, serverStart + 300), isAlert: true, serverNow: serverStart + 300, now: start + 300)
        #expect(asking.step(now: start + 300) == .alerted(at: start + 300))
        #expect(asking.step(now: start + 2_099) == .alerted(at: start + 300))
        #expect(asking.step(now: start + 2_100) == .ready)
    }

    @Test func aRefusalSaysWhyAndTheNextRequestForgetsIt() {
        var asking = Asking()
        asking.took(answer(.unavailable, nil), isAlert: false, serverNow: serverStart, now: start)
        #expect(asking.problem == .unavailable)
        #expect(asking.step(now: start) == .ready)
        asking.begin()
        #expect(asking.problem == nil)
        asking.took(answer(.failed, nil), isAlert: false, serverNow: serverStart, now: start)
        #expect(asking.problem == .failed)
    }

    /// The first request stays on the screen, with the reason why the alert did not leave.
    @Test func aPhoneWithoutNotificationsRefusesOnlyTheAlert() {
        var asking = Asking()
        asking.took(answer(.sent), isAlert: false, serverNow: serverStart, now: start)
        asking.begin()
        asking.took(answer(.unavailable, nil), isAlert: true, serverNow: serverStart + 200, now: start + 200)
        #expect(asking.problem == .alertsOff)
        #expect(asking.step(now: start + 200) == .unanswered(since: start))
    }

    @Test func aRequestLostOnTheWayCanBeRepeated() {
        var asking = Asking()
        asking.begin()
        asking.failed()
        #expect(asking.step(now: start) == .ready)
        #expect(asking.problem == .failed)
    }

    @Test func onlyAPositionThatArrivedLaterIsAnAnswer() {
        var asking = Asking()
        let before = Received(position: position(counter: 1), receivedAt: serverStart - 1)
        // Read a moment before the request, by the clock of that phone: it is an answer all the same.
        let after = Received(position: position(counter: 2, fixedAt: 0, sentAt: 40), receivedAt: serverStart + 20)
        #expect(!asking.isAnswered(by: after))
        asking.took(answer(.sent), isAlert: false, serverNow: serverStart, now: start)
        #expect(!asking.isAnswered(by: nil))
        #expect(!asking.isAnswered(by: before))
        #expect(asking.isAnswered(by: after))
    }

    /// Without this the button could be pressed, and nothing at all would happen.
    @Test func whoHasJustAnsweredCanBeAskedAgainLater() {
        var asking = Asking()
        let last = Received(position: position(counter: 1), receivedAt: serverStart - 290)
        asking.took(answer(.recent, serverStart - 300), isAlert: false, last: last, serverNow: serverStart, now: start)
        #expect(asking.step(now: start) == .answered(until: start + 900))
        // It must stay on the screen, though the answer is there.
        #expect(!asking.isAnswered(by: last))
        #expect(asking.step(now: start + 900) == .ready)
        asking.begin()
        asking.took(answer(.sent, serverStart + 900), isAlert: false, last: last, serverNow: serverStart + 900, now: start + 900)
        #expect(asking.step(now: start + 900) == .waiting(since: start + 900))
    }

    @Test(arguments: [(true, 299.0, false), (true, 300, true), (false, 899, false), (false, 900, true)])
    func openingTheMapAsksOnlyForOldPositions(isMoving: Bool, age: TimeInterval, expected: Bool) {
        #expect(Presence.live(seen: start - age).isWorthAsking(isMoving: isMoving, now: start) == expected)
        #expect(Presence.silent(seen: start - age).isWorthAsking(isMoving: isMoving, now: start) == expected)
    }

    @Test func nothingIsAskedToWhoDoesNotShare() {
        for presence in [
            Presence.notAgreed, .stopped, .undated, .paused(since: start, until: nil), .pauseEnded(at: start), .blocked(since: start),
        ] {
            #expect(!presence.canBeAsked)
            #expect(!presence.isWorthAsking(isMoving: false, now: start))
        }
        #expect(Presence.waiting.canBeAsked)
        #expect(Presence.waiting.isWorthAsking(isMoving: false, now: start))
    }
}

@Suite struct AskCallTests {
    private let server = FakeServer()
    private var client: ServerClient { ServerClient(server: testServer, token: .random(), transport: server.transport) }

    @Test func theTokenOfAppleReachesTheServer() async throws {
        try await client.setWake(Data([0xAB, 0x01]), alerts: true)
        let request = try #require(server.requests.first)
        #expect(request.call == "PUT /v1/wake")
        #expect(request.json["token"] as? String == "ab01")
        #expect(request.json["alerts"] as? Bool == true)
    }

    @Test func theAnswerIsReadForEveryPerson() async throws {
        let (anna, marco, luca) = (Identity.create().id, Identity.create().id, Identity.create().id)
        server.answer("POST /v1/asks", .status(200, """
        {"now":700,"asks":[{"id":"\(anna.hex)","result":"sent","askedAt":700},{"id":"\(marco.hex)","result":"unavailable"},\
        {"id":"\(luca.hex)","result":"something new"}]}
        """))
        let answer = try await client.ask([anna, marco, luca], alert: false)
        #expect(answer.now == 700)
        #expect(answer.asks == [
            AskAnswer(id: anna, result: .sent, askedAt: 700), AskAnswer(id: marco, result: .unavailable, askedAt: nil),
            AskAnswer(id: luca, result: .failed, askedAt: nil),
        ])
        #expect(server.requests[0].json["ids"] as? [String] == [anna.hex, marco.hex, luca.hex])
        #expect(server.requests[0].json["alert"] as? Bool == false)
    }

    /// The button is shown only where it can work, and finding out must wake nobody.
    @Test func findsOutWhetherTheServerCanAsk() async {
        server.answer("POST /v1/asks", .problem(400, "bad_request"))
        #expect(await client.canAsk() == true)
        #expect((server.requests[0].json["ids"] as? [String])?.isEmpty == true)
        server.answer("POST /v1/asks", .problem(404, "not_found"))
        #expect(await client.canAsk() == false)
        server.answer("POST /v1/asks", .problem(503, "busy"))
        #expect(await client.canAsk() == nil)
    }

    /// The server of version 0.2 does not know the call.
    @Test func anOldServerIsRecognised() async {
        server.answer("PUT /v1/wake", .problem(404, "not_found"))
        await #expect(throws: ServerError.notFound) { try await client.setWake(Data([1]), alerts: false) }
    }
}

@Suite struct AskLimitTests {
    private let phone = Phone()

    @Test func onePositionEveryTenMinutes() {
        #expect(AskLimit(folder: phone.folder).take(now: start))
        // The process may be another one.
        let limit = AskLimit(folder: phone.folder)
        #expect(!limit.take(now: start + 599))
        #expect(limit.take(now: start + 600))
    }

    @Test func aClockMovedBackDoesNotCloseThePhoneForever() {
        let limit = AskLimit(folder: phone.folder)
        #expect(limit.take(now: start))
        #expect(limit.take(now: start - 86_400))
    }
}
