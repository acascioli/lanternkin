import Foundation

/// Times and distances as a reader of that language writes them.
public struct Wording: Sendable {
    private let language: Language
    private let calendar: Calendar
    private let now: Date
    private let phone: Locale

    /// `phone` has the choice between 12 and 24 hours made in the settings of iOS.
    public init(_ language: Language, now: Date = .now, calendar: Calendar = .current, phone: Locale = .current) {
        self.language = language
        self.now = now
        self.calendar = calendar
        self.phone = phone
    }

    /// "14:05". In English also "2:05 PM", when the phone writes it so.
    public func hour(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let (hour, minutes) = (parts.hour!, String(format: "%02d", parts.minute!))
        guard language == .english, hasTwelveHours else { return "\(hour):\(minutes)" }
        return "\((hour + 11) % 12 + 1):\(minutes)\u{A0}\(hour < 12 ? "AM" : "PM")"
    }

    private var hasTwelveHours: Bool {
        // "h a" or, where the day has more parts than two, "B h".
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: phone)?.contains(/[abB]/) == true
    }

    /// "3 gennaio", "3 January", "January 3"
    public func day(_ date: Date) -> String {
        let locale = Locale(identifier: language("it_IT", "en_" + (phone.region?.identifier ?? "GB")))
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        style = style.day().month(.wide)
        return date.formatted(style)
    }

    /// "alle 14:05", "ieri alle 22:10", "il 3 gennaio"
    /// "at 14:05", "yesterday at 22:10", "on 3 January"
    public func at(_ date: Date) -> String {
        switch distance(date) {
        case 0: language(withHour("all", date), "at " + hour(date))
        case -1: language("ieri " + withHour("all", date), "yesterday at " + hour(date))
        case 1: language("domani " + withHour("all", date), "tomorrow at " + hour(date))
        default: language(elided(date, "il ", "l'"), "on ") + day(date)
        }
    }

    /// "dalle 14:05", "dalle 22:10 di ieri", "dal 3 gennaio"
    /// "since 14:05", "since 22:10 yesterday", "since 3 January"
    public func from(_ date: Date) -> String {
        switch distance(date) {
        case 0: language(withHour("dall", date), "since " + hour(date))
        case -1: language(withHour("dall", date) + " di ieri", "since " + hour(date) + " yesterday")
        default: language(elided(date, "dal ", "dall'"), "since ") + day(date)
        }
    }

    /// "fino alle 15:32", "fino a domani alle 8:00", "fino al 3 gennaio"
    /// "until 15:32", "until tomorrow at 8:00", "until 3 January"
    public func until(_ date: Date) -> String {
        switch distance(date) {
        case 0: language("fino " + withHour("all", date), "until " + hour(date))
        case 1: language("fino a domani " + withHour("all", date), "until tomorrow at " + hour(date))
        default: language("fino " + elided(date, "al ", "all'"), "until ") + day(date)
        }
    }

    /// "adesso", "1 min fa"
    public func ago(_ date: Date, short: Bool) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes == 0 { return language("adesso", "now") }
        if short { return language("\(minutes) min fa", "\(minutes) min ago") }
        return minutes == 1 ? language("1 minuto fa", "1 minute ago") : language("\(minutes) minuti fa", "\(minutes) minutes ago")
    }

    /// Rounded up, so that the area is never smaller than it is: "80 m", "1,5 km".
    public static func distance(_ metres: UInt32, _ language: Language) -> String {
        if metres < 1_000 {
            let rounded = (Int(metres) + 9) / 10 * 10
            return rounded < 1_000 ? "\(max(10, rounded)) m" : "1 km"
        }
        let tenths = (Int(metres) + 99) / 100
        return tenths % 10 == 0 ? "\(tenths / 10) km" : "\(tenths / 10)" + language(",", ".") + "\(tenths % 10) km"
    }

    /// Days between today and that date.
    func distance(_ date: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day!
    }

    /// Only one o'clock takes the apostrophe, in Italian.
    func withHour(_ stem: String, _ date: Date) -> String {
        stem + (calendar.component(.hour, from: date) == 1 ? "'" : "e ") + hour(date)
    }

    /// The eighth and the eleventh begin with a vowel, in Italian.
    fileprivate func elided(_ date: Date, _ plain: String, _ vowel: String) -> String {
        [8, 11].contains(calendar.component(.day, from: date)) ? vowel : plain
    }
}

/// The same words on the map, in the list and in the page of a person.
public struct PersonStatus: Equatable, Sendable {
    public struct Fact: Equatable, Sendable {
        public let label, value: String
    }

