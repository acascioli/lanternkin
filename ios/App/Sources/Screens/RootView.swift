import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    /// The introduction goes on while the phone registers itself, half way through.
    @AppStorage("isWelcomed") private var isWelcomed = false

    var body: some View {
        Group {
            if model.stage == .waiting {
                LockedView()
            } else if model.stage == .new || !isWelcomed {
                WelcomeFlow { isWelcomed = true }
                    // Also on a phone restored from the copy of another one.
                    .onAppear { isWelcomed = false }
            } else {
                HomeView()
            }
        }
        .themed()
        .onChange(of: LanguageStore.shared.current, initial: true) { old, new in
            // The voice of VoiceOver follows the words, not the phone.
            UIApplication.shared.accessibilityLanguage = new.rawValue
            if old != new { model.languageChanged() }
        }
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active { model.opened() } else if phase == .background { model.closed() }
        }
    }
}

/// The data cannot be read, although the phone is unlocked.
private struct LockedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(title: say("Porchlight non riesce a leggere i suoi dati", "Porchlight cannot read its data"), back: nil) {
            Text(say(
                "Finché non ci riesce non invia la tua posizione. Riavvia il telefono, sbloccalo e riapri l'app.",
                "Until it can, it does not send your location. Restart the phone, unlock it and open the app again."
            ))
        } footer: {
            Button(say("Riprova", "Try again")) { model.opened() }.buttonStyle(.big())
        }
    }
}
