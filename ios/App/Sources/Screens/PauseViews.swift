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

/// What stays in the middle of the map: a lamp switched off, or the ring.
struct PauseEmblem: View {
    @Environment(\.theme) private var theme
    var isBlocked = false

    var body: some View {
        if theme.isEye, !isBlocked {
            RingView().frame(width: 236, height: 236)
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

/// A gold ring, drawn on a canvas of 200 points.
private struct RingView: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 200, y: size.height / 200)
            let all = CGRect(x: 0, y: 0, width: 200, height: 200)
            context.fill(Path(ellipseIn: all), with: .radialGradient(
                Gradient(stops: [.init(color: .hex(0xFF7A1E).opacity(0.34), location: 0.45), .init(color: .clear, location: 1)]),
                center: CGPoint(x: 100, y: 100), startRadius: 0, endRadius: 100
            ))
            func band(_ outer: CGRect, _ inner: CGRect) -> Path {
                var path = Path(ellipseIn: outer)
                path.addEllipse(in: inner)
                return path
            }
            let inside = band(CGRect(x: 38, y: 44, width: 124, height: 112), CGRect(x: 50, y: 60, width: 100, height: 94))
            context.fill(inside, with: .linearGradient(
                Gradient(colors: [.hex(0x4E2F0C), .hex(0xB98230), .hex(0xFFE6A0)]),
                startPoint: CGPoint(x: 100, y: 44), endPoint: CGPoint(x: 100, y: 156)
            ), style: FillStyle(eoFill: true))
            let outside = band(CGRect(x: 34, y: 36, width: 132, height: 124), CGRect(x: 43, y: 47, width: 114, height: 104))
            context.fill(outside, with: .linearGradient(
                Gradient(stops: [
                    .init(color: .hex(0xFFF0BE), location: 0), .init(color: .hex(0xE3B44F), location: 0.3),
                    .init(color: .hex(0x8A5A18), location: 0.62), .init(color: .hex(0xF0C868), location: 1),
                ]),
                startPoint: CGPoint(x: 34, y: 36), endPoint: CGPoint(x: 166, y: 160)
            ), style: FillStyle(eoFill: true))
            var shine = Path()
            shine.move(to: CGPoint(x: 44, y: 76))
            shine.addQuadCurve(to: CGPoint(x: 84, y: 40), control: CGPoint(x: 56, y: 48))
            context.stroke(shine, with: .color(.hex(0xFFFBE8).opacity(0.85)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
