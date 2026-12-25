@preconcurrency import AVFoundation
import PorchlightKit
import SwiftUI

/// Reads one code with the camera. The permission is asked only here.
struct ScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    let name: String
    let close: () -> Void
    let found: (Scanned) -> Void

    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var problem: PairingProblem?
    @State private var isWorking = false

    var body: some View {
        ModalPage(title: say("Inquadra il codice", "Scan the code"), close: close) {
            if let problem {
                ProblemCard(text: problem.explanation) { self.problem = nil }
            } else if access == .denied || access == .restricted {
                Text(say(
                    "Porchlight non può usare la fotocamera. Il permesso si cambia in Impostazioni.",
                    "Porchlight cannot use the camera. You can change this in Settings."
                ))
                Button(say("Apri Impostazioni", "Open Settings")) { openSettings() }.buttonStyle(.big())
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 30).fill(.black)
                    if access == .authorized, !isWorking { CameraView { read($0) } }
                    if isWorking { ProgressView().controlSize(.large).tint(.white) }
                    RoundedRectangle(cornerRadius: 22)
                        .strokeBorder(theme.lamp, lineWidth: 4)
                        .padding(44)
                }
                .clipShape(.rect(cornerRadius: 30))
                .aspectRatio(1, contentMode: .fit)
                .accessibilityElement()
                .accessibilityLabel(say(
                    "Fotocamera. Punta il telefono verso lo schermo dell'altro.",
                    "Camera. Point the phone at the other screen."
                ))
                Text(say("Tieni l'altro schermo dentro il riquadro.", "Keep the other screen inside the frame."))
                    .foregroundStyle(theme.soft)
                #if DEBUG
                PastedCode { read($0) }
                #endif
            }
        } footer: {}
        .task {
            guard access == .notDetermined else { return }
            _ = await AVCaptureDevice.requestAccess(for: .video)
            access = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    private func read(_ text: String) {
        guard !isWorking, problem == nil else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do throws(PairingProblem) {
                found(try await model.scan(text, myName: name))
            } catch {
                problem = error
            }
        }
    }
}

#if DEBUG
/// The simulator has no camera.
private struct PastedCode: View {
    @Environment(\.theme) private var theme
    let read: (String) -> Void
    @State private var text = ""

    var body: some View {
        TextField(say("Solo per le prove: incolla il codice", "Only for tests: paste the code"), text: $text)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(14)
            .background(theme.fill, in: .rect(cornerRadius: 14))
            .onSubmit { read(text) }
            .accessibilityIdentifier("pastedCode")
    }
}
#endif

private struct CameraView: UIViewRepresentable {
    let found: (String) -> Void

    func makeUIView(context: Context) -> Preview { Preview(found: found) }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: ()) { view.stop() }

    final class Preview: UIView, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        private let session = AVCaptureSession()
        /// Starting the camera blocks: never on the main queue.
        private let queue = DispatchQueue(label: "camera")
        private let found: (String) -> Void

        init(found: @escaping (String) -> Void) {
            self.found = found
            super.init(frame: .zero)
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let preview = layer as! AVCaptureVideoPreviewLayer
            preview.session = session
            preview.videoGravity = .resizeAspectFill
            queue.async { [session] in session.startRunning() }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not used") }

        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
        ) {
            guard let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            found(text)
        }
    }
}
