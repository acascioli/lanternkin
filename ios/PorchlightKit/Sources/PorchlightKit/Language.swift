import Foundation

/// The languages of the app. Every text is written in both, side by side: without its translation it does not compile.
public enum Language: String, CaseIterable, Sendable {
    case italian = "it"
    case english = "en"

    /// The first of the two among the languages of the phone. Whoever reads neither gets English.
    public static func preferred(_ phone: [String] = Locale.preferredLanguages) -> Language {
        phone.lazy.compactMap { Locale(identifier: $0).language.languageCode?.identifier(.alpha2) }.compactMap(Language.init).first ?? .english
    }

    /// `language("Pausa", "Pause")`
    public func callAsFunction(_ italian: String, _ english: String) -> String { self == .italian ? italian : english }
}
