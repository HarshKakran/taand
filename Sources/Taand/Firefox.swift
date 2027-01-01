import AppKit
import TaandCore

// Firefox doesn't let other apps read its tabs, so a small add-on does it. The
// add-on may only talk to a program Firefox starts itself, so Firefox starts a
// second copy of Taand, which passes the messages on through a local socket:
//
//   add-on  <->  Taand as helper (FirefoxRelay)  <->  Taand (FirefoxLink)

enum FirefoxSocket {
    static let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Taand/firefox.sock").path

    /// Opens the socket and hands its address to `use`, which is `bind` or `connect`.
    static func open(_ use: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32? {
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard socket >= 0, path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if result == 0 { return socket }
        close(socket)
        return nil
    }
}

/// The app's end. It knows the page open in Firefox, and only while asked to watch.
@MainActor
final class FirefoxLink {
    static let browser = "org.mozilla.firefox"
    nonisolated static let addOn = "focus@taand.local"

    private(set) var page: FirefoxMessage.Page?
    private var helpers: [FileHandle] = []
    private var unread = Data()
    private var isWatching = false
    private var door: DispatchSourceRead?

    init() {
        signal(SIGPIPE, SIG_IGN)   // Firefox may quit while being written to
        Self.register(always: false)
        // Only this account can enter the folder, so only it can reach the socket.
        try? FileManager.default.createDirectory(atPath: (FirefoxSocket.path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(FirefoxSocket.path)
        guard let socket = FirefoxSocket.open(Darwin.bind), listen(socket, 4) == 0 else { return }
        let door = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .main)
        door.setEventHandler { [weak self] in
            let helper = accept(socket, nil, nil)
            if helper >= 0 { MainActor.assumeIsolated { self?.greet(FileHandle(fileDescriptor: helper, closeOnDealloc: true)) } }
        }
        door.resume()
        self.door = door
    }

    private func greet(_ helper: FileHandle) {
        helpers.append(helper)
        helper.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }   // Firefox has quit
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(data, from: handle) } }
        }
        if isWatching { send(.init(watch: true)) }
    }

    private func receive(_ data: Data, from helper: FileHandle) {
        if data.isEmpty {
            helpers.removeAll { $0 === helper }
            (page, unread) = (nil, Data())
            return
        }
        unread += data
        if let last = FirefoxMessage.unpack(FirefoxMessage.Page.self, from: &unread).last, isWatching { page = last }
    }

    func watch(_ on: Bool) { isWatching = on; page = nil; send(.init(watch: on)) }

    func open(_ url: URL, in tab: Int) {
        page = nil   // until Firefox says what is there now
        send(.init(tab: tab, url: url.absoluteString))
    }

    private func send(_ order: FirefoxMessage.Order) { helpers.forEach { try? $0.write(contentsOf: FirefoxMessage.pack(order)) } }

    /// Tells Firefox which program the add-on may talk to. Firefox wants the
    /// full path, so it is written again if Taand has moved.
    static func register(always: Bool) {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Mozilla/NativeMessagingHosts/local.taand.app.json")
        guard let program = Bundle.main.executablePath, always || FileManager.default.fileExists(atPath: file.path) else { return }
        let about: [String: Any] = ["name": "local.taand.app", "description": "Lets Taand block pages in Firefox during focus",
                                    "path": program, "type": "stdio", "allowed_extensions": [addOn]]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: about, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: file)
    }

    static var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) != nil }

    /// Opens the signed add-on in Firefox, which asks before adding it.
    static func setUp() {
        register(always: true)
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) else { return }
        if let signed = Bundle.main.url(forResource: "taand-firefox", withExtension: "xpi") {
            NSWorkspace.shared.open([signed], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else if Dialog.confirm("The Firefox add-on isn't signed yet",
                                 "Firefox only keeps add-ons that Mozilla has signed, which is free. The README explains how.\n\nUntil then you can try it: open about:debugging in Firefox, choose This Firefox, then Load Temporary Add-on, and pick manifest.json from the folder. It is gone when Firefox quits.",
                                 yes: "Show the folder"), let folder = Bundle.main.url(forResource: "firefox", withExtension: nil) {
            NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("manifest.json")])
        }
    }
}

/// The helper's end: started by Firefox, it copies messages both ways.
enum FirefoxRelay {
    /// Firefox starts its helpers with the add-on's name as an argument.
    static var isWanted: Bool { CommandLine.arguments.dropFirst().contains(FirefoxLink.addOn) }

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let link = Link()
        Thread.detachNewThread {
            while true {
                let data = FileHandle.standardInput.availableData
                if data.isEmpty { exit(0) }   // Firefox has quit or dropped the add-on
                link.write(data)
            }
        }
        while true {
            if let socket = FirefoxSocket.open(Darwin.connect) {
                let taand = FileHandle(fileDescriptor: socket, closeOnDealloc: true)
                link.set(taand)
                while case let data = taand.availableData, !data.isEmpty { FileHandle.standardOutput.write(data) }
                link.set(nil)
                // Taand has quit, so the add-on should stop reporting pages.
                FileHandle.standardOutput.write(FirefoxMessage.pack(FirefoxMessage.Order(watch: false)))
            }
            sleep(3)
        }
    }

    private final class Link: @unchecked Sendable {
        private let lock = NSLock()
        private var taand: FileHandle?
        func set(_ handle: FileHandle?) { lock.withLock { taand = handle } }
        func write(_ data: Data) { lock.withLock { try? taand?.write(contentsOf: data) } }
    }
}
