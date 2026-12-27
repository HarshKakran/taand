import AppKit
import TaandCore
import Observation

enum Page: String, CaseIterable {
    case copied = "Copied", shelf = "Shelf", reopen = "Reopen"
    var symbol: String {
        switch self {
        case .copied: return "doc.on.clipboard"
        case .shelf: return "tray"
        case .reopen: return "arrow.uturn.backward"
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
    var quits = QuitHistory()
    var track: Track?
    var meeting: Meeting?
    var calendarAccess: CalendarAccess = .notAsked

    /// The meeting to show on the closed notch, if one is close.
    var soonMeeting: Meeting? {
        guard let m = meeting, m.isSoon(now: now) else { return nil }
        return m
    }
    var isLive: Bool { track?.isPlaying == true || soonMeeting != nil || !shelf.files.isEmpty }

    @ObservationIgnored var askForCalendar: () -> Void = {}

    func copy(_ clip: Clip) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clip.text, forType: .string)
    }

    func reopen(_ quit: QuitApp) {
        NSWorkspace.shared.openApplication(at: quit.location, configuration: NSWorkspace.OpenConfiguration())
    }

    func join(_ url: URL) { NSWorkspace.shared.open(url) }
}

enum CalendarAccess { case notAsked, allowed, refused }
