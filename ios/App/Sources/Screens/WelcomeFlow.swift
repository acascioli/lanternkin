import CoreLocation
import PorchlightKit
import SwiftUI

/// First launch: name, permission, and the first code.
struct WelcomeFlow: View {
    private enum Step: Hashable { case permission, pairing }

    let finished: () -> Void
    @State private var path: [Step] = []
    @AppStorage("draftName") private var name = ""
    @State private var demo: AppModel?

    var body: some View {
        NavigationStack(path: $path) {
            NameStep(name: $name, tryIt: startDemo) { path.append(.permission) }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .permission: PermissionStep { path.append(.pairing) }
                    case .pairing: FirstCodeStep(name: name, tryIt: startDemo, finished: finished)
                    }
                }
        }
        .fullScreenCover(item: $demo) { model in
            HomeView()
                .themed()
                .environment(model)
                .task { await model.runDemo() }
        }
    }

    private func startDemo() {
        let model = AppModel(demo: Demo(start: .now))
        model.leaveDemo = { demo = nil }
        demo = model
    }
}

/// For whoever has no code yet, or only wants to look.
private struct DemoButton: View {
    let action: () -> Void

    var body: some View {
        Button(say("Prova con persone inventate", "Try it with made-up people"), action: action).buttonStyle(.big(.quiet))
    }
}

private struct NameStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Binding var name: String
    let tryIt: () -> Void
    let next: () -> Void
    @FocusState private var isWriting: Bool

    var body: some View {
        Page(title: say("Come ti chiami?", "What is your name?"), back: nil) {
            deletion
            if model.startsOver {
                Text(say(
                    "Per il server questo è un telefono nuovo: succede quando si reinstalla Lanternkin o si cambia iPhone. Le persone di prima vanno aggiunte di nuovo, con il codice.",
                    "For the server this is a new phone: it happens after reinstalling Lanternkin or changing iPhone. The people you had must be added again, with the code."
                ))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.fill, in: .rect(cornerRadius: 18))
            }
            Text(say(
                "Lo vedranno solo le persone con cui condividi la posizione. Il server non lo conosce.",
                "Only the people you share your location with will see it. The server does not know it."
            ))
                .foregroundStyle(theme.soft)
            TextField(say("Il tuo nome", "Your name"), text: $name)
                .font(.title3.weight(.semibold))
                .textContentType(.givenName)
                .submitLabel(.continue)
                .focused($isWriting)
                .padding(.horizontal, 18)
                .frame(minHeight: 60)
                .background(theme.fill, in: .rect(cornerRadius: 16))
                .onSubmit { if isValid { next() } }
        } footer: {
            Button(say("Continua", "Continue"), action: next).buttonStyle(.big(.lamp)).disabled(!isValid)
            DemoButton(action: tryIt)
        }
        // The keyboard would cover what is said about the deletion.
        .onAppear { isWriting = name.isEmpty && model.deletion == .none }
    }

    private var isValid: Bool { PersonCard.cleanName(name) != nil }

    /// The phone was erased here. The server may not know yet.
    @ViewBuilder private var deletion: some View {
        switch model.deletion {
        case .none: EmptyView()
        case .travelling: note(say("Cancello il telefono di prima dal server…", "Deleting the previous phone from the server…"))
        case .done: note(say("Il server ha cancellato il telefono di prima e le sue posizioni.", "The server has deleted the previous phone and its locations."))
        case .waiting: ProblemCard(text: say(
            "Il server non risponde: conserva ancora l'ultima posizione inviata da questo telefono, e chi ti vedeva può vederla. Lanternkin riprova da sola: non eliminare l'app finché questo messaggio non sparisce.",
            "The server is not answering: it still has the last location sent by this phone, and whoever could see you can still see it. Lanternkin keeps trying on its own: do not delete the app until this message goes away."
        )) { model.tryAgainNow() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.fill, in: .rect(cornerRadius: 18))
    }
}

