import BackgroundTasks
import EngineCore
import Foundation
import Network
import Observation
import PorchlightKit
import SealedMessage
import StoreKit
import UIKit
import UserNotifications

/// One person, as the screens show them.
struct PersonRow: Identifiable, Equatable {
    let person: Person
    let presence: Presence
    let status: PersonStatus
    /// Their box cannot be read by this version of the app.
    let needsUpdate: Bool

    var id: DeviceID { person.id }
    var name: String { person.card.name }
}

/// Whether iOS lets Lanternkin show notifications.
enum NotificationAccess { case notAsked, allowed, refused }

/// Where the removal of this phone from the server has got to.
enum Deletion { case none, travelling, waiting, done }

/// Puts the pieces together and tells the screens what to show.
@MainActor @Observable
final class AppModel {
    enum Stage: Equatable {
        /// Not started yet, or the phone has not been unlocked since it was restarted.
        case waiting
        /// Nobody is registered on this phone.
        case new
        case ready
    }

    private(set) var stage = Stage.waiting
    private(set) var myName = ""
    /// How the others see me. Nil: with my initial.
    private(set) var myFigure: Figure?
    /// Known from the first code on: the maps are there too.
    private(set) var server: URL?
    /// Where that server has a detailed map.
    private(set) var mapArea = MapArea.italy
    private(set) var people: [PersonRow] = []
    private(set) var sharingStatus = Sharing.Status()
    private(set) var readingProblem: PairingProblem?
    private(set) var hasBackgroundRefresh = true
    private(set) var pausedSince: Date?
    /// The server is being told about a pause that has just begun.
    private(set) var isTellingServer = false
    /// Somebody was removed, and the server has not heard of it.
    private(set) var hasGoodbyes = false
    /// How many were removed here and can still see the last position.
    private var goodbyes = 0
    /// Something was here before and could not be used: a new installation, or another phone.
    private(set) var startsOver = false
    private(set) var notifications = NotificationAccess.notAsked
    /// The person closed the card that offers the notifications.
    private(set) var hasSkippedNotifications = UserDefaults.standard.bool(forKey: "skipsNotifications")
    /// The requests for a fresh position still shown.
    private(set) var asks: [DeviceID: Asking] = [:]
    /// False until the server says so: an older one, or one without a key of Apple, cannot.
    private(set) var canAsk = false
    private(set) var deletion = Deletion.none
    /// What the administrator of the server needs to remove this phone.
    private(set) var myCode = ""
    let location: LocationController
    let lock: AppLock
    /// Shows made-up people. A model like this never has an account, so nothing it does can reach a server.
    let isDemo: Bool
    /// Closes the demonstration. Set by whoever opens it.
    @ObservationIgnored var leaveDemo: () -> Void = {}

    @ObservationIgnored private var demo: Demo?
    @ObservationIgnored let pairing: Pairing
    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let pause: PauseStore
    @ObservationIgnored private let sharing: Sharing
    @ObservationIgnored private let inbox: Inbox
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private let askLimit: AskLimit
    @ObservationIgnored private let outage: OutageWatch
    @ObservationIgnored private let areas: MapAreaStore
    @ObservationIgnored private var askingArea: Task<Void, Never>?
    @ObservationIgnored private var wakeToken: Data?
    @ObservationIgnored private var isWakeTokenSent = false
    @ObservationIgnored private var isSendingWakeToken = false
    /// The server has said whether it can ask, since the app was opened.
    @ObservationIgnored private var knowsCanAsk = false
    @ObservationIgnored private var isDeleting = false
    @ObservationIgnored private var tellingFigure: Task<Void, Never>?
    /// Only for a version that expires.
    private var daysLeft: Int?

    private static let refreshID = "app.porchlightmap.mobile.refresh"
    private static let readEvery = Duration.seconds(15)
    /// Somebody was asked for a position a moment ago.
    private static let readOftenEvery = Duration.seconds(5)

