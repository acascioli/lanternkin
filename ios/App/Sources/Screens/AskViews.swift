import PorchlightKit
import SwiftUI

extension Asking {
    /// What was asked and when, never that an answer will come.
    @MainActor func text(name: String, now: Date) -> String? {
        let words = Wording(LanguageStore.shared.current, now: now)
        let state: String? = switch step(now: now) {
        case .ready, .travelling: nil
        case .waiting(let since): say("Posizione chiesta \(words.at(since)).", "Location asked \(words.at(since)).")
        case .unanswered(let since): say(
            "Chiesta \(words.at(since)), nessuna risposta. iOS può ritardarla, o Lanternkin è stata chiusa su quel telefono.",
            "Asked \(words.at(since)), no answer. iOS can delay it, or Lanternkin was closed on that phone."
        )
        case .alerted(let at): say(
            "Avviso mandato \(words.at(at)). La posizione si aggiorna quando \(name) apre Lanternkin.",
            "Alert sent \(words.at(at)). The location updates when \(name) opens Lanternkin."
        )
        case .answered(let until): say(
            "Ha già risposto da poco. Potrai chiedere di nuovo \(words.at(until)).",
            "Already answered a short while ago. You can ask again \(words.at(until))."
        )
        }
        let trouble: String? = switch problem {
        case nil: nil
        case .unavailable: say(
            "Non si può chiedere a questo telefono. Forse ha una versione precedente di Lanternkin.",
            "This phone cannot be asked. It may have an older version of Lanternkin."
        )
        case .alertsOff: say(
            "Non si può mandare un avviso a questo telefono. Forse gli avvisi sono spenti.",
            "An alert cannot be sent to this phone. Its notifications may be off."
        )
        case .failed: say("La richiesta non è partita. Riprova fra poco.", "The request did not leave. Try again shortly.")
        }
        let parts = [state, trouble].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Changes on its own as the time passes.
struct AskNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let row: PersonRow

    var body: some View {
        if let asking = model.asks[row.id] {
            TimelineView(.periodic(from: .now, by: 5)) { moment in
                if let text = asking.text(name: row.name, now: moment.date) {
                    Text(text).font(.subheadline).foregroundStyle(theme.soft).padding(.top, 12)
                }
            }
            .onChange(of: asking) { _, asking in
                if !model.lock.isLocked, let text = asking.text(name: row.name, now: .now) { AccessibilityNotification.Announcement(text).post() }
            }
        }
    }
}

struct AskButton: View {
    @Environment(AppModel.self) private var model
    let row: PersonRow
    var wide = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { moment in
            switch model.asks[row.id]?.step(now: moment.date) ?? .ready {
            case .unanswered:
                button(say("Avvisa", "Send alert"), "bell", isAlert: true)
            case .ready:
                button(say("Aggiorna", "Refresh"), "arrow.clockwise", isAlert: false)
            case .travelling, .waiting, .alerted, .answered:
                button(say("Aggiorna", "Refresh"), "arrow.clockwise", isAlert: false).disabled(true)
            }
        }
        // The time line would take all the height there is.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, _ icon: String, isAlert: Bool) -> some View {
        Button { Task { await model.ask(row.id, isAlert: isAlert) } } label: { Label(title, systemImage: icon) }
            .buttonStyle(.big(.quiet, wide: wide))
            .accessibilityLabel(isAlert ? say("Manda un avviso a \(row.name)", "Send an alert to \(row.name)") : title)
    }
}

/// Without notifications nobody can be told that somebody is asking for them.
struct NotificationOffer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(say(
                "Vuoi sapere quando qualcuno ti chiede dove sei? L'avviso arriva solo se il telefono non ha già risposto da solo.",
                "Do you want to know when somebody asks where you are? The alert comes only if your phone has not already answered by itself."
            ))
                .font(.subheadline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { choices }
                VStack(spacing: 10) { choices }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.fill, in: .rect(cornerRadius: 18))
        .padding(.bottom, 8)
    }

    @ViewBuilder private var choices: some View {
        Button(say("Permetti avvisi", "Allow alerts")) { Task { await model.askNotifications() } }.buttonStyle(.big())
        Button(say("Non ora", "Not now")) { model.skipNotifications() }.buttonStyle(.big(.quiet))
    }
}
