import AppKit
import TaandCore
import Observation
import ServiceManagement

enum Page: String, CaseIterable {
    case copied = "Copied", shelf = "Shelf", batteries = "Batteries", speed = "Speed test", focus = "Focus timer", settings = "Settings"
    /// These two have no tab. A card or a setting opens them.
    case events = "Today and tomorrow", blocked = "Blocked while focusing"
    var symbol: String {
        switch self {
        case .copied: return "doc.on.clipboard"
        case .shelf: return "tray"
        case .batteries: return "battery.75percent"
        case .speed: return "speedometer"
        case .focus: return "timer"
        case .settings: return "gearshape"
        case .events: return "calendar"
        case .blocked: return "moon"
        }
    }
}

/// Everything the views read. The watchers write to it, nothing else does.
@MainActor @Observable
final class AppModel {
    var isOpen = false
    var page: Page = .copied
    var notchSize = CGSize(width: 180, height: 32)
    var now = Date()

    var clipboard = ClipboardHistory()
    var shelf = Shelf()
    var track: Track?
    var devices: [Device] = []
    var cover: Picture?
    var speedTest = SpeedRun()
    var findsCovers = UserDefaults.standard.object(forKey: "findsCovers") as? Bool ?? true {
        didSet { UserDefaults.standard.set(findsCovers, forKey: "findsCovers"); if !findsCovers { cover = nil } }
    }
    /// Today's and tomorrow's events, the one on the card, and the one being counted down to.
    var events: [CalendarEvent] = []
    var event: CalendarEvent?
    var countdown: CalendarEvent?
    var focus: FocusSession?
    /// Small notifications in the notch. The first one shows, the rest wait.
    private(set) var banners: [Banner] = []
    var blockList: [Blocked] = UserDefaults.standard.data(forKey: "blockList").flatMap { try? JSONDecoder().decode([Blocked].self, from: $0) } ?? Blocked.standard {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(blockList), forKey: "blockList") }
    }
    /// MacroDroid's private address for the phone.
    var phoneAddress = UserDefaults.standard.url(forKey: "phoneAddress") {
        didSet { UserDefaults.standard.set(phoneAddress, forKey: "phoneAddress") }
    }
    /// A line shown across the open panel, such as a low battery.
    var notice: String?
    private(set) var startsAtLogin = SMAppService.mainApp.status == .enabled
    var calendarAccess: CalendarAccess = .notAsked

    // View state lives here because, since the macOS 27 SDK, SwiftUI's @State
    // is a macro that ships only with full Xcode, not the Command Line Tools.
    var isDropping = false
    var justCopied: UUID?

    @ObservationIgnored var askForCalendar: () -> Void = {}
    @ObservationIgnored var startSpeedTest: () -> Void = {}
    @ObservationIgnored var stopSpeedTest: () -> Void = {}
    @ObservationIgnored var alert: (String, Page) -> Void = { _, _ in }
    @ObservationIgnored var bannerChanged: () -> Void = {}
    @ObservationIgnored var focusChanged: (Date?) -> Void = { _ in }
    @ObservationIgnored var prepareFocus: () async -> Void = {}
    @ObservationIgnored private var focusTimer: Timer?
    @ObservationIgnored private var bannerTimer: DispatchWorkItem?
    @ObservationIgnored var music: (MusicCommand) -> Void = { _ in }

    func copy(_ clip: Clip) {
        NSPasteboard.general.clearContents()
        if let image = clip.image {
            NSPasteboard.general.setData(image, forType: .png)
        } else {
            NSPasteboard.general.setString(clip.text, forType: .string)
        }
    }

    func startFocus(minutes: Int) {
        Task {
            await prepareFocus()
            begin(minutes: minutes)
        }
    }

    private func begin(minutes: Int) {
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        focusTimer?.invalidate()
        focus = FocusSession(minutes: minutes, end: end)
        // A date, not a delay, so time spent asleep counts too.
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopFocus()
                NSSound(named: "Glass")?.play()
                self?.alert("\(minutes) minutes of focus done. Time for a break.", .focus)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        focusTimer = timer
        focusChanged(end)
    }

    func stopFocus() { focusTimer?.invalidate(); focus = nil; focusChanged(nil) }

    /// Shows a small notification, or waits its turn. One with the same id is replaced.
    func show(_ banner: Banner) {
        if let i = banners.firstIndex(where: { $0.id == banner.id }) { banners[i] = banner } else { banners.append(banner) }
        if banners.first?.id == banner.id { startBannerTimer() }
    }

    /// Takes the front notification away. An action runs instead of `onDismiss`.
    func finish(_ banner: Banner, with action: (() -> Void)? = nil) {
        guard let i = banners.firstIndex(where: { $0.id == banner.id }) else { return }
        banners.remove(at: i)
        (action ?? banner.onDismiss)()
        startBannerTimer()
    }

    func dropBanners(where matches: (String) -> Bool) {
        banners.removeAll { matches($0.id) }
        startBannerTimer()
    }

    private func startBannerTimer() {
        bannerTimer?.cancel()
        bannerChanged()
        guard let banner = banners.first else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.finish(banner) } }
        bannerTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + banner.seconds, execute: work)
    }

    func airDropShelf() {
        NSApplication.shared.activate()
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: shelf.files)
    }

    func setStartsAtLogin(_ on: Bool) {
        let app = SMAppService.mainApp
        do { if on { try app.register() } else { try app.unregister() } } catch { NSLog("Start at login: \(error)") }
        if on, app.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        startsAtLogin = app.status == .enabled
    }

    func toggleBlocked(_ entry: Blocked) {
        if let i = blockList.firstIndex(where: { $0.id == entry.id }) { blockList[i].isOn.toggle() }
    }

    func addBlockedSite() {
        guard let typed = Dialog.ask("Block which site?", "It is blocked, with everything under it, while the focus timer runs.", hint: "example.com") else { return }
        guard let host = Blocked.host(in: typed) else {
            _ = Dialog.confirm("That isn't a site address", "It should look like example.com.", yes: "OK", no: nil)
            return
        }
        add(Blocked(host, hosts: [host]))
    }

    func addBlockedApp() {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.application]
        picker.prompt = "Block"
        NSApplication.shared.activate()
        guard picker.runModal() == .OK, let app = picker.url, let id = Bundle(url: app)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
        add(Blocked(app.deletingPathExtension().lastPathComponent, apps: [id]))
    }

    private func add(_ entry: Blocked) {
        blockList.removeAll { $0.id == entry.id }
        blockList.insert(entry, at: 0)
    }

    func restoreBlockList() {
        if Dialog.confirm("Put the first list back?", "This removes the sites and apps you added.", yes: "Put back") { blockList = Blocked.standard }
    }

    func askForPhone() {
        guard let typed = Dialog.ask("Block on your Android phone too", "Paste the address of your MacroDroid webhook. The README has the steps. Anyone with this address can start or stop the block, so keep it private. Leave it empty to turn this off.",
                                     value: phoneAddress?.absoluteString ?? "", hint: "https://trigger.macrodroid.com/…/taand") else { return }
        phoneAddress = PhoneSignal.address(in: typed)
        if phoneAddress == nil, !typed.isEmpty {
            _ = Dialog.confirm("That isn't a MacroDroid address", "It should look like https://trigger.macrodroid.com/your-id/taand.", yes: "OK", no: nil)
        }
    }

    func join(_ url: URL) { NSWorkspace.shared.open(url) }
}

struct Banner: Identifiable {
    struct Action {
        let name: String, isMain: Bool, run: () -> Void
        init(_ name: String, isMain: Bool = false, action: @escaping () -> Void) { self.name = name; self.isMain = isMain; run = action }
    }
    let id: String
    let symbol: String
    let title: String
    let detail: String
    var seconds: Double
    var actions: [Action] = []
    /// Runs when it is closed or its time is up, without an action.
    var onDismiss: () -> Void = {}
}

struct FocusSession { let minutes: Int; let end: Date }

enum CalendarAccess { case notAsked, allowed, refused }
