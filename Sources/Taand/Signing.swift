import AppKit

/// macOS ties permissions to an app's signature. Without a certificate every
/// update looks like a new app, so it asks again. This offers to make one.
@MainActor
enum Signing {
    /// False for a build without a certificate.
    static let isLasting: Bool = {
        var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return false }
        return ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any])?.isEmpty == false
    }()

    /// Asks before macOS does, at most once each time Taand runs.
    private static var hasOffered = false
    static func offer() {
        guard !isLasting, !hasOffered, !UserDefaults.standard.bool(forKey: "noCertificate") else { return }
        hasOffered = true
        explain(mayRefuse: true)
    }

    static func explain(mayRefuse: Bool) {
        let alert = NSAlert()
        alert.messageText = "Have macOS remember Taand's permissions?"
        alert.informativeText = """
            macOS is about to ask about a permission. Without a signing certificate it asks again after every Taand update. Taand can make a free one now.

            It stays in this Mac's keychain, and you can delete it there. A program that got hold of its key could pose as Taand, and use its permissions.

            macOS will ask for your login password so Taand can be signed. Choose Always Allow. Taand then restarts. If your employer manages this Mac, check that this is allowed.
            """
        alert.addButton(withTitle: "Make certificate")
        alert.addButton(withTitle: "Not now")
        if mayRefuse { alert.addButton(withTitle: "Don't ask again") }
        NSApplication.shared.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: signAndRestart()
        case .alertThirdButtonReturn: UserDefaults.standard.set(true, forKey: "noCertificate")
        default: break
        }
    }

    private static func signAndRestart() {
        let app = Bundle.main.bundlePath
        guard let script = Bundle.main.path(forResource: "certificate", ofType: "sh"),
              run("/bin/sh", [script]), run("/usr/bin/codesign", ["--force", "--sign", "Taand Local Signing", app]) else {
            _ = Dialog.confirm("That didn't work", "Taand carries on as before. macOS may ask about permissions again after an update.", yes: "OK", no: nil)
            return
        }
        let again = Process()
        again.executableURL = URL(fileURLWithPath: "/bin/sh")
        again.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$0\"", app, String(getpid())]
        try? again.run()
        NSApplication.shared.terminate(nil)
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

/// Plain macOS dialogs, for the few things the notch is too small for.
@MainActor
enum Dialog {
    static func confirm(_ title: String, _ text: String, yes: String, no: String? = "Cancel") -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: yes)
        if let no { alert.addButton(withTitle: no) }
        NSApplication.shared.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Nil when cancelled.
    static func ask(_ title: String, _ text: String, value: String = "", hint: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = value
        field.placeholderString = hint
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApplication.shared.activate()
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
