import EngineCore
import PorchlightKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeStore.self) private var themes
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    let showMap: () -> Void
    @State private var isPairing = false
    @State private var isLeaving = false
    @State private var hasFailed = false
    @State private var navigators = Navigator.installed

    var body: some View {
        @Bindable var themes = themes
        @Bindable var languages = LanguageStore.shared
        Page(title: say("Impostazioni", "Settings"), backLabel: say("Torna alla mappa", "Back to the map")) {
            ThemePreview(figure: model.myFigure)
            VStack(spacing: 0) {
                NavigationLink { FigureView() } label: {
                    row(say("Il tuo personaggio", "Your character"), model.myFigure?.title ?? say("Iniziale", "Initial"))
                }
                divider
                choice(
                    say("Aspetto", "Appearance"),
                    themes.isEye ? say("Il tema Occhio è sempre scuro.", "The Eye theme is always dark.")
                        : themes.appearance == .system ? say("Segue l'aspetto dell'iPhone.", "Follows the appearance of the iPhone.")
                        : say("Solo per Lanternkin.", "Only for Lanternkin."),
                    $themes.appearance, [(.system, say("Sistema", "System")), (.light, say("Chiaro", "Light")), (.dark, say("Scuro", "Dark"))]
                )
                .disabled(themes.isEye)
                divider
                toggle(
                    say("Tema Occhio", "Eye theme"),
                    say(
                        "I fuochi al posto delle lampade, e l'occhio che segue chi cerchi.",
                        "Fires instead of lamps, and the eye that follows whoever you look for."
                    ),
                    $themes.isEye
                )
                if themes.isEye {
                    divider
                    toggle(
                        say("Animazione dell'occhio", "Eye animation"),
                        themes.eyeMoves
                            ? say("Si ferma con il risparmio energetico e con Riduci movimento.", "Stops with Low Power Mode and with Reduce Motion.")
                            : say("L'occhio resta fermo, ma guarda chi scegli.", "The eye stays still, but looks at whoever you choose."),
                        $themes.eyeMoves
                    )
                }
                divider
                choice(
                    say("Dettaglio della mappa", "Map detail"),
                    // The map inside the app has no house numbers.
                    themes.isMapDetailed && model.isDemo
                        ? say("Con edifici, attività e fermate.", "With buildings, shops and stops.")
                        : themes.isMapDetailed
                        ? say(
                            "Con edifici, attività e fermate. Avvicinando la mappa compaiono anche i numeri civici.",
                            "With buildings, shops and stops. Zoom in to see house numbers too."
                        )
                        : say("Strade, nomi, acqua e parchi.", "Streets, names, water and parks."),
                    $themes.isMapDetailed, [(false, say("Essenziale", "Essential")), (true, say("Dettagliata", "Detailed"))]
                )
                if navigators.count > 1 {
                    divider
                    choice(
                        say("Navigatore", "Navigation app"),
                        navigator.wrappedValue == nil
                            ? say("Lanternkin ti chiede quale app usare ogni volta che tocchi Indicazioni.", "Lanternkin asks which app to use each time you tap Directions.")
                            : say("Si apre quando tocchi Indicazioni.", "Opens when you tap Directions."),
                        navigator, [(nil, say("Chiedi ogni volta", "Ask every time"))] + navigators.map { ($0, $0.title) }
                    )
                }
                divider
                choice(
                    say("Lingua", "Language"),
                    languages.choice == .automatic ? say("Segue la lingua dell'iPhone.", "Follows the language of the iPhone.")
                        : say("Solo per Lanternkin.", "Only for Lanternkin."),
                    $languages.choice, [(.automatic, say("Automatica", "Automatic")), (.italian, "Italiano"), (.english, "English")]
                )
                divider
                // These need a phone that really shares.
                if !model.isDemo {
                    toggle(say("Blocca Lanternkin", "Lock Lanternkin"), lockDetail, isLocking)
                    divider
                    Button(action: changeNotifications) { row(say("Avvisi", "Notifications"), model.notifications.text) }
                    divider
                    NavigationLink { StatusView(showMap: showMap) } label: {
                        row(say("Stato dell'app", "App status"), troubleCount, hasDot: !model.troubles.isEmpty)
                    }
                    divider
                }
                NavigationLink { WatchersView(showMap: showMap) } label: { row(say("Chi mi vede", "Who sees me"), watcherCount) }
                divider
                if !model.isDemo {
                    Button { isPairing = true } label: { row(say("Aggiungi una persona", "Add a person"), "") }
                    divider
                }
                NavigationLink { PrivacyView() } label: { row(say("Informativa", "Privacy"), "") }
                divider
                NavigationLink { LicensesView() } label: { row(say("Licenze", "Licenses"), "") }
                divider
                if model.isDemo {
                    Button(action: model.leaveDemo) { row(say("Esci dalla prova", "Leave the trial"), "") }
                } else {
                    Button { isLeaving = true } label: { row(say("Cancella questo telefono", "Delete this phone"), "").foregroundStyle(theme.danger) }
                }
            }
            .buttonStyle(.plain)
            if hasFailed {
                ProblemCard(text: say(
                    "Non è stato cancellato niente: il telefono non riesce a salvare. Sbloccalo, libera un po' di spazio e riprova.",
                    "Nothing was deleted: the phone cannot save. Unlock it, free up some space and try again."
                ))
            }
        } footer: {}
        .onChange(of: phase) { if phase == .active { navigators = Navigator.installed } }
        .alert(
            say("Cancellare questo telefono?", "Delete this phone?"), isPresented: $isLeaving
        ) {
            Button(say("Cancella", "Delete"), role: .destructive) {
                Task { do { try await model.erasePhone() } catch { hasFailed = true } }
            }
            Button(say("Annulla", "Cancel"), role: .cancel) {}
        } message: {
            Text(say(
                "Nessuno ti vedrà più e tu non vedrai più nessuno. Lanternkin si svuota e le tue posizioni vengono tolte dal server. Per ricominciare serve di nuovo un codice, di persona.",
                "Nobody will see you any more and you will see nobody. Lanternkin is emptied and your locations are removed from the server. To start again you need a code once more, in person."
            ))
        }
        .fullScreenCover(isPresented: $isPairing) { PairingFlow(start: .myCode, name: model.myName, showMap: showMap).themed() }
    }

    /// An app that is no longer on the phone is not a choice.
    private var navigator: Binding<Navigator?> {
        Binding { themes.navigator.flatMap { navigators.contains($0) ? $0 : nil } } set: { themes.navigator = $0 }
    }

    private var isLocking: Binding<Bool> { Binding { model.lock.isOn } set: { model.lock.turn($0) } }

    private var lockDetail: String {
        if model.lock.needsPasscode {
            return say("Prima imposta un codice nelle Impostazioni di iPhone.", "First set a passcode in the Settings of iPhone.")
        }
        return say(
            "Chiede Face ID o il codice del telefono. La tua posizione continua ad aggiornarsi.",
            "Asks for Face ID or the passcode of the phone. Your location keeps updating."
        )
    }

    private func changeNotifications() {
        if model.notifications == .notAsked { Task { await model.askNotifications() } } else { openSettings() }
    }

    private var divider: some View { Rectangle().fill(theme.line).frame(height: 1) }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.subheadline).foregroundStyle(theme.soft)
            }
        }
        .tint(theme.lamp)
        .padding(.vertical, 12)
        .frame(minHeight: 72)
    }

    private func choice<Value: Hashable>(_ title: String, _ detail: String, _ value: Binding<Value>, _ options: [(Value, String)]) -> some View {
        Menu {
            Picker(title, selection: value) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(title).fontWeight(.semibold)
                        Spacer(minLength: 8)
                        chosen(value.wrappedValue, options)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).fontWeight(.semibold)
                        chosen(value.wrappedValue, options)
                    }
                }
                Text(detail).font(.subheadline).foregroundStyle(theme.soft)
            }
            .foregroundStyle(theme.ink)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .frame(minHeight: 72)
            .contentShape(.rect)
        }
        .accessibilityLabel(title)
        .accessibilityValue(name(value.wrappedValue, options))
        .accessibilityHint(detail)
    }

    private func chosen<Value: Hashable>(_ value: Value, _ options: [(Value, String)]) -> some View {
        HStack(spacing: 5) {
            Text(name(value, options))
            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(theme.action)
    }

    private func name<Value: Hashable>(_ value: Value, _ options: [(Value, String)]) -> String {
        options.first { $0.0 == value }?.1 ?? ""
    }

    private func row(_ title: String, _ value: String, hasDot: Bool = false) -> some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text(title).fontWeight(.semibold)
                    Spacer(minLength: 8)
                    if hasDot { dot }
                    Text(value).font(.subheadline).foregroundStyle(theme.soft)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    HStack { if hasDot { dot }; Text(value).font(.subheadline).foregroundStyle(theme.soft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.right").foregroundStyle(theme.soft).accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var dot: some View { Circle().fill(Color.warning).frame(width: 10, height: 10).accessibilityHidden(true) }

    private var troubleCount: String {
        let count = model.troubles.count
        return thingsToFix(count)
    }

    private var watcherCount: String {
        if model.isHidden, !model.sharingStatus.mayStillBeVisible { return say("Adesso nessuno", "Nobody now") }
        let count = model.watcherCount
        return switch count {
        case 0: say("Nessuno", "Nobody")
        case 1: say("1 persona", "1 person")
        default: say("\(count) persone", "\(count) people")
        }
    }
}

/// A drawing of the map in the chosen theme.
private struct ThemePreview: View {
    @Environment(\.theme) private var theme
    let figure: Figure?

    var body: some View {
        GeometryReader { area in
            let (w, h) = (area.size.width, area.size.height)
            ZStack {
                theme.land
                Path { path in
                    path.move(to: CGPoint(x: -10, y: h * 0.8))
                    path.addCurve(to: CGPoint(x: w + 10, y: h * 0.62), control1: CGPoint(x: w * 0.3, y: h * 0.55), control2: CGPoint(x: w * 0.6, y: h * 0.95))
                }
                .stroke(theme.isEye ? Color.hex(0x141B24) : theme.isDark ? Color.hex(0x0A1728) : Color.hex(0xA5CDE2), lineWidth: 20)
                Path { path in
                    for x in [0.12, 0.36, 0.62, 0.88] {
                        path.move(to: CGPoint(x: w * x, y: -10))
                        path.addLine(to: CGPoint(x: w * (x + 0.05), y: h + 10))
                    }
                    path.move(to: CGPoint(x: -10, y: h * 0.42))
                    path.addLine(to: CGPoint(x: w + 10, y: h * 0.28))
                }
                .stroke(theme.isEye ? Color.hex(0x4B4041) : theme.isDark ? Color.hex(0x2C4462) : .white, lineWidth: 5)
                me.position(x: w * 0.24, y: h * 0.6)
                person("M").position(x: w * 0.78, y: h * 0.56)
                if theme.isEye {
                    EyeView(unit: 44, look: CGSize(width: w * 0.28, height: h * 0.3), time: 2).position(x: w / 2, y: h * 0.36)
                }
            }
        }
        .frame(height: 150)
        .clipShape(.rect(cornerRadius: 22))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var me: some View {
        if let figure {
            Miniature(figure: figure, isLit: true, width: 59)
                .offset(y: Miniature.height(width: 59) / 2 - Miniature.ground(width: 59))
                .background { Circle().fill(theme.halo.opacity(0.3)).frame(width: 74, height: 74) }
        } else {
            person("A")
        }
    }

    private func person(_ letter: String) -> some View {
        Lamp(letter, isLit: true, size: 38, isOnMap: true).padding(18).background(theme.halo.opacity(0.3), in: .circle)
    }
}

@MainActor private func thingsToFix(_ count: Int) -> String {
    switch count {
    case 0: say("Tutto a posto", "All good")
    case 1: say("Una cosa da sistemare", "One thing to fix")
    default: say("\(Wording.count(count).capitalized) cose da sistemare", "\(Wording.count(count).capitalized) things to fix")
    }
}

/// Everything needed to understand whether the phone is doing its job.
struct StatusView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    let showMap: () -> Void
    @State private var isPairing = false
    @State private var journal: URL?

    var body: some View {
        let troubles = model.troubles
        Page(title: thingsToFix(troubles.count), backLabel: say("Torna alle impostazioni", "Back to the settings")) {
            ForEach(troubles, id: \.self) { trouble in card(trouble) }
            VStack(spacing: 0) {
                FactRow(label: say("Ultimo invio", "Last sent"), value: model.sharingStatus.lastSentAt.map(when) ?? say("Nessuno", "None"))
                if let reason = model.sharingStatus.lastReason { FactRow(label: say("Motivo", "Reason"), value: reason.text) }
                FactRow(label: say("In questo momento", "Right now"), value: model.location.state.text)
                FactRow(label: say("Permesso di posizione", "Location permission"), value: model.permissions.location.text)
                FactRow(label: "Server", value: troubles.contains(.serverUnreachable)
                    ? say("Non raggiungibile", "Not reachable")
                    : say("Raggiungibile", "Reachable"))
                FactRow(label: say("GPS acceso oggi", "GPS on today"), value: gps)
                FactRow(label: say("Avvisi", "Notifications"), value: model.notifications.text)
                FactRow(label: say("Codice di questo telefono", "Code of this phone"), value: model.myCode)
            }
            // Under the button it would take half of the screen.
            if textSize.isAccessibilitySize { journalNote }
        } footer: {
            if let journal {
                ShareLink(item: journal) { Text(say("Registro delle ultime 72 ore", "Log of the last 72 hours")) }.buttonStyle(.big(.quiet))
            }
            if !textSize.isAccessibilitySize { journalNote }
        }
        .onAppear { journal = model.location.journal.export() }
        .fullScreenCover(isPresented: $isPairing) { PairingFlow(start: .scan, name: model.myName, showMap: showMap).themed() }
    }

    private var journalNote: some View {
        Text(say(
            "Nel registro ci sono orari, cause e precisione. Nessuna posizione e nessun nome.",
            "The log has times, causes and accuracy. No locations and no names."
        ))
            .font(.footnote)
            .foregroundStyle(theme.soft)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ trouble: Trouble) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text("\(Text(trouble.title).fontWeight(.semibold)) \(trouble.detail)")
            } icon: {
                Image(systemName: "exclamationmark.triangle").fontWeight(.semibold)
            }
            switch trouble.remedy {
            case .settings: Button(say(
                "Apri Impostazioni",
                "Open Settings"
            )) { openSettings() }.buttonStyle(.big()).environment(\.theme, .day)
            case .invite: Button(say(
                "Inquadra un codice",
                "Scan a code"
            )) { isPairing = true }.buttonStyle(.big()).environment(\.theme, .day)
            case .update, nil: EmptyView()
            }
        }
        .foregroundStyle(Theme.day.ink)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hex(0xFFE7A8), in: .rect(cornerRadius: 22))
    }

    private func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? Wording().hour(date) : Wording().at(date)
    }

    private var gps: String {
        let minutes = Int(model.location.gpsToday.today() / 60)
        if minutes < 60 { return minutes == 1 ? say("1 minuto", "1 minute") : say("\(minutes) minuti", "\(minutes) minutes") }
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}

