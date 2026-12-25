import PorchlightKit
import SwiftUI

/// "Per quanto tempo?"
struct PauseChoice: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var hasFailed = false
    @State private var height: CGFloat = 480

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(say("Per quanto tempo?", "For how long?")).font(theme.title(28, relativeTo: .title)).accessibilityAddTraits(.isHeader)
                Text(say(
                    "In pausa nessuno vede dove sei, e tu non vedi gli altri. L'ultima posizione viene cancellata dal server.",
                    "While you are paused nobody sees where you are, and you do not see the others. Your last location is deleted from the server."
                ))
                    .foregroundStyle(theme.soft)
                if hasFailed {
                    ProblemCard(text: say(
                        "La pausa non è partita: il telefono non riesce a salvarla. Libera un po' di spazio e riprova.",
                        "The pause has not started: the phone cannot save it. Free up some space and try again."
                    ))
                }
                VStack(spacing: 10) {
                    choice(say("Un'ora", "One hour"), Wording().until(PauseLength.hour.end(from: .now)), .hour)
                    choice(say("Fino a domani", "Until tomorrow"), say("alle \(morning)", "at \(morning)"), .untilTomorrow)
                    choice(say("Finché non riprendo io", "Until I resume"), say("senza scadenza", "no end"), .untilResumed)
                }
                Button(say("Annulla", "Cancel")) { dismiss() }.buttonStyle(.big(.quiet))
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
        .presentationBackground(theme.sheet)
    }

    private var morning: String { Wording().hour(PauseLength.untilTomorrow.end(from: .now)) }

    private func choice(_ title: String, _ detail: String, _ length: PauseLength) -> some View {
        Button {
            hasFailed = false
            do {
                try model.startPause(length)
                dismiss()
            } catch {
                hasFailed = true
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.subheadline).foregroundStyle(theme.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(theme.soft).accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(minHeight: 70)
            .background(theme.fill, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}

/// Covers the map for as long as the pause lasts.
struct PausedPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let maxHeight: CGFloat
    let change: () -> Void

    var body: some View {
        Panel {
            FittingScroll(maxHeight: maxHeight) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).font(theme.title(28, relativeTo: .title)).accessibilityAddTraits(.isHeader)
                    HiddenStatus(whenHidden: (theme.isEye
                        ? say("Il fuoco è spento: nessuno vede dove sei.", "The fire is out: nobody sees where you are.")
                        : say("Nessuno vede dove sei.", "Nobody sees where you are.")) + " " + whoKnows)
                    if end != nil {
                        Text(afterwards)
                            .foregroundStyle(theme.soft)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } buttons: {
                VStack(spacing: 10) {
                    Button { Task { await model.endPause() } } label: { Label(say(
                        "Riprendi adesso",
                        "Resume now"
                    ), systemImage: "play.fill") }
                        .buttonStyle(.big(.lamp))
                    Button(say("Cambia durata", "Change duration"), action: change).buttonStyle(.big(.quiet))
                }
                .padding(.top, 22)
            }
        }
    }

    private var afterwards: String {
        model.canNotify
            ? say(
                "Alla fine ti arriva una notifica. La posizione riparte appena ti sposti o apri l'app.",
                "You get a notification at the end. Your location starts again as soon as you move or open the app."
            )
            : say(
                "Alla fine la posizione riparte appena ti sposti o apri l'app.",
                "At the end your location starts again as soon as you move or open the app."
            )
    }

    private var end: Date? { model.sharingStatus.pausedUntil.flatMap { $0 == .distantFuture ? nil : $0 } }

    private var title: String { say("In pausa", "Paused") + (end.map { " " + Wording().until($0) } ?? "") }

    private var whoKnows: String {
        let names = model.people.map(\.name)
        guard !names.isEmpty else { return "" }
        let when = model.pausedSince.map { " " + Wording().from($0) } ?? ""
        let who = Wording.list(names)
        return names.count == 1
            ? say("\(who) vede solo che sei in pausa\(when).", "\(who) only sees that you have been paused\(when).")
            : say("\(who) vedono solo che sei in pausa\(when).", "\(who) only see that you have been paused\(when).")
    }
}

/// Covers the map while iOS does not let the app read the position when it is closed.
struct BlockedPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let maxHeight: CGFloat

    var body: some View {
        Panel {
            FittingScroll(maxHeight: maxHeight) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(say("Posizione spenta", "Location off")).font(theme.title(28, relativeTo: .title)).accessibilityAddTraits(.isHeader)
                    HiddenStatus(whenHidden: say(
                        "Non vedi gli altri e loro non vedono te.",
                        "You cannot see the others and they cannot see you."
                    ))
                    Text(markdown: say(
                        "Per ricominciare apri Impostazioni, Posizione, e scegli **Sempre**.",
                        "To start again open Settings, Location, and choose **Always**."
                    )).foregroundStyle(theme.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } buttons: {
                Button(say("Apri Impostazioni", "Open Settings")) { openSettings() }.buttonStyle(.big(.lamp)).padding(.top, 22)
            }
        }
    }
}

/// Never says "nobody sees you" before the server has confirmed it.
private struct HiddenStatus: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let whenHidden: String

    var body: some View {
        if !model.sharingStatus.mayStillBeVisible {
            Text(whenHidden).foregroundStyle(theme.soft)
        } else if model.isTellingServer {
            Label { Text(say("Avviso il server…", "Telling the server…")) } icon: { ProgressView() }.foregroundStyle(theme.soft)
        } else {
            ProblemCard(text: say(
                "Il server non lo sa ancora: gli altri possono vedere l'ultima posizione inviata. Porchlight riprova da solo.",
                "The server does not know yet: the others can see the last location you sent. Porchlight keeps trying on its own."
            )) {
                model.tryAgainNow()
            }
        }
    }
}

/// What stays in the middle of the map: a lamp switched off, or the eye closed.
struct PauseEmblem: View {
    @Environment(\.theme) private var theme
    var isBlocked = false

    var body: some View {
        if theme.isEye, !isBlocked {
            ClosedEye().frame(width: 236, height: 236)
        } else {
            Image(systemName: isBlocked ? "location.slash.fill" : "pause.fill")
                .font(.system(size: 46, weight: .bold))
                .foregroundStyle(theme.ink)
                .frame(width: 128, height: 128)
                .background(theme.sheet, in: .circle)
                .overlay { Circle().strokeBorder(theme.off, style: StrokeStyle(lineWidth: 4, dash: [9, 7])) }
        }
    }
}
