// Shows, on the screen of this Mac, the code that registers the first phone on a server.
// Usage: swift show.swift <root@server> <https://public-name-of-the-server>
//
// The code works once and for one hour. It is a key to the server: it stays in
// memory, is never printed, and goes away with the window.
import AppKit
import CoreImage.CIFilterBuiltins

guard CommandLine.arguments.count == 3, let server = URL(string: CommandLine.arguments[2]), server.scheme == "https", server.host != nil,
      !CommandLine.arguments[1].hasPrefix("-") else {
    print("Usage: swift show.swift <root@server> <https://public-name-of-the-server>")
    exit(2)
}

let ssh = Process()
let output = Pipe()
ssh.executableURL = URL(filePath: "/usr/bin/ssh")
ssh.arguments = [
    CommandLine.arguments[1],
    "runuser -u porchlight -- env DATABASE=/var/lib/porchlight/server.db /opt/porchlight/server invite",
]
ssh.standardOutput = output
try ssh.run()
let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
ssh.waitUntilExit()
let invite = String(text.prefix(64))
guard ssh.terminationStatus == 0, invite.count == 64, invite.allSatisfy(\.isHexDigit) else {
    print("The server did not give a code.")
    exit(1)
}

let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
let address = server.absoluteString.hasSuffix("/") ? String(server.absoluteString.dropLast()) : server.absoluteString
let filter = CIFilter.qrCodeGenerator()
filter.message = Data("porchlight:first?v=1&s=\(address.addingPercentEncoding(withAllowedCharacters: plain)!)&i=\(invite)".utf8)
filter.correctionLevel = "M"
let code = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
let picture = NSImage(cgImage: CIContext().createCGImage(code, from: code.extent)!, size: code.extent.size)

final class Closing: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let margin: CGFloat = 40
let window = NSWindow(
    contentRect: CGRect(x: 0, y: 0, width: picture.size.width + margin * 2, height: picture.size.height + margin * 2),
    styleMask: [.titled, .closable], backing: .buffered, defer: false
)
let closing = Closing()
window.delegate = closing
window.isReleasedWhenClosed = false
window.title = "Porchlight: scan with the first phone"
window.backgroundColor = .white
let view = NSImageView(image: picture)
view.frame = CGRect(x: margin, y: margin, width: picture.size.width, height: picture.size.height)
view.setAccessibilityLabel("Code for the first phone")
window.contentView!.addSubview(view)
window.center()
window.makeKeyAndOrderFront(nil)
app.activate()
// The code is worth nothing after an hour.
Timer.scheduledTimer(withTimeInterval: 3_600, repeats: false) { _ in NSApp.terminate(nil) }
app.run()
