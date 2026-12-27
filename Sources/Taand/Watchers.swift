import AppKit
import EventKit
import TaandCore

/// macOS sends no notice when something is copied, so this compares a counter
/// and reads the clipboard only when the counter has moved.
@MainActor
final class ClipboardWatcher {
    private let model: AppModel
    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?

    init(model: AppModel) {
        self.model = model
        let timer = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func look() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        let types = (board.types ?? []).map(\.rawValue)
        // Check the markers before reading, so a password is never even read.
        guard ClipboardHistory.privateTypes.isDisjoint(with: types),
              let text = board.string(forType: .string) else { return }
        model.clipboard.add(text, types: types, now: Date())
    }
}

/// Asks macOS what is playing, in any app or browser. Only while the panel is
/// open, so it costs nothing the rest of the time.
///
/// macOS keeps this in a private framework that answers only Apple's own
/// programs, so the question goes through Apple's `osascript`. An update to
/// macOS could close that door, and then the panel simply shows no music.
@MainActor
final class MusicWatcher {
    private let model: AppModel
    private var asking: Task<Void, Never>?

    init(model: AppModel) { self.model = model }

    func panelChanged(open: Bool) {
        asking?.cancel()
        guard open else { return }
        asking = Task { [model] in
            while !Task.isCancelled {
                let track = await Task.detached { Self.ask() }.value
                if !Task.isCancelled, model.track != track { model.track = track }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    nonisolated private static let script = """
        ObjC.import('Foundation')
        $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load
        const now = $.NSClassFromString('MRNowPlayingRequest')
        const get = key => ObjC.unwrap(now.localNowPlayingItem.nowPlayingInfo.valueForKey('kMRMediaRemoteNowPlayingInfo' + key))
        JSON.stringify({ title: get('Title'), artist: get('Artist'), isPlaying: now.localIsPlaying,
                         app: ObjC.unwrap(now.localNowPlayingPlayerPath.client.displayName) })
        """

    nonisolated private static func ask() -> Track? {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        return Track.read(out.fileHandleForReading.readDataToEndOfFile())
    }
}

/// Reads the calendars set up in the Mac's own Calendar app. It asks for
/// access only when the person presses the button for it.
@MainActor
final class CalendarWatcher {
    private let model: AppModel
    private let store = EKEventStore()
    private var timer: Timer?

    init(model: AppModel) {
        self.model = model
        model.askForCalendar = { [weak self] in self?.ask() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    private func ask() {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        Task { @MainActor in
            _ = try? await store.requestFullAccessToEvents()
            refresh()
        }
    }

    func refresh() {
        let now = Date()
        model.now = now
        model.clipboard.expire(now: now)
        model.shelf.prune { FileManager.default.fileExists(atPath: $0.path) }

        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: model.calendarAccess = .allowed
        case .notDetermined: model.calendarAccess = .notAsked
        default: model.calendarAccess = .refused
        }
        guard model.calendarAccess == .allowed else { model.meeting = nil; return }

        let span = store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: now.addingTimeInterval(12 * 3600), calendars: nil)
        let meetings = store.events(matching: span).map { event in
            Meeting(
                title: event.title ?? "Untitled",
                start: event.startDate, end: event.endDate,
                isAllDay: event.isAllDay,
                declined: event.attendees?.first { $0.isCurrentUser }?.participantStatus == .declined,
                joinURL: JoinLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
        }
        model.meeting = Meeting.next(in: meetings, now: now)
    }
}
