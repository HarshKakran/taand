import AppKit
import TaandCore
import Observation
import ServiceManagement

enum Page: String, CaseIterable {
    case copied = "Copied", shelf = "Shelf", batteries = "Batteries", speed = "Speed test", focus = "Focus timer", settings = "Settings"
    var symbol: String {
        switch self {
        case .copied: return "doc.on.clipboard"
        case .shelf: return "tray"
        case .batteries: return "battery.75percent"
        case .speed: return "speedometer"
        case .focus: return "timer"
        case .settings: return "gearshape"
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
    var speedTest: SpeedTest = .notRun
    var findsCovers = UserDefaults.standard.object(forKey: "findsCovers") as? Bool ?? true {
        didSet { UserDefaults.standard.set(findsCovers, forKey: "findsCovers"); if !findsCovers { cover = nil } }
    }
    var meeting: Meeting?
    var focus: FocusSession?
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
    @ObservationIgnored private var focusTimer: Timer?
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
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        focusTimer?.invalidate()
        focus = FocusSession(minutes: minutes, end: end)
        // A date, not a delay, so time spent asleep counts too.
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.focus = nil
                NSSound(named: "Glass")?.play()
                self?.alert("\(minutes) minutes of focus done. Time for a break.", .focus)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        focusTimer = timer
    }

    func stopFocus() { focusTimer?.invalidate(); focus = nil }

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

    func join(_ url: URL) { NSWorkspace.shared.open(url) }
}

enum SpeedTest { case notRun, running(since: Date), done(Speed), failed }

struct FocusSession { let minutes: Int; let end: Date }

enum CalendarAccess { case notAsked, allowed, refused }
