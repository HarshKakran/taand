import AppKit

if FirefoxRelay.isWanted { FirefoxRelay.run() }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = NotchController()
    app.delegate = controller   // held weakly by AppKit, and run() never returns
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(controller) { app.run() }
}
