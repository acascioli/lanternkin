import LocalAuthentication
import Observation
import PorchlightKit
import SwiftUI

/// Hides the screens until the owner of the phone shows who they are. It concerns
/// who looks: the position of this phone keeps being sent.
@MainActor @Observable
final class AppLock {
    private(set) var isOn: Bool
    private(set) var isLocked: Bool
    private(set) var isAsking = false
    /// Nothing can be locked without a passcode on the phone.
    private(set) var needsPasscode = false

    /// Not among the preferences: before the first unlock those read as empty.
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var leftAt: TimeInterval?
    /// iOS is asked once at every opening. Afterwards the person presses the button.
    @ObservationIgnored private var hasAsked = false
    /// Above everything: sheets and whole screens would cover a view.
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored var makeCover: (() -> UIViewController)?

    init(folder: URL) {
        file = folder.appending(path: "lock")
        let isOn = FileManager.default.fileExists(atPath: file.path)
        self.isOn = isOn
        isLocked = isOn
    }

    /// iOS takes the picture for the list of open apps right after these messages,
    /// so the cover must be there before they return.
    func start() {
        listen(UIScene.willEnterForegroundNotification) { lock, scene in
            guard lock.isOn else { return }
            if LockRule.mustAsk(leftAt: lock.leftAt, now: LocationController.now) {
                lock.isLocked = true
                lock.hasAsked = false
            }
            lock.cover(scene)
        }
        listen(UIScene.didActivateNotification) { lock, scene in
            guard lock.isOn else { return }
            guard lock.isLocked else { lock.uncover(); return }
            lock.cover(scene)
            if !lock.hasAsked { lock.unlock() }
        }
        listen(UIScene.willDeactivateNotification) { lock, scene in
            if lock.isOn { lock.cover(scene) }
        }
        listen(UIScene.didEnterBackgroundNotification) { lock, _ in
            if !lock.isLocked { lock.leftAt = LocationController.now }
        }
    }

    private func listen(_ name: Notification.Name, _ act: @escaping @MainActor (AppLock, UIWindowScene) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] message in
            nonisolated(unsafe) let object = message.object
            MainActor.assumeIsolated {
                guard let self, let scene = object as? UIWindowScene else { return }
                act(self, scene)
            }
        }
    }

    func unlock() {
        guard !isAsking else { return }
        switch Self.passcode {
        case .missing:
            // Taking it away needs the passcode itself. Nobody must be left outside.
            set(false)
            isLocked = false
            uncover()
        case .unknown:
            hasAsked = true
        case .present:
            (isAsking, hasAsked) = (true, true)
            Task {
                let isOwner = await Self.ask(say("Per vedere dove sono le persone.", "To see where people are."))
                isAsking = false
                guard isOwner else { return }
                isLocked = false
                if UIApplication.shared.applicationState == .active { uncover() }
            }
        }
    }

    /// Both ways: the first proves that it works, the second that it is the owner who opens it.
    func turn(_ on: Bool) {
        guard on != isOn, !isAsking else { return }
        needsPasscode = Self.passcode == .missing
        guard !needsPasscode else { if !on { set(false) }; return }
        isAsking = true
        Task {
            let isOwner = await Self.ask(on ? say("Per accendere il blocco.", "To turn on the lock.") : say("Per spegnere il blocco.", "To turn off the lock."))
            isAsking = false
            if isOwner { set(on) }
        }
    }

    func erase() {
        set(false)
        isLocked = false
        uncover()
    }

    private func set(_ on: Bool) {
        if on {
            try? Data().write(to: file, options: .noFileProtection)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        isOn = FileManager.default.fileExists(atPath: file.path)
    }

    // MARK: Cover

    private func cover(_ scene: UIWindowScene) {
        // iOS can close the scene while the app keeps running, and open another one later.
        if window?.windowScene !== scene, let makeCover {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.rootViewController = makeCover()
            window.accessibilityViewIsModal = true
            self.window = window
        }
        window?.isHidden = false
    }

    private func uncover() {
        window?.isHidden = true
        window = nil
    }

    // MARK: Owner

    private enum Passcode { case present, missing, unknown }

    private static var passcode: Passcode {
        var error: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) { return .present }
        return error?.code == LAError.passcodeNotSet.rawValue ? .missing : .unknown
    }

    /// Face ID or Touch ID, and the passcode when they do not work.
    private nonisolated static func ask(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }
}

/// Also what the list of open apps shows.
struct LockCover: View {
    @Environment(\.theme) private var theme
    let lock: AppLock

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(theme.onLamp)
                .frame(width: 84, height: 84)
                .background(theme.lamp, in: .circle)
                .padding(30)
                .background(theme.halo.opacity(0.3), in: .circle)
                .accessibilityHidden(true)
            Text(lock.isLocked ? say("Lanternkin è bloccata", "Lanternkin is locked") : "Lanternkin")
                .font(theme.title(28, relativeTo: .title))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(say("Sblocca", "Unlock")) { lock.unlock() }
                .buttonStyle(.big(.lamp))
                .opacity(lock.isLocked && !lock.isAsking ? 1 : 0)
                .disabled(!lock.isLocked || lock.isAsking)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background.ignoresSafeArea())
    }
}