    init(demo: Demo? = nil) {
        self.demo = demo
        isDemo = demo != nil
        canAsk = demo != nil
        var folder = demo == nil ? URL.applicationSupportDirectory.appending(path: "Porchlight") : .temporaryDirectory.appending(path: "Demo")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        let location = LocationController(folder: folder)
        lock = AppLock(folder: folder)
        askLimit = AskLimit(folder: folder)
        outage = OutageWatch(folder: folder)
        areas = MapAreaStore(folder: folder)
        let heard = Heard()
        accounts = demo == nil
            ? AccountStore(
                vault: KeychainVault(service: "porchlight"), previous: KeychainVault(service: "porchlight.previous"),
                people: PeopleStore(folder: folder)
            )
            : AccountStore(vault: MemoryVault(), previous: MemoryVault(), people: PeopleStore(folder: folder))
        pause = PauseStore(folder: folder)
        pairing = Pairing(accounts: accounts)
        inbox = Inbox(accounts: accounts, folder: folder, clock: { LocationController.now })
        sharing = Sharing(
            accounts: accounts, pause: pause, folder: folder, allowed: location.authorization == .authorizedAlways,
            clock: { LocationController.now },
            report: { report in
                Task { @MainActor in
                    location.record(report)
                    heard.model?.heard(report.error)
                }
            }
        )
        self.location = location
        heard.model = self
        guard demo != nil else { return }
        stage = .ready
        myName = say("Io", "Me")
        server = Demo.map
        location.stand(at: Demo.myPlace)
        showPeople()
    }

