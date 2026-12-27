import CoreLocation
import PorchlightKit
import SwiftUI

/// First launch: name, permission, and the first code.
struct WelcomeFlow: View {
    private enum Step: Hashable { case permission, pairing, server }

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
                    case .pairing: FirstCodeStep(name: name, tryIt: startDemo, explain: { path.append(.server) }, finished: finished)
                    case .server: ServerStep()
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
    let explain: () -> Void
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
            Button(action: explain) {
                HStack {
                    Text(say("Non hai ancora un server?", "No server yet?")).fontWeight(.semibold)
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right").foregroundStyle(theme.soft).accessibilityHidden(true)
                }
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 18)
                .frame(minHeight: 56)
                .background(theme.fill, in: .rect(cornerRadius: 16))
            }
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

/// For whoever finds the app before knowing anybody who uses it.
private struct ServerStep: View {
    @Environment(\.theme) private var theme
    private static let guide = URL(string: "https://github.com/acascioli/lanternkin/blob/main/GUIDE.md")!

    var body: some View {
        Page(title: say("Che cosa serve", "What you need")) {
            Text(say(
                "Lanternkin non ha un server pubblico: ogni famiglia usa il proprio. Basta che lo installi una persona sola.",
                "Lanternkin has no public server: every family uses its own. One person installs it for everybody."
            ))
            step(1, say("Il server", "The server"), say(
                "Una piccola macchina Debian sempre accesa, con un indirizzo in rete. La guida dice quali comandi dare.",
                "A small Debian machine that is always on, with an address on the internet. The guide has the commands to run."
            ))
            step(2, say("Le mappe", "The maps"), say(
                "Si sceglie di quali zone avere strade ed edifici: una regione, un paese o più di uno.",
                "You choose which areas have streets and buildings: a region, a country, or more than one."
            ))
            step(3, say("Il primo codice", "The first code"), say(
                "Lo crea il server, e lo inquadra il primo telefono. Da lì ogni telefono può aggiungere il successivo.",
                "The server makes it, and the first phone scans it. From then on every phone can add the next one."
            ))
        } footer: {
            Link(say("Apri la guida (in inglese)", "Open the guide"), destination: Self.guide).buttonStyle(.big(.lamp))
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(number, format: .number).font(theme.title(22)).monospacedDigit().foregroundStyle(theme.soft).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(text).foregroundStyle(theme.soft)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
