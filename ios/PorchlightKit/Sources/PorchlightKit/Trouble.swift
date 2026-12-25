import Foundation

/// What iOS lets the app do.
public struct Permissions: Equatable, Sendable {
    public enum Location: Sendable { case notAsked, never, whileUsing, always }

    public var location: Location
    public var isPrecise: Bool
    public var backgroundRefresh: Bool

    public init(location: Location, isPrecise: Bool, backgroundRefresh: Bool) {
        self.location = location
        self.isPrecise = isPrecise
        self.backgroundRefresh = backgroundRefresh
    }
}

/// Something that keeps the others from seeing the right position, or me from
/// seeing theirs. The most serious comes first.
public enum Trouble: Hashable, Sendable {
    public enum Remedy: Sendable { case settings, invite, update }

    case notRegistered
    case storage
    case goodbyePending
    case noLocation
    case onlyWhileUsing
    case approximate
    case backgroundRefreshOff
    case serverUnreachable
    case mustUpdate
    case expiring(days: Int)

    public static func all(
        permissions: Permissions, sending: Sharing.Problem?, reading: PairingProblem?,
        unreadable: Bool = false, goodbyesPending: Bool = false, daysLeft: Int? = nil
    ) -> [Trouble] {
        var found: [Trouble] = []
        if sending == .notRegistered || reading == .notRegistered { found.append(.notRegistered) }
        if sending == .storage || reading == .storage { found.append(.storage) }
        if goodbyesPending { found.append(.goodbyePending) }
        switch permissions.location {
        case .never, .notAsked: found.append(.noLocation)
        case .whileUsing: found.append(.onlyWhileUsing)
        case .always: break
        }
        if permissions.location == .whileUsing || permissions.location == .always, !permissions.isPrecise {
            found.append(.approximate)
        }
        if !permissions.backgroundRefresh { found.append(.backgroundRefreshOff) }
        var serverFailed = false
        if case .server = sending { serverFailed = true }
        if case .server = reading { serverFailed = true }
        if serverFailed { found.append(.serverUnreachable) }
        if unreadable { found.append(.mustUpdate) }
        if let daysLeft, daysLeft <= 20 { found.append(.expiring(days: max(0, daysLeft))) }
        return found
    }

    public func title(_ language: Language) -> String {
        switch self {
        case .notRegistered: language("Il server non riconosce più questo telefono.", "The server no longer recognises this phone.")
        case .storage: language("Lanternkin non riesce a leggere i suoi dati.", "Lanternkin cannot read its data.")
        case .goodbyePending: language(
            "Il server non sa ancora che hai smesso di condividere.",
            "The server does not know yet that you stopped sharing."
        )
        case .noLocation: language("Lanternkin non può leggere la posizione.", "Lanternkin cannot read your location.")
        case .onlyWhileUsing: language(
            "La posizione è permessa solo mentre usi l'app.",
            "Location is allowed only while you use the app."
        )
        case .approximate: language("La posizione esatta è spenta.", "Precise location is off.")
        case .backgroundRefreshOff: language("Aggiornamento app in background è spento.", "Background App Refresh is off.")
        case .serverUnreachable: language("Il server non risponde.", "The server is not answering.")
        case .mustUpdate: language(
            "Qualcuno usa una versione più recente di Lanternkin.",
            "Somebody is using a newer version of Lanternkin."
        )
        case .expiring(let days):
            switch days {
            case 0: language("Questa versione di prova scade oggi.", "This test version expires today.")
            case 1: language("Questa versione di prova scade domani.", "This test version expires tomorrow.")
            default: language(
            "Questa versione di prova scade fra \(days) giorni.",
            "This test version expires in \(days) days."
        )
            }
        }
    }

