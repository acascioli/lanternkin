import CoreImage.CIFilterBuiltins
import PorchlightKit
import SwiftUI

/// Adds somebody: I show my code, I read theirs, and only then I decide.
struct PairingFlow: View {
    enum Start { case myCode, scan }

    private enum Step: Equatable {
        case myCode
        /// I have agreed, and they still have to read my code.
        case theirTurn(PersonCard)
        case scan
        case confirm(PersonCard, isKnown: Bool, sameName: Person?)
        case done(PersonCard)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let start: Start
    let name: String
    /// Called on closing, when this phone is known to the server.
    var registered: () -> Void = {}
    /// Leaves the pages between this one and the map, if any.
    var showMap: () -> Void = {}
    @State private var step: Step?

    var body: some View {
        Group {
            switch step ?? (start == .myCode ? .myCode : .scan) {
            case .myCode:
                MyCodeView(theirName: nil, action: { step = .scan }, close: close)
            case .theirTurn(let card):
                MyCodeView(theirName: card.name, action: close, close: close)
                    .task { await waitFor(card) }
            case .scan:
                ScanView(name: name, close: close) { result in
                    switch result {
                    case .registered: close()
                    case .person(let card, let isKnown, let sameName):
                        step = .confirm(card, isKnown: isKnown, sameName: sameName)
                    }
                }
            case .confirm(let card, let isKnown, let sameName):
                ConfirmView(card: card, isKnown: isKnown, sameName: sameName, close: close) { isActive in
                    step = isActive ? .done(card) : .theirTurn(card)
                }
            case .done(let card):
                DoneView(card: card, close: close) {
                    showMap()
                    close()
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func close() {
        if model.stage == .ready { registered() }
        dismiss()
    }

    private func waitFor(_ card: PersonCard) async {
        while !Task.isCancelled {
            if await model.hasAgreed(card.contact.id) {
                step = .done(card)
                return
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }
}

// MARK: My code

private struct MyCodeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// Nil before reading their code.
    let theirName: String?
    let action: () -> Void
    let close: () -> Void
    @State private var code: String?
    @State private var expires = Date.distantPast
    @State private var problem: PairingProblem?
    @State private var attempt = 0

    var body: some View {
        ModalPage(title: title, close: close) {
            Group {
                if let code, let image = Self.image(code) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                        .background(.white, in: .rect(cornerRadius: 14))
                        .accessibilityLabel(say(
                            "Il tuo codice, da far inquadrare all'altro telefono",
                            "Your code, to be scanned by the other phone"
                        ))
                } else if problem == nil {
                    ProgressView().controlSize(.large).frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(24)
            .background(theme.lamp, in: .rect(cornerRadius: 30))
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            .opacity(problem == nil ? 1 : 0)
            .frame(height: problem == nil ? nil : 0)

            if let problem {
                ProblemCard(text: problem.explanation) { attempt += 1 }
            } else {
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    Text(intro + " " + life(at: context.date))
                }
                if theirName == nil {
                    Text(say(
                        "Poi inquadri tu il codice dell'altra persona. Così solo i vostri telefoni possono leggere le posizioni.",
                        "Then you scan the other person's code. This way only your two phones can read the locations."
                    ))
                        .foregroundStyle(theme.soft)
                } else {
                    Text(say(
                        "Finché non lo fa non vi vedete. Appena ha finito te lo dico qui.",
                        "Until then you cannot see each other. You will be told here when it is done."
                    ))
                        .foregroundStyle(theme.soft)
                }
            }
        } footer: {
            if theirName == nil {
                Button(action: action) { Label(say(
                    "Inquadra l'altro codice",
                    "Scan the other code"
                ), systemImage: "qrcode.viewfinder") }.buttonStyle(.big())
            } else {
                Button(say("Lo farà più tardi", "They will do it later"), action: action).buttonStyle(.big(.quiet))
            }
        }
        .task(id: attempt) { await keepFresh() }
    }

    private var title: String {
        guard let theirName else { return say("Fai inquadrare questo codice", "Let them scan this code") }
        return say("Ora \(theirName) inquadra il tuo codice", "Now \(theirName) scans your code")
    }

    private var intro: String {
        theirName == nil ? say(
            "Aprite Lanternkin su tutti e due i telefoni, uno accanto all'altro.",
            "Open Lanternkin on both phones, side by side."
        )
            : say(
                "Sull'altro telefono: Impostazioni, Aggiungi una persona, Inquadra l'altro codice.",
                "On the other phone: Settings, Add a person, Scan the other code."
            )
    }

    private func life(at now: Date) -> String {
        let minutes = Int((expires.timeIntervalSince(now) / 60).rounded(.up))
        return minutes <= 1
            ? say("Il codice vale ancora un minuto.", "The code is valid for one more minute.")
            : say("Il codice vale ancora \(minutes) minuti.", "The code is valid for \(minutes) more minutes.")
    }

    /// An expired code is replaced on its own.
    private func keepFresh() async {
        problem = nil
        while !Task.isCancelled {
            do {
                let asked = Date.now
                code = try await model.pairing.myCode().text
                expires = asked + Pairing.inviteLife
            } catch {
                code = nil
                problem = error
                return
            }
            try? await Task.sleep(for: .seconds(Pairing.inviteLife - 20))
        }
    }

    private static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

// MARK: Decision

private struct ConfirmView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let card: PersonCard
    let isKnown: Bool
    let sameName: Person?
    let close: () -> Void
    let agreed: (_ isActive: Bool) -> Void
    @State private var isWorking = false
    @State private var problem: PairingProblem?

    var body: some View {
        ModalPage(title: say("Vuoi condividere con \(card.name)?", "Share with \(card.name)?"), closeLabel: say("Annulla", "Cancel"), close: close) {
            HStack(spacing: 18) {
                Lamp(say("Tu", "You"), isLit: true, size: 84)
                Lamp(card.name.initial, isLit: true, size: 84)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            if let sameName {
                Text(say(
                    "Conosci già \(sameName.card.name) su un altro telefono. Se questo è il suo telefono nuovo, il vecchio smetterà di vederti.",
                    "You already know \(sameName.card.name) on another phone. If this is their new phone, the old one will stop seeing you."
                ))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.fill, in: .rect(cornerRadius: 18))
            }
            if isKnown {
                Text(say(
                    "Vi conoscete già: conferma per riprendere a condividere.",
                    "You already know each other: confirm to share again."
                ))
            }
            line("eye", say(
                "\(card.name) vedrà la tua posizione, quando risale e la batteria. Tu vedrai le sue.",
                "\(card.name) will see your location, how old it is and your battery. You will see theirs."
            ))
            line("pause", say(
                "Puoi metterti in pausa quando vuoi. \(card.name) vedrà che sei in pausa, non il motivo.",
                "You can pause whenever you like. \(card.name) will see that you are paused, not why."
            ))
            line("xmark", say("Ognuno dei due può smettere da solo, in qualsiasi momento.", "Either of you can stop alone, at any time."))
            line("server.rack", say(
                "Chi gestisce il server non può leggere la tua posizione. Può capire quando ti sposti e, se registrasse le richieste delle mappe, in che zona.",
                "Whoever runs the server cannot read your location. They can tell when you move and, if they recorded the map requests, in which area."
            ))
            line("arrow.clockwise", say(
                "Chi ti vede può chiedere una posizione aggiornata. La richiesta passa da Apple, che non sa chi la fa né dove sei.",
                "Whoever sees you can ask for a fresh location. The request goes through Apple, which does not know who made it or where you are."
            ))
            if let problem { ProblemCard(text: problem.explanation) }
        } footer: {
            if let sameName {
                Button(say("È il suo telefono nuovo", "It is their new phone")) { confirm(replacing: sameName) }.buttonStyle(.big(.lamp))
                Button(say("È un'altra persona", "It is somebody else")) { confirm() }.buttonStyle(.big(.quiet))
            } else {
                Button(say("Condividi con \(card.name)", "Share with \(card.name)")) { confirm() }.buttonStyle(.big(.lamp))
            }
        }
        .disabled(isWorking)
        .overlay { if isWorking { ProgressView().controlSize(.large) } }
    }

    private func line(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(theme.fill, in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            Text(text).padding(.top, 2)
        }
    }

    private func confirm(replacing old: Person? = nil) {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do throws(PairingProblem) {
                agreed(try await model.confirm(card, replacing: old?.id))
            } catch {
                problem = error
            }
        }
    }
}

private struct DoneView: View {
    @Environment(AppModel.self) private var model
    let card: PersonCard
    let close: () -> Void
    let goToMap: () -> Void

    private var title: String {
        model.isHidden
            ? say("Tu e \(card.name) siete d'accordo", "You and \(card.name) have agreed")
            : say("Tu e \(card.name) vi vedete", "You and \(card.name) see each other")
    }

    var body: some View {
        ModalPage(title: title, close: close) {
            HStack(spacing: 18) {
                Lamp(say("Tu", "You"), isLit: true, size: 84)
                Lamp(card.name.initial, isLit: true, size: 84)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            if model.isPaused {
                Text(say(
                    "Adesso sei in pausa: vi vedrete quando riprendi.",
                    "You are paused now: you will see each other when you resume."
                ))
            } else if model.isHidden {
                Text(markdown: say(
                    "Adesso la tua posizione è spenta: vi vedrete quando nelle Impostazioni di iPhone sceglierai **Sempre**.",
                    "Your location is off now: you will see each other when you choose **Always** in the iPhone Settings."
                ))
            } else {
                Text(say(
                    "La sua posizione compare sulla mappa appena il suo telefono la invia.",
                    "Their location appears on the map as soon as their phone sends it."
                ))
            }
        } footer: {
            Button(say("Vai alla mappa", "Go to the map"), action: goToMap).buttonStyle(.big(.lamp))
        }
    }
}

/// A page inside a flow: it is closed by the flow, not by itself.
struct ModalPage<Content: View, Footer: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    var closeLabel = say("Chiudi", "Close")
    let close: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        Page(title: title, back: nil) { content } footer: { footer }
            .safeAreaInset(edge: .top, alignment: .leading) {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(theme.fill, in: .circle)
                }
                .foregroundStyle(theme.ink)
                .accessibilityLabel(closeLabel)
                .padding(.leading, 20)
                .padding(.top, 12)
            }
    }
}

/// Says what went wrong, and offers to try again when it can help.
struct ProblemCard: View {
    let text: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle").fontWeight(.semibold) }
            if let retry {
                Button(say("Riprova", "Try again"), action: retry).buttonStyle(.big()).environment(\.theme, .day)
            }
        }
        .foregroundStyle(Theme.day.ink)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hex(0xFFE7A8), in: .rect(cornerRadius: 22))
    }
}