/// iOS asks twice, and each question only once: this screen explains them first.
private struct PermissionStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let next: () -> Void
    @State private var isAsking = false

    var body: some View {
        Page(title: say("Lascia la luce accesa", "Leave the light on")) {
            Lamp(say("Io", "Me"), isLit: true, size: 60)
                .padding(44)
                .background(theme.halo.opacity(0.3), in: .circle)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            switch model.permissions.location {
            case .always:
                Text(say(
                    "Tutto pronto: Lanternkin può aggiornare la tua posizione anche quando è chiusa.",
                    "All set: Lanternkin can update your location even when it is closed."
                ))
            case .never:
                Text(markdown: say(
                    "Senza il permesso non vedi gli altri e loro non vedono te. Per cambiarlo apri Impostazioni, Posizione, e scegli **Sempre**.",
                    "Without the permission you cannot see the others and they cannot see you. To change it open Settings, Location, and choose **Always**."
                ))
            default:
                Text(markdown: say(
                    """
                    Lanternkin aggiorna la tua posizione anche quando è chiusa. iPhone te lo chiederà due volte: \
                    scegli prima **Consenti quando utilizzi l'app**, poi **Passa a Consenti sempre**.
                    """,
                    """
                    Lanternkin updates your location even when it is closed. iPhone will ask you twice: \
                    first choose **Allow While Using App**, then **Change to Always Allow**.
                    """
                ))
            }
            Text(say(
                "Non chiudere l'app facendola scorrere via dalle app aperte: iPhone potrebbe non riavviarla più da solo.",
                "Do not close the app by swiping it away from the open apps: iPhone may not start it again on its own."
            ))
                .foregroundStyle(theme.soft)
            Text(say("Il GPS lavora solo quando ti sposti.", "The GPS works only while you are moving."))
                .foregroundStyle(theme.soft)
        } footer: {
            if canAsk {
                Button(say("Continua", "Continue")) {
                    isAsking = true
                    model.location.askNextPermission()
                }
                .buttonStyle(.big(.lamp))
            } else {
                if model.permissions.location != .always {
                    Button(say("Apri Impostazioni", "Open Settings")) { openSettings() }.buttonStyle(.big(.quiet))
                }
                Button(say("Continua", "Continue"), action: next).buttonStyle(.big(.lamp))
            }
        }
        .onChange(of: model.location.authorization) { _, status in
            guard isAsking else { return }
            // The second question follows the first at once.
            if status == .authorizedWhenInUse { model.location.askNextPermission() }
            if status == .authorizedAlways { next() }
        }
    }

    private var canAsk: Bool {
        switch model.location.authorization {
        case .notDetermined: true
        case .authorizedWhenInUse: !model.location.hasAskedAlways
        default: false
        }
    }
}

private struct FirstCodeStep: View {
    @Environment(\.theme) private var theme
    let name: String
    let tryIt: () -> Void
    let finished: () -> Void
    @State private var isPairing = false

    var body: some View {
        Page(title: say("Inquadra il primo codice", "Scan the first code")) {
            Text(say(
                "Trova una persona che usa già Lanternkin. Sul suo telefono: Impostazioni, Aggiungi una persona.",
                "Find somebody who already uses Lanternkin. On their phone: Settings, Add a person."
            ))
            Text(say(
                "Se sei la prima persona, il codice te lo dà chi gestisce il server.",
                "If you are the first person, you get the code from whoever runs the server."
            ))
                .foregroundStyle(theme.soft)
            Text(say(
                "Il codice si legge solo di persona: così solo i vostri telefoni possono leggere le posizioni.",
                "The code is scanned only in person: this way only your phones can read the locations."
            ))
                .foregroundStyle(theme.soft)
        } footer: {
            Button { isPairing = true } label: { Label(say("Inquadra il codice", "Scan the code"), systemImage: "qrcode.viewfinder") }
                .buttonStyle(.big())
            DemoButton(action: tryIt)
        }
        .fullScreenCover(isPresented: $isPairing) {
            PairingFlow(start: .scan, name: name, registered: finished).themed()
        }
    }
}
