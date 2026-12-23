import AppKit

// A disposable AppKit app with a visible result and a machine-checkable pixel.
// No activation, files, network requests, or access to other apps.
final class Fixture: NSObject, NSApplicationDelegate {
    let window = NSWindow(
        contentRect: NSRect(x: 40, y: 40, width: 440, height: 270),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    let label = NSTextField(labelWithString: "Waiting")
    let field = NSTextField()
    let marker = NSView(frame: NSRect(x: 390, y: 20, width: 30, height: 30))

    func applicationDidFinishLaunching(_ note: Notification) {
        window.title = "MoreScreens Fixture"
        let button = NSButton(title: "Apply", target: self, action: #selector(apply))
        button.frame = NSRect(x: 30, y: 64, width: 150, height: 40)
        field.frame = NSRect(x: 30, y: 125, width: 370, height: 30)
        label.frame = NSRect(x: 30, y: 180, width: 375, height: 35)
        let secure = NSSecureTextField(frame: NSRect(x: 200, y: 70, width: 175, height: 28))
        secure.stringValue = "Fixture"
        marker.wantsLayer = true
        marker.layer?.backgroundColor = NSColor.red.cgColor
        for view in [button, field, label, secure, marker] { window.contentView?.addSubview(view) }
        window.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { NSApp.terminate(nil) }
    }

    @objc func apply() {
        label.stringValue = "Received " + field.stringValue
        window.title = label.stringValue
        marker.layer?.backgroundColor = NSColor.green.cgColor
    }
}

let app = NSApplication.shared
let fixture = Fixture()
app.setActivationPolicy(.regular)
app.delegate = fixture
app.run()