extension PairingProblem {
    @MainActor var explanation: String {
        switch self {
        case .code(.notPorchlight): say("Questo non è un codice di Lanternkin.", "This is not a Lanternkin code.")
        case .code(.newerVersion): say(
            "Questo codice viene da una versione più recente. Aggiorna Lanternkin e riprova.",
            "This code comes from a newer version. Update Lanternkin and try again."
        )
        case .code(.damaged): say(
            "Il codice non si legge bene. Riprova più da vicino, o fai creare un codice nuovo.",
            "The code cannot be read well. Try again from closer, or have a new one made."
        )
        case .ownCode: say(
            "Questo è il tuo codice. Inquadra quello sull'altro telefono.",
            "This is your own code. Scan the one on the other phone."
        )
        case .otherServer: say(
            "Quella persona usa un altro server. Per vedervi dovete usare lo stesso.",
            "That person uses another server. To see each other you must use the same one."
        )
        case .alreadyRegistered: say(
            "Questo codice serve solo al primo telefono, e il tuo è già registrato.",
            "This code is only for the first phone, and yours is already registered."
        )
        case .needsInvite: say(
            "Questo codice non contiene un invito. Fai aprire \"Aggiungi una persona\" sull'altro telefono e riprova.",
            "This code has no invitation. Have \"Add a person\" opened on the other phone and try again."
        )
        case .inviteExpired: say(
            "Il codice è scaduto o è già stato usato. Fanne creare uno nuovo sull'altro telefono.",
            "The code has expired or has already been used. Have a new one made on the other phone."
        )
        case .keyChanged(let name): say(
            "Il codice dice di essere il telefono di \(name), ma la chiave è diversa. Non condividere: chiedi a \(name) di reinstallare Lanternkin e riprovate di persona.",
            "The code says it is \(name)'s phone, but the key is different. Do not share: ask \(name) to reinstall Lanternkin and try again in person."
        )
        case .unknownPhone: say(
            "L'altro telefono non è più registrato. Deve inquadrare un invito e poi mostrarti un codice nuovo.",
            "The other phone is no longer registered. It has to scan an invitation and then show you a new code."
        )
        case .notRegistered: say(
            "Il server non riconosce più questo telefono. Inquadra il codice di una persona che lo usa già.",
            "The server no longer recognises this phone. Scan the code of somebody who already uses it."
        )
        case .server(.unreachable): say(
            "Il server non risponde. Controlla la connessione e riprova.",
            "The server is not answering. Check the connection and try again."
        )
        case .server: say(
            "Il server ha avuto un problema. Riprova fra qualche minuto.",
            "The server had a problem. Try again in a few minutes."
        )
        case .storage: say(
            "Lanternkin non riesce a salvare i dati. Libera un po' di spazio e riprova.",
            "Lanternkin cannot save its data. Free up some space and try again."
        )
        }
    }
}