struct WatchersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let showMap: () -> Void
    @State private var leaving: PersonRow?
    @State private var hasFailed = false
    @State private var isPairing = false

    var body: some View {
        Page(title: title) {
            if hasFailed {
                ProblemCard(text: say(
                    "Non è cambiato niente: il telefono non riesce a salvare. Libera un po' di spazio e riprova.",
                    "Nothing has changed: the phone cannot save. Free up some space and try again."
                ))
            }
            if model.hasGoodbyes {
                ProblemCard(text: Trouble.goodbyePending.title + " " + Trouble.goodbyePending.detail) { model.tryAgainNow() }
            }
            VStack(spacing: 0) {
                ForEach(model.people) { row in
                    HStack(spacing: 14) {
                        Portrait(name: row.name, figure: row.person.figure, isLit: row.person.status != nil)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).fontWeight(.semibold)
                            Text(row.person.status == nil ? row.status.title : Wording().from(row.person.since))
                                .font(.subheadline).foregroundStyle(theme.soft)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        Button(say("Smetti", "Stop")) { leaving = row }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.danger)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(theme.fill, in: .rect(cornerRadius: 14))
                            .accessibilityLabel(say("Smetti di condividere con \(row.name)", "Stop sharing with \(row.name)"))
                    }
                    .padding(.vertical, 14)
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            }
            Text(say(
                "Se smetti con una persona, non vi vedete più a vicenda. Per ricominciare serve di nuovo il codice, di persona.",
                "If you stop with somebody, neither of you sees the other any more. To start again you need the code once more, in person."
            ))
                .foregroundStyle(theme.soft)
        } footer: {
            if !model.isDemo {
                Button { isPairing = true } label: { Label(say("Aggiungi una persona", "Add a person"), systemImage: "person.badge.plus") }
                    .buttonStyle(.big())
            }
        }
        .alert(
            say(
                "Smettere di condividere con \(leaving?.name ?? "")?",
                "Stop sharing with \(leaving?.name ?? "")?"
            ), isPresented: .constant(leaving != nil),
            presenting: leaving
        ) { row in
            Button(say("Smetti", "Stop"), role: .destructive) {
                leaving = nil
                do {
                    try model.stopSharing(with: row.id)
                    hasFailed = false
                } catch {
                    hasFailed = true
                }
            }
            Button(say("Annulla", "Cancel"), role: .cancel) { leaving = nil }
        } message: { row in
            Text(say("Tu e \(row.name) non vi vedrete più.", "You and \(row.name) will no longer see each other."))
        }
        .fullScreenCover(isPresented: $isPairing) { PairingFlow(start: .myCode, name: model.myName, showMap: showMap).themed() }
    }

    private var title: String {
        if model.isHidden, !model.sharingStatus.mayStillBeVisible { return say("Adesso non ti vede nessuno", "Nobody sees you now") }
        return switch model.watcherCount {
        case 0: say("Non ti vede nessuno", "Nobody sees you")
        case 1: say("Ti vede una persona", "One person sees you")
        case let count: say("Ti vedono \(Wording.count(count)) persone", "\(Wording.count(count).capitalized) people see you")
        }
    }
}

extension SendReason {
    @MainActor var text: String {
        switch self {
        case .start: say("Avvio", "Start")
        case .departure: say("Partenza", "Departure")
        case .moving: say("Spostamento", "On the move")
        case .arrival: say("Arrivo", "Arrival")
        case .heartbeat: say("Segnale periodico", "Periodic signal")
        }
    }
}

extension EngineState {
    @MainActor var text: String {
        switch self {
        case .still: say("In sosta", "Not moving")
        case .moving: say("In movimento", "Moving")
        case .paused: say("In pausa", "Paused")
        case .blocked: say("Posizione spenta", "Location off")
        }
    }
}

extension NotificationAccess {
    @MainActor var text: String {
        switch self {
        case .notAsked: say("Da chiedere", "Not asked yet")
        case .allowed: say("Permessi", "Allowed")
        case .refused: say("Spenti", "Off")
        }
    }
}

extension Permissions.Location {
    @MainActor var text: String {
        switch self {
        case .notAsked: say("Da chiedere", "Not asked yet")
        case .never: say("Mai", "Never")
        case .whileUsing: say("Mentre usi l'app", "While using the app")
        case .always: say("Sempre", "Always")
        }
    }
}