    /// In the place of `start` and `opened`: the made-up people move while somebody is looking.
    func runDemo() async {
        while !Task.isCancelled {
            if let end = sharingStatus.pausedUntil, end <= .now { await endPause() }
            location.stand(at: Demo.myPlace)
            showPeople()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Lets the closure above, made before the model is complete, reach it.
    @MainActor private final class Heard { weak var model: AppModel? }

    // MARK: Start

    func start(forLocation: Bool) {
        location.send = { [weak self, sharing] fix, reason, isMoving in
            await sharing.submit(fix, reason, isMoving: isMoving, battery: Self.battery)
            await self?.readSharing()
        }
        location.beforeEvent = { [weak self] in self?.endPauseIfOver() }
        location.onWake = { [weak self] in await self?.finishWhatIsLeft() }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: .main) { [weak self] task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated { self?.periodicSignal(task) }
        }
        loadAccount()
        location.start(forLocation: forLocation, paused: pause.isActive)
        pausedSince = pause.isActive ? UserDefaults.standard.object(forKey: "pausedSince") as? Date : nil
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in await self?.tryAgain() }
        }
        network.start(queue: .main)
        deletion = pairing.hasPrevious ? .waiting : .none
        lock.start()
        // Needs no permission: that is only for what is shown.
        UIApplication.shared.registerForRemoteNotifications()
        watchPermission()
        scheduleSignal()
    }

    /// Apple may not answer the first time.
    private func readExpiry() {
        guard daysLeft == nil else { return }
        Task {
            guard await Self.isTestFlight else { return }
            daysLeft = PorchlightKit.daysLeft(build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")
        }
    }

    private func loadAccount() {
        switch accounts.load() {
        case .ready(let account):
            myName = account.name
            myFigure = account.figure
            myCode = account.identity.id.code
            server = account.server.url
            mapArea = areas.area(of: account.server) ?? .italy
            stage = account.isRegistered || !accounts.people.all.isEmpty ? .ready : .new
        case .new(let startsOver):
            stage = .new
            if startsOver { self.startsOver = true }
        case .locked:
            stage = .waiting
        }
        location.isNeeded = stage != .new
        showPeople()
    }

    /// The engine hears of a change of permission from the sensors, the server from here.
    private func watchPermission() {
        withObservationTracking {
            _ = location.authorization
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchPermission() }
        }
        let hold = BackgroundHold("permission")
        Task {
            // Read again here: by now it may have changed once more.
            await sharing.setAllowed(location.authorization == .authorizedAlways)
            await readSharing()
            hold.end()
        }
    }

    private static var battery: UInt8? {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? nil : UInt8((level * 100).rounded())
    }

    /// Versions installed by Xcode carry a profile. Those of the App Store and of TestFlight do not, and
    /// only the second expire: Apple says which one this is. Without an answer nobody is told of an expiry.
    private static var isTestFlight: Bool {
        get async {
            #if targetEnvironment(simulator)
            false
            #else
            guard Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") == nil,
                  case .verified(let purchase) = try? await AppTransaction.shared else { return false }
            return purchase.environment == .sandbox
            #endif
        }
    }

    // MARK: Screens

    /// The app is on screen: everything is read again, and then every 15 seconds.
    func opened() {
        location.record("opened")
        location.checkPermission()
        // What is on the screen may be hours old.
        showPeople()
        hasBackgroundRefresh = UIApplication.shared.backgroundRefreshStatus == .available
        if stage == .waiting { loadAccount() }
        UIApplication.shared.registerForRemoteNotifications()
        // At every opening: the server may have been restored from a copy, which has no tokens.
        isWakeTokenSent = false
        Task {
            await readNotifications()
            await sendWakeToken()
        }
        endPauseIfOver()
        Task { await sendIfOld() }
        askMapArea()
        readExpiry()
        knowsCanAsk = false
        startReading(asksOld: true)
    }

    /// Whoever runs the server can change it at any time.
    private func askMapArea() {
        guard case .ready(let account) = accounts.load() else { return }
        askingArea?.cancel()
        askingArea = Task {
            guard let area = await MapArea.asked(of: account.server), !Task.isCancelled else { return }
            if area != mapArea { mapArea = area }
            areas.keep(area, of: account.server)
        }
    }

    private func startReading(asksOld: Bool = false) {
        reading?.cancel()
        reading = Task { [weak self] in
            await self?.read()
            await self?.learnCanAsk()
            if asksOld { await self?.askOldPositions() }
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.isWaitingForSomebody == true ? Self.readOftenEvery : Self.readEvery)
                await self?.read()
                await self?.learnCanAsk()
            }
        }
    }

    func closed() {
        reading?.cancel()
        reading = nil
        scheduleSignal()
    }

    var isPaused: Bool { sharingStatus.state == .paused }

    /// Paused or without the permission: I see nobody and nobody sees me.
    var isHidden: Bool { sharingStatus.state != .active }

    var permissions: Permissions {
        let access: Permissions.Location = switch location.authorization {
        case .notDetermined: .notAsked
        case .authorizedAlways: .always
        case .authorizedWhenInUse: .whileUsing
        default: .never
        }
        return Permissions(location: access, isPrecise: location.isPrecise, backgroundRefresh: hasBackgroundRefresh)
    }

    var troubles: [Trouble] {
        isDemo ? [] : Trouble.all(
            permissions: permissions, sending: sharingStatus.problem, reading: readingProblem,
            unreadable: people.contains(where: \.needsUpdate), goodbyesPending: hasGoodbyes, daysLeft: daysLeft
        )
    }

    /// Those who really see me: they agreed, and have not stopped.
    var watchers: [PersonRow] { people.filter { $0.person.status != nil } }

    /// With whoever was removed, until the server knows it.
    var watcherCount: Int { watchers.count + goodbyes }

    func row(_ id: DeviceID) -> PersonRow? { people.first { $0.id == id } }

    /// Asks the server now, without leaving it to the next round.
    func hasAgreed(_ id: DeviceID) async -> Bool {
        await read()
        if !isHidden { return row(id)?.person.status != nil }
        return (try? await pairing.hasAgreed(id)) == true
    }

    private func read() async {
        if deletion == .waiting { await finishDeletion() }
        guard stage == .ready, !Task.isCancelled else { return }
        await sayGoodbyes()
        do {
            let me = try await inbox.refresh()
            readingProblem = nil
            heard(nil)
            showPeople()
            await sharing.serverBelieves(me)
            await sharing.agreed(Set(accounts.people.all.filter { $0.status != nil }.map(\.id)))
        } catch {
            // The app was closed half way through: nothing is wrong.
            if !Task.isCancelled {
                readingProblem = error
                if case .server(let error) = error { heard(error) }
            }
            showPeople()
        }
        await sharing.retry()
        await readSharing()
        showPeople()
    }

    private func readSharing() async {
        let found = await sharing.status
        if found != sharingStatus { sharingStatus = found }
    }

    private func showPeople() {
        let now = Date.now
        let found = demo?.people(now: now) ?? accounts.people.all.map { ($0, inbox.presence(of: $0)) }
        let rows = found.map { person, presence in
            PersonRow(
                person: person, presence: presence, status: PersonStatus(presence, person.last, LanguageStore.shared.current, now: now),
                needsUpdate: inbox.problem(with: person.id) == .unsupported
            )
        }
        if rows != people { people = rows }
        countGoodbyes()
        location.checkMyFix()
        let open = asks.filter { id, asking in
            rows.contains { $0.id == id && $0.presence.canBeAsked && !asking.isAnswered(by: $0.person.last) }
        }
        if open != asks { asks = open }
    }

    /// Most words are read again by the screens. These were already written.
    func languageChanged() {
        showPeople()
        if pause.isActive, let end = pause.end { Task { await notifyEnd(of: end) } }
    }

    private func tryAgain() async {
        await finishWhatIsLeft()
        if reading != nil { await read() }
    }

    /// Whatever the server has not heard yet: a pause, somebody removed, the phone of an earlier installation.
    private func finishWhatIsLeft() async {
        await sharing.retry(now: true)
        await readSharing()
        await sayGoodbyes()
        await finishDeletion()
        await sendWakeToken()
    }

    private func sayGoodbyes() async {
        try? await pairing.finishRevocations()
        countGoodbyes()
        // Not before: the server usually answers at once, and there is nothing to warn about.
        let isWaiting = goodbyes > 0
        if hasGoodbyes != isWaiting { hasGoodbyes = isWaiting }
    }

    private func countGoodbyes() {
        let count = accounts.people.revokedWatchers
        if goodbyes != count { goodbyes = count }
    }

    func tryAgainNow() {
        if deletion == .waiting { deletion = .travelling }
        Task { await tryAgain() }
    }

    // MARK: My figure

    /// Fails only when it cannot be stored. The others see it with the next position, so the last one goes again.
    func choose(_ figure: Figure?) throws {
        guard figure != myFigure else { return }
        if isDemo { return myFigure = figure }
        try accounts.change { $0.figure = figure }
        myFigure = figure
        tellingFigure?.cancel()
        let hold = BackgroundHold("figure")
        tellingFigure = Task {
            // One can try several: only the last is sent.
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled, await !sharing.sendAgain(), location.state == .still { location.handle(.heartbeat, "heartbeat") }
            await readSharing()
            hold.end()
        }
    }

    // MARK: Fresh positions

    private func learnCanAsk() async {
        guard !knowsCanAsk, !Task.isCancelled, let client else { return }
        let phone = myCode
        // It may be about a phone erased meanwhile.
        guard let answer = await client.canAsk(), phone == myCode else { return }
        (canAsk, knowsCanAsk) = (answer, true)
    }

    func ask(_ id: DeviceID, isAlert: Bool) async {
        await ask([id], isAlert: isAlert, isAutomatic: false)
        // The answer can come in a few seconds.
        if reading != nil { startReading() }
    }

    /// The map has just been opened: whoever has an old position is asked for another one.
    private func askOldPositions() async {
        guard canAsk, !isHidden, readingProblem == nil, !Task.isCancelled else { return }
        let now = Date.now
        let old = people.filter { row in
            asks[row.id, default: Asking()].step(now: now) == .ready
                && row.presence.isWorthAsking(isMoving: row.person.last?.position.isMoving == true, now: now)
        }
        await ask(old.map(\.id), isAlert: false, isAutomatic: true)
    }

    /// Nobody pressed anything when it is automatic: then a refusal is not shown.
    private func ask(_ ids: [DeviceID], isAlert: Bool, isAutomatic: Bool) async {
        if isDemo { return askInDemo(ids, isAlert: isAlert) }
        guard !ids.isEmpty, let client else { return }
        for id in ids { asks[id, default: Asking()].begin() }
        do {
            let answer = try await client.ask(ids, alert: isAlert)
            for one in answer.asks {
                asks[one.id]?.took(one, isAlert: isAlert, last: row(one.id)?.person.last, serverNow: answer.now, now: .now)
            }
        } catch .notFound {
            canAsk = false
            asks = [:]
        } catch {
            for id in ids { asks[id]?.failed() }
        }
        if isAutomatic { asks = asks.filter { !ids.contains($0.key) || $0.value.isPending(now: .now) } }
        // It may have arrived meanwhile.
        showPeople()
    }

    private func askInDemo(_ ids: [DeviceID], isAlert: Bool) {
        for id in ids {
            let now = Date.now
            guard let answer = demo?.ask(id, now: now) else { return }
            asks[id, default: Asking()].took(answer, isAlert: isAlert, serverNow: Int64(now.timeIntervalSince1970), now: now)
        }
    }

    private var isWaitingForSomebody: Bool {
        asks.values.contains { if case .waiting = $0.step(now: .now) { true } else { false } }
    }

    private var client: ServerClient? {
        guard case .ready(let account) = accounts.load(), account.isRegistered else { return nil }
        return ServerClient(server: account.server, token: account.token)
    }

    /// Somebody asks where this phone is. While moving it is already sending. False when nothing was sent.
    func answerRequest() async -> Bool {
        endPauseIfOver()
        location.record("asked")
        guard stage == .ready, !pause.isActive, location.state == .still, askLimit.take() else { return false }
        // The request came through the server, so it is back: no more waiting after a failure.
        await sharing.retry(now: true)
        let before = await sharing.status.lastSentAt
        location.handle(.heartbeat, "answer")
        for _ in 0..<48 {
            try? await Task.sleep(for: .milliseconds(500))
            if await sharing.status.lastSentAt != before { return true }
        }
        return false
    }

    /// Whoever opens the app, perhaps because somebody asked, shows where they are now.
    private func sendIfOld() async {
        guard location.state == .still, let last = await sharing.status.lastSentAt, abs(last.timeIntervalSinceNow) > 60 else { return }
        await sharing.retry(now: true)
        location.handle(.heartbeat, "answer")
    }

    // MARK: Notifications

    func wakeTokenArrived(_ token: Data) {
        if token != wakeToken { isWakeTokenSent = false }
        wakeToken = token
        let hold = BackgroundHold("token")
        Task {
            await sendWakeToken()
            hold.end()
        }
    }

    /// Several things ask for it together when the app opens: one goes, the others find it done.
    private func sendWakeToken() async {
        guard !isSendingWakeToken, !isWakeTokenSent else { return }
        isSendingWakeToken = true
        defer { isSendingWakeToken = false }
        // Read first: unread they count as refused, and the server would believe it.
        await readNotifications()
        while !isWakeTokenSent, let token = wakeToken, let client {
            let alerts = notifications == .allowed
            let phone = myCode
            do {
                try await client.setWake(token, alerts: alerts)
            } catch .notFound {
                // It cannot wake anybody: there is nothing to tell it.
            } catch where phone == myCode {
                return
            } catch {
                // It was about a phone erased meanwhile.
            }
            // Any of them may have changed meanwhile.
            isWakeTokenSent = phone == myCode && token == wakeToken && alerts == (notifications == .allowed)
        }
    }

    private func readNotifications() async {
        let found: NotificationAccess = switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .refused
        default: .allowed
        }
        if found != notifications { notifications = found }
    }

    /// iOS asks only once: afterwards the choice is in Settings.
    @discardableResult
    func askNotifications() async -> Bool {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        let before = notifications
        await readNotifications()
        if before != notifications {
            isWakeTokenSent = false
            await sendWakeToken()
        }
        return notifications == .allowed
    }

    /// Offered when somebody can really ask, and only until the person decides.
    var offersNotifications: Bool { !isDemo && notifications == .notAsked && canAsk && !hasSkippedNotifications && !watchers.isEmpty }

    func skipNotifications() {
        hasSkippedNotifications = true
        UserDefaults.standard.set(true, forKey: "skipsNotifications")
    }

    /// False when the person refused them: then the end of a pause is not announced.
    var canNotify: Bool { !isDemo && notifications != .refused }

    // MARK: Server stopped

    /// Every answer of the server passes here, and every silence.
    private func heard(_ error: ServerError?) {
        let center = UNUserNotificationCenter.current()
        guard let error, error.meansStopped else {
            if outage.worked() { center.removeDeliveredNotifications(withIdentifiers: ["outage"]) }
            return
        }
        guard network.currentPath.status == .satisfied, let since = outage.failed() else { return }
        // With the app open the map already says it.
        guard UIApplication.shared.applicationState != .active else { return }
        Task {
            await readNotifications()
            guard notifications == .allowed else { return }
            let content = UNMutableNotificationContent()
            let from = Wording().from(since)
            content.title = say("Lanternkin non raggiunge il server", "Lanternkin cannot reach the server")
            content.body = say(
                "Non risponde \(from). Gli altri vedono la tua ultima posizione.",
                "No answer \(from). The others see your last location."
            )
            guard (try? await center.add(UNNotificationRequest(identifier: "outage", content: content, trigger: nil))) != nil else { return }
            outage.told()
        }
    }

    // MARK: Leaving

    /// Empties the app at once. The server is told now, or as soon as it answers.
    func erasePhone() async throws {
        try accounts.retire()
        reading?.cancel()
        reading = nil
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        for key in ["draftName", "pausedSince", "skipsNotifications"] { UserDefaults.standard.removeObject(forKey: key) }
        (hasSkippedNotifications, pausedSince, readingProblem, asks) = (false, nil, nil, [:])
        (isWakeTokenSent, startsOver, hasGoodbyes, goodbyes, myName, myFigure, myCode) = (false, false, false, 0, "", nil, "")
        try? pause.setEnd(nil)
        lock.erase()
        outage.worked()
        askLimit.erase()
        askingArea?.cancel()
        areas.erase()
        (canAsk, knowsCanAsk) = (false, false)
        // Stops the sensors, so before the end of a pause, which would start them.
        loadAccount()
        if location.state == .paused { location.pauseChanged(isPaused: false) }
        location.journal.erase()
        FamilyMap.forgetTiles()
        await sharing.forget()
        await readSharing()
        // The server may have forgotten this phone before.
        deletion = pairing.hasPrevious ? .travelling : .none
        await finishDeletion()
        startReading()
    }

    private func finishDeletion() async {
        guard pairing.hasPrevious, !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }
        let hold = BackgroundHold("deletion")
        await pairing.deletePrevious()
        deletion = pairing.hasPrevious ? .waiting : .done
        hold.end()
    }

    // MARK: Pairing

    func scan(_ text: String, myName name: String) async throws(PairingProblem) -> Scanned {
        let result = try await pairing.scan(text, myName: name)
        loadAccount()
        askMapArea()
        knowsCanAsk = false
        // This phone may be new for the server.
        isWakeTokenSent = false
        Task { await sendWakeToken() }
        return result
    }

    /// Returns true when both have agreed.
    func confirm(_ card: PersonCard, replacing old: DeviceID?) async throws(PairingProblem) -> Bool {
        let isActive = try await pairing.confirm(card, replacing: old)
        await read()
        // Whoever has just been added has never received anything.
        if let fix = location.myFix {
            await sharing.submit(fix, .start, isMoving: location.state == .moving, battery: Self.battery)
            await readSharing()
        }
        return isActive
    }

    /// The person disappears at once; the server is told as soon as it answers.
    func stopSharing(with id: DeviceID) throws {
        if isDemo {
            demo?.leave(id)
            return showPeople()
        }
        try pairing.leave(id)
        showPeople()
        let hold = BackgroundHold("goodbye")
        Task {
            await sayGoodbyes()
            hold.end()
        }
    }

    // MARK: Pause

    /// Fails only when the pause cannot be stored.
    func startPause(_ length: PauseLength) throws {
        let now = Date.now
        let end = length.end(from: now)
        let since = pausedSince ?? now
        if isDemo {
            (sharingStatus.state, sharingStatus.pausedUntil, pausedSince) = (.paused, end, since)
            return
        }
        // Stored first, so that nothing leaves from this moment on.
        try pause.setEnd(end)
        UserDefaults.standard.set(since, forKey: "pausedSince")
        pausedSince = since
        location.pauseChanged(isPaused: true)
        isTellingServer = true
        let hold = BackgroundHold("pause")
        Task {
            // Shown at once: telling the server can take a while.
            await readSharing()
            _ = try? await sharing.startPause(until: end)
            await readSharing()
            isTellingServer = false
            hold.end()
        }
        Task { await notifyEnd(of: end) }
    }

    func endPause() async {
        if isDemo {
            (sharingStatus.state, sharingStatus.pausedUntil, pausedSince) = (.active, nil, nil)
            return
        }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["pause"])
        pausedSince = nil
        try? pause.setEnd(nil)
        location.pauseChanged(isPaused: false)
        let hold = BackgroundHold("resume")
        await readSharing()
        _ = try? await sharing.endPause()
        await readSharing()
        hold.end()
        await read()
    }

    /// Nothing wakes the app when a pause ends, so every event and every opening checks it.
    private func endPauseIfOver() {
        guard location.state == .paused, !pause.isActive else { return }
        pausedSince = nil
        try? pause.setEnd(nil)
        location.pauseChanged(isPaused: false)
        let hold = BackgroundHold("resume")
        Task {
            await sharing.retry(now: true)
            await readSharing()
            hold.end()
        }
    }

    private func notifyEnd(of end: Date) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["pause"])
        guard end != .distantFuture else { return }
        guard await askNotifications() else { return }
        // The question can stay on the screen for a while: the pause may be over, or another one.
        guard pause.end == end else { return }
        let content = UNMutableNotificationContent()
        content.title = say("La pausa è finita", "The pause is over")
        content.body = say(
            "Gli altri ti vedranno di nuovo appena ti sposti o apri Lanternkin.",
            "The others will see you again as soon as you move or open Lanternkin."
        )
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "pause", content: content, trigger: trigger))
    }

    // MARK: Periodic signal

    /// iOS decides when, and may never do it.
    private func scheduleSignal() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = .now + 3_600
        try? BGTaskScheduler.shared.submit(request)
    }

    private func periodicSignal(_ task: BGTask) {
        scheduleSignal()
        location.handle(.heartbeat, "heartbeat")
        let work = Task {
            // The position arrives in a few seconds, and is sent on its own.
            try? await Task.sleep(for: .seconds(20))
            await finishWhatIsLeft()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }
}

private extension LocationController {
    func record(_ report: SendReport) {
        var detail: [(DetailKey, String)] = [(.ok, "\(report.error == nil)"), (.ms, "\(report.milliseconds)")]
        let type: String
        switch report.kind {
        case .position(let reason):
            type = "send"
            detail.append((.reason, reason.rawValue.uppercased()))
        case .status(let state):
            type = "status"
            detail.append((.reason, state.rawValue.uppercased()))
        }
        if let error = report.error { detail.append((.message, "\(error)")) }
        record(type, detail)
    }
}

extension AppModel: Identifiable {}