    /// "In movimento"
    public let title: String
    /// "1 min fa", next to the title in the list. It can be empty.
    public let time: String
    /// "In movimento, 1 minuto fa"
    public let sentence: String
    public let facts: [Fact]

    public init(
        _ presence: Presence, _ position: Received?, _ language: Language,
        now: Date = .now, calendar: Calendar = .current, phone: Locale = .current
    ) {
        let words = Wording(language, now: now, calendar: calendar, phone: phone)
        let isMoving = position?.position.isMoving ?? false
        var facts: [Fact] = []

        switch presence {
        case .notAgreed:
            (title, time) = (language("Deve ancora inquadrare il tuo codice", "Still has to scan your code"), "")
            sentence = title
        case .stopped:
            (title, time) = (language("Non condivide più con te", "No longer shares with you"), "")
            sentence = title
        case .undated:
            (title, time) = (language("Ultimo segnale: ora sconosciuta", "Last signal: time unknown"), "")
            sentence = language(
                "Per sapere a quando risale l'ultimo segnale serve la connessione", "Without a connection there is no telling how old the last signal is"
            )
        case .waiting:
            (title, time) = (language("In attesa della prima posizione", "Waiting for the first location"), "")
            sentence = title
        case .live(let seen):
            let isRecent = now.timeIntervalSince(seen) < 3_600
            title = isMoving ? language("In movimento", "Moving") : language("In sosta", "Not moving")
            // Somebody who is still is described by the hour, not by how long ago.
            time = isMoving && isRecent ? words.ago(seen, short: true) : (words.distance(seen) == 0 ? words.hour(seen) : words.at(seen))
            sentence = title + ", " + (isMoving && isRecent ? words.ago(seen, short: false) : Self.signal(seen, words, language))
            facts = Self.facts(position, language, now: true, when: Self.positionTime(seen, words, calendar, language))
        case .silent(let seen):
            title = language("Nessun segnale recente", "No recent signal")
            time = words.from(seen)
            sentence = language("Nessun segnale ", "No signal ") + words.from(seen)
            facts = Self.facts(position, language, now: false, when: Fact(
                label: language("Ultimo segnale", "Last signal"), value: words.distance(seen) == 0 ? words.hour(seen) : words.at(seen)
            ))
        case .paused(let since, let until):
            title = language("In pausa", "Paused")
            time = until.map(words.until) ?? words.from(since)
            sentence = title + " " + words.from(since) + (until.map { ", " + words.until($0) } ?? "")
        case .pauseEnded(let end):
            title = language("Pausa finita", "Pause over")
            time = words.at(end)
            sentence = language(
                "Pausa finita \(words.at(end)), la posizione non è ancora arrivata", "Pause ended \(words.at(end)), no location has arrived yet"
            )
        case .blocked(let since):
            title = language("Posizione spenta", "Location off")
            time = words.from(since)
            sentence = language("Il suo telefono non dà la posizione a Lanternkin ", "Their phone has not given its location to Lanternkin ")
                + words.from(since)
        }
        self.facts = facts
    }

    /// "segnale delle 14:05", "segnale di ieri alle 22:10"
    private static func signal(_ date: Date, _ words: Wording, _ language: Language) -> String {
        switch words.distance(date) {
        case 0: language("segnale " + words.withHour("dell", date), "signal from " + words.hour(date))
        case -1: language("segnale di ", "signal from ") + words.at(date)
        default: language("segnale " + words.elided(date, "del ", "dell'"), "signal from ") + words.day(date)
        }
    }

    private static func positionTime(_ seen: Date, _ words: Wording, _ calendar: Calendar, _ language: Language) -> Fact {
        guard words.distance(seen) == 0 else { return Fact(label: language("Posizione di", "Updated"), value: words.at(seen)) }
        let article = calendar.component(.hour, from: seen) == 1 ? "dell'" : "delle"
        return Fact(label: language("Posizione \(article)", "Updated"), value: words.hour(seen))
    }

    /// In the past tense when the position no longer says where they are.
    private static func facts(_ received: Received?, _ language: Language, now: Bool, when: Fact) -> [Fact] {
        guard let position = received?.position else { return [] }
        var facts = [
            when,
            Fact(
                label: now ? language("Può trovarsi entro", "May be within")
                    : language("In quel momento era entro", "At that time within"),
                value: Wording.distance(position.accuracyM, language)
            ),
        ]
        if let battery = position.battery {
            facts.append(Fact(
                label: now ? language("Batteria", "Battery") : language("Batteria in quel momento", "Battery at that time"), value: "\(battery)%"
            ))
        }
        return facts
    }
}
