import AppKit
import TaandCore
import Observation

enum Page: String, CaseIterable {
    case copied = "Copied", shelf = "Shelf"
    var symbol: String {
        switch self {
        case .copied: return "doc.on.clipboard"
        case .shelf: return "tray"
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
    var meeting: Meeting?
    var calendarAccess: CalendarAccess = .notAsked

    // View state lives here because, since the macOS 27 SDK, SwiftUI's @State
    // is a macro that ships only with full Xcode, not the Command Line Tools.
    var isDropping = false
    var justCopied: UUID?

    @ObservationIgnored var askForCalendar: () -> Void = {}

    func copy(_ clip: Clip) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clip.text, forType: .string)
    }

    func join(_ url: URL) { NSWorkspace.shared.open(url) }
}

enum CalendarAccess { case notAsked, allowed, refused }
