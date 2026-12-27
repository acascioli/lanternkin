import PorchlightKit
import SealedMessage
import SwiftUI

/// The map, and below it the people, one person, or the pause.
struct HomeView: View {
    private enum Screen: Hashable { case settings, watchers }

    @Environment(AppModel.self) private var model
    @Environment(ThemeStore.self) private var themes
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var path: [Screen] = []
    @State private var target = MapTarget()
    @State private var eyes = MapEyes()
    @State private var panelHeight: CGFloat = 0
    @State private var isChoosingPause = false
    @State private var pairing: PairingFlow.Start?
    @State private var isVisible = false
    @State private var hasBeenOpened = false
    @Environment(\.dynamicTypeSize) private var textSize

    private var isOnScreen: Bool { isVisible && phase == .active && pairing == nil }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { screen in
                ZStack(alignment: .bottom) {
                    map(topInset: screen.safeAreaInsets.top, bottomInset: screen.safeAreaInsets.bottom)
                    VStack(spacing: 0) {
                        buttons
                        Spacer(minLength: 0)
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .bottom, spacing: 10) { credit; Spacer(minLength: 0); demoSign }
                            VStack(alignment: .leading, spacing: 8) { demoSign; credit }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                        panel(maxHeight: screen.size.height * 0.62)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Screen.self) { screen in
                Group {
                    switch screen {
                    case .settings: SettingsView { path = [] }
                    case .watchers: WatchersView { path = [] }
                    }
                }
                .background(SwipeBack())
            }
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
        }
        .sheet(isPresented: $isChoosingPause) { PauseChoice().themed() }
        .fullScreenCover(item: $pairing) { start in PairingFlow(start: start, name: model.myName).themed() }
        .onChange(of: phase, initial: true) { _, phase in hasBeenOpened = hasBeenOpened || phase == .active }
        .onChange(of: isOnScreen && !model.isHidden, initial: true) { _, open in model.location.isMapOpen = open }
        .onChange(of: model.isHidden) { _, hidden in
            isChoosingPause = false
            if hidden { target.person = nil }
        }
        .onChange(of: model.people.map(\.id)) { _, ids in
            if let person = target.person, !ids.contains(person) { target.person = nil }
        }
    }

    // MARK: Map

    private func map(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack {
            theme.land
            // iOS also starts the app without showing it. A map made then never shows its pins, and asks for tiles nobody sees.
            if hasBeenOpened, let server = model.server {
                FamilyMap(
                    server: server, area: model.mapArea, isDetailed: themes.isMapDetailed, language: LanguageStore.shared.current,
                    pins: model.isHidden ? [] : pins, target: target,
                    covered: UIEdgeInsets(top: topInset + (theme.isEye ? 150 : 60), left: 0, bottom: panelHeight + bottomInset + demoSignHeight, right: 0),
                    eyes: eyes, compass: model.location.compass, select: { choose($0) }
                )
                .accessibilityHidden(model.isHidden)
                if theme.isEye, !model.isHidden {
                    GeometryReader { area in
                        EyeOverlay(
                            pins: pins, selected: target.person.map(Pin.Who.person), eyes: eyes,
                            center: CGPoint(x: area.size.width / 2, y: topInset + 60), isOnScreen: isOnScreen, showEveryone: showEveryone
                        )
                    }
                }
            }
            if model.isHidden {
                theme.background.opacity(0.62)
                if theme.isEye, model.isPaused {
                    GeometryReader { area in
                        RingOverlay(
                            eye: CGPoint(x: area.size.width / 2, y: topInset + 60), floor: area.size.height - panelHeight - bottomInset
                        )
                    }
                } else {
                    VStack {
                        PauseEmblem(isBlocked: !model.isPaused)
                    }
                    .padding(.top, topInset)
                    .padding(.bottom, panelHeight + bottomInset)
                    .accessibilityHidden(true)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var pins: [Pin] {
        var pins = model.people.compactMap { row -> Pin? in
            guard row.presence.seen != nil, let position = row.person.last?.position else { return nil }
            return Pin(
                who: .person(row.id), name: row.name, figure: row.person.figure, lat: Double(position.latE7) / 1e7, lon: Double(position.lonE7) / 1e7,
                accuracyM: Double(position.accuracyM), isLit: row.presence.isLive, sentence: row.status.sentence
            )
        }
        if let fix = model.location.myFix {
            pins.append(Pin(who: .me, name: say("Io", "Me"), figure: nil, lat: fix.lat, lon: fix.lon, accuracyM: fix.accuracyM, isLit: !model.location.isMyFixOld, sentence: ""))
        }
        return pins
    }

    private var buttons: some View {
        HStack(alignment: .top) {
            if target.person != nil {
                FloatingButton(label: say("Torna a tutte le persone", "Back to everybody"), icon: "chevron.left") { target.person = nil }
            }
            Spacer()
            VStack(spacing: 10) {
                FloatingButton(
                    label: model.troubles.isEmpty
                        ? say("Impostazioni", "Settings")
                        : say("Impostazioni, c'è qualcosa da sistemare", "Settings, there is something to fix"),
                    icon: "slider.horizontal.3", hasDot: !model.troubles.isEmpty
                ) { path.append(.settings) }
                if !theme.isEye, !model.isHidden, pins.count > 0 {
                    FloatingButton(label: say(
                        "Mostra tutti sulla mappa",
                        "Show everybody on the map"
                    ), icon: "location.viewfinder") { showEveryone() }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var credit: some View {
        Link("© OpenStreetMap", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            .font(.system(size: 12))
            .foregroundStyle(theme.soft)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(theme.sheet.opacity(0.88), in: .rect(cornerRadius: 7))
    }

    private var demoSignHeight: CGFloat { model.isDemo ? (textSize.isAccessibilitySize ? 100 : 40) : 0 }

    /// Always in sight: nobody must take these people for real ones.
    @ViewBuilder private var demoSign: some View {
        if model.isDemo {
            HStack(spacing: 10) {
                Text(say("Persone inventate", "Made-up people")).font(.footnote.weight(.semibold)).foregroundStyle(theme.ink)
                Button(say("Esci", "Exit"), action: model.leaveDemo)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(theme.onLamp)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(theme.lamp, in: .capsule)
                    .accessibilityLabel(say("Esci dalla prova", "Leave the trial"))
            }
            .padding(.leading, 16)
            .background(theme.float, in: .capsule)
            .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
            // Larger than this it would cover the people.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private func choose(_ id: DeviceID) { target = MapTarget(person: id, request: target.request + 1) }

    private func showEveryone() { target = MapTarget(request: target.request + 1) }

    // MARK: Panel

    @ViewBuilder private func panel(maxHeight: CGFloat) -> some View {
        if model.isPaused {
            PausedPanel(maxHeight: maxHeight) { isChoosingPause = true }
        } else if model.isHidden, !model.people.isEmpty {
            BlockedPanel(maxHeight: maxHeight)
        } else if let row = target.person.flatMap(model.row) {
            PersonPanel(row: row, maxHeight: maxHeight) { pairing = .myCode }
        } else {
            Panel {
                if model.people.isEmpty {
                    nobody
                } else {
                    FittingScroll(maxHeight: maxHeight - 15) {
                        VStack(spacing: 0) {
                            notice
                            if model.offersNotifications { NotificationOffer() }
                            ForEach(model.people) { row in
                                Button { choose(row.id) } label: { PersonLine(row: row, isLast: row.id == model.people.last?.id) }
                                    .buttonStyle(.plain)
                            }
                        }
                    } buttons: {
                        actions
                    }
                }
            }
        }
    }

    /// Old positions are still shown, with their age. This says why they do not change.
    @ViewBuilder private var notice: some View {
        if model.troubles.contains(.serverUnreachable) {
            Label(say(
                "Server non raggiungibile: vedi le ultime posizioni arrivate.",
                "Server not reachable: you see the last locations that arrived."
            ), systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.day.ink)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.hex(0xFFE7A8), in: .rect(cornerRadius: 14))
                .padding(.bottom, 4)
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { watchersButton(true); pauseButton(false) }
            VStack(spacing: 10) { watchersButton(true); pauseButton(true) }
        }
        .padding(.top, 12)
    }

    private func watchersButton(_ wide: Bool) -> some View {
        Button { path.append(.watchers) } label: { Label(watcherCount, systemImage: "eye") }.buttonStyle(.big(.quiet, wide: wide))
    }

    private func pauseButton(_ wide: Bool) -> some View {
        Button { isChoosingPause = true } label: { Label(say("Pausa", "Pause"), systemImage: "pause") }.buttonStyle(.big(.main, wide: wide))
    }

    private var watcherCount: String {
        let count = model.watcherCount
        return switch count {
        case 0: say("Non mi vede nessuno", "Nobody sees me")
        case 1: say("Mi vede 1 persona", "1 person sees me")
        default: say("Mi vedono in \(count)", "\(count) people see me")
        }
    }

    @ViewBuilder private var nobody: some View {
        if model.isDemo {
            VStack(alignment: .leading, spacing: 10) {
                Text(say("Non è rimasto nessuno", "Nobody is left")).font(theme.title(28, relativeTo: .title)).accessibilityAddTraits(.isHeader)
                Text(say(
                    "Hai smesso di condividere con tutte le persone inventate. Esci e ricomincia per rivederle.",
                    "You stopped sharing with all the made-up people. Leave and start again to see them."
                ))
                    .foregroundStyle(theme.soft)
                Button(say("Esci dalla prova", "Leave the trial"), action: model.leaveDemo).buttonStyle(.big(.lamp)).padding(.top, 8)
            }
        } else {
            firstPerson
        }
    }

    private var firstPerson: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(say("Ancora nessuno", "Nobody yet")).font(theme.title(28, relativeTo: .title)).accessibilityAddTraits(.isHeader)
            Text(say(
                "Aggiungi la prima persona: vi vedrete a vicenda appena avrete inquadrato i vostri codici.",
                "Add the first person: you will see each other as soon as you have scanned each other's code."
            ))
                .foregroundStyle(theme.soft)
            Button { pairing = .myCode } label: { Label(say("Aggiungi una persona", "Add a person"), systemImage: "person.badge.plus") }
                .buttonStyle(.big(.lamp))
                .padding(.top, 8)
            // Removed a moment ago, and the server does not know it yet.
            if model.watcherCount > 0 { watchersButton(true) }
        }
    }
}

extension PairingFlow.Start: Identifiable {
    var id: Self { self }
}

private struct PersonLine: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    let row: PersonRow
    let isLast: Bool

    var body: some View {
        HStack(spacing: 14) {
            Portrait(name: row.name, figure: row.person.figure, isLit: row.presence.isLive)
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(theme.isEye ? theme.title(20, relativeTo: .title3) : .body.weight(.semibold))
                    Text(row.needsUpdate ? say(
                        "Aggiorna Lanternkin per vedere dov'è",
                        "Update Lanternkin to see where they are"
                    ) : row.status.title).font(.subheadline).foregroundStyle(theme.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.status.time)
                    .font(.subheadline.weight(row.presence.isLive ? .semibold : .regular))
                    .foregroundStyle(row.presence.isLive ? theme.ink : theme.soft)
                    .multilineTextAlignment(size.isAccessibilitySize ? .leading : .trailing)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .overlay(alignment: .bottom) { if !isLast { Rectangle().fill(theme.line).frame(height: 1) } }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct PersonPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var directions = Directions()
    let row: PersonRow
    let maxHeight: CGFloat
    let showCode: () -> Void

    var body: some View {
        ScrollViewReader { reader in
            panel
                // With very large text the answer to the button would stay below, out of sight.
                .onChange(of: model.asks[row.id]) { _, asking in
                    if asking?.text(name: row.name, now: .now) != nil {
                        withAnimation { reader.scrollTo(Self.note, anchor: .top) }
                    }
                }
        }
    }

    private static let note = "note"

    private var panel: some View {
        Panel {
            FittingScroll(maxHeight: maxHeight) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        Portrait(name: row.name, figure: row.person.figure, isLit: row.presence.isLive, size: 52)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).font(theme.title(26, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                            Text(row.status.sentence).foregroundStyle(theme.soft)
                        }
                    }
                    .padding(.vertical, 9)
                    ForEach(row.status.facts, id: \.label) { FactRow(label: $0.label, value: $0.value) }
                    FactRow(label: say("Codice del telefono", "Phone code"), value: row.id.code)
                    if canBeAsked { AskNote(row: row).id(Self.note) }
                    if row.needsUpdate {
                        Text(say(
                            "Il telefono di \(row.name) usa una versione più recente. Aggiorna Lanternkin per vedere dov'è.",
                            "\(row.name)'s phone uses a newer version. Update Lanternkin to see where they are."
                        ))
                            .padding(.top, 14)
                    } else if row.presence == .notAgreed {
                        Text(say(
                            "Fai inquadrare il tuo codice sul telefono di \(row.name): finché non succede non vi vedete.",
                            "Have \(row.name)'s phone scan your code: until then you cannot see each other."
                        ))
                            .padding(.top, 14)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } buttons: {
                if row.presence == .notAgreed, !row.needsUpdate {
                    Button { showCode() } label: { Label(say("Mostra il tuo codice", "Show your code"), systemImage: "qrcode") }
                        .buttonStyle(.big(.lamp)).padding(.top, 14)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { askAndGo }
                        VStack(spacing: 10) { askAndGo }
                    }
                    .question(of: directions)
                    .padding(.top, 14)
                }
            }
        }
    }

    private var canBeAsked: Bool { model.canAsk && row.presence.canBeAsked }

    @ViewBuilder private var askAndGo: some View {
        if canBeAsked { AskButton(row: row) }
        if row.presence.seen != nil, !row.needsUpdate, let position = row.person.last?.position {
            Button { directions.start(latE7: position.latE7, lonE7: position.lonE7, with: settings.navigator) } label: {
                Label(say("Indicazioni", "Directions"), systemImage: "location.north.fill")
            }
            .buttonStyle(.big())
        }
    }
}

/// Without the navigation bar iOS turns off going back with a swipe. This turns it on again.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
