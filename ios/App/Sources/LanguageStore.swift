import Foundation
import Observation
import PorchlightKit
import SwiftUI

/// The language chosen in the settings, or the one of the phone.
@MainActor @Observable
final class LanguageStore {
    enum Choice: String { case automatic, italian, english }

    static let shared = LanguageStore()

    var choice = Choice(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(choice.rawValue, forKey: "language") }
    }

    var current: Language {
        switch choice {
        case .automatic: .preferred()
        case .italian: .italian
        case .english: .english
        }
    }
}

/// The words in the language of the app. A screen that uses them is drawn again when it changes.
@MainActor func say(_ italian: String, _ english: String) -> String { LanguageStore.shared.current(italian, english) }

extension Wording {
    @MainActor init() { self.init(LanguageStore.shared.current) }
    @MainActor static func count(_ number: Int) -> String { count(number, LanguageStore.shared.current) }
    @MainActor static func list(_ names: [String]) -> String { list(names, LanguageStore.shared.current) }
}

extension Trouble {
    @MainActor var title: String { title(LanguageStore.shared.current) }
    @MainActor var detail: String { detail(LanguageStore.shared.current) }
}

extension Text {
    /// For the texts with a word in bold.
    init(markdown: String) { self.init(LocalizedStringKey(markdown)) }
}