    public func detail(_ language: Language) -> String {
        switch self {
        case .notRegistered: language(
            "Inquadra di nuovo il codice di una persona che lo usa già. Poi le condivisioni vanno confermate un'altra volta.",
            "Scan again the code of somebody who already uses it. Then sharing has to be confirmed once more."
        )
        case .storage: language(
            "Sblocca il telefono e riapri l'app. Se non basta, libera un po' di spazio.",
            "Unlock the phone and open the app again. If that is not enough, free up some space."
        )
        case .goodbyePending: language(
            "Chi hai tolto può ancora vedere l'ultima posizione inviata. Lanternkin riprova da solo.",
            "Whoever you removed can still see the last location you sent. Lanternkin keeps trying on its own."
        )
        case .noLocation: language(
            "Così non vedi gli altri e loro non vedono te. Scegli \"Sempre\".",
            "You cannot see the others and they cannot see you. Choose \"Always\"."
        )
        case .onlyWhileUsing: language(
            "Così non vedi gli altri e loro non vedono te. Scegli \"Sempre\".",
            "You cannot see the others and they cannot see you. Choose \"Always\"."
        )
        case .approximate: language(
            "Gli altri ti vedono dentro un'area larga alcuni chilometri.",
            "The others see you inside an area a few kilometres wide."
        )
        case .backgroundRefreshOff: language(
            "Quando l'app è chiusa, gli altri potrebbero vederti dove non sei più.",
            "When the app is closed, the others may see you where you no longer are."
        )
        case .serverUnreachable: language(
            "Può dipendere dalla tua connessione. Lanternkin riprova da solo.",
            "It may be your connection. Lanternkin keeps trying on its own."
        )
        case .mustUpdate: language("Aggiorna l'app per vedere la sua posizione.", "Update the app to see their location.")
        case .expiring: language(
            "Installa quella nuova da TestFlight: dopo la scadenza Lanternkin non si apre e gli altri non ti vedono.",
            "Install the new one from TestFlight: after that day Lanternkin does not open and the others cannot see you."
        )
        }
    }

    public var remedy: Remedy? {
        switch self {
        case .notRegistered: .invite
        case .noLocation, .onlyWhileUsing, .approximate, .backgroundRefreshOff: .settings
        case .mustUpdate, .expiring: .update
        case .storage, .goodbyePending, .serverUnreachable: nil
        }
    }
}

extension Wording {
    /// "una", "due", … "dieci", "11"
    public static func count(_ number: Int, _ language: Language, feminine: Bool = true) -> String {
        let italian = ["nessuna", "una", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci"]
        let english = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        if language == .italian, !feminine, number < 2 { return number == 0 ? "nessuno" : "uno" }
        return italian.indices.contains(number) ? language(italian[number], english[number]) : "\(number)"
    }

    /// "Marco", "Marco e Anna", "Marco, Anna e Giulia"
    public static func list(_ names: [String], _ language: Language) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        let and = language(last.lowercased().hasPrefix("e") ? " ed " : " e ", " and ")
        return names.dropLast().joined(separator: ", ") + and + last
    }
}

/// How long the GPS has been on today.
public final class DayMeter: Sendable {
    private struct Day: Codable {
        var start: Date
        var seconds: TimeInterval
    }

    private let file: URL
    private let calendar: Calendar

    public init(folder: URL, calendar: Calendar = .current) {
        file = folder.appending(path: "gps-today.json")
        self.calendar = calendar
    }

    /// Adds a stretch that ends now. Called every minute, so midnight is off by a minute at most.
    public func add(_ seconds: TimeInterval, now: Date = .now) {
        var day = read(now) ?? Day(start: calendar.startOfDay(for: now), seconds: 0)
        day.seconds += seconds
        try? JSONEncoder().encode(day).write(to: file, options: [.atomic, .noFileProtection])
    }

    public func today(now: Date = .now) -> TimeInterval { read(now)?.seconds ?? 0 }

    private func read(_ now: Date) -> Day? {
        guard let data = try? Data(contentsOf: file), let day = try? JSONDecoder().decode(Day.self, from: data),
              day.start == calendar.startOfDay(for: now) else { return nil }
        return day
    }
}

/// A TestFlight version lasts 90 days. The build number begins with its date, as in "20261224.2".
public func daysLeft(build: String, now: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian)) -> Int? {
    let digits = build.prefix { $0.isNumber }
    guard digits.count == 8, let number = Int(digits),
          let built = calendar.date(from: DateComponents(year: number / 10_000, month: number / 100 % 100, day: number % 100)),
          let age = calendar.dateComponents([.day], from: built, to: calendar.startOfDay(for: now)).day else { return nil }
    return 90 - age
}
