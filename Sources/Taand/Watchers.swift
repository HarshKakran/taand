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

/// Remembers apps with a Dock icon as they quit.
@MainActor
final class QuitWatcher {
    private let model: AppModel
    private var regular: Set<pid_t> = []

    init(model: AppModel) {
        self.model = model
        for app in NSWorkspace.shared.runningApplications { note(app) }
        let center = NSWorkspace.shared.notificationCenter
        // Activation catches apps that only become regular ones after launch.
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notice in
                guard let app = Self.app(in: notice) else { return }
                MainActor.assumeIsolated { self?.note(app) }
            }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notice in
            guard let app = Self.app(in: notice) else { return }
            MainActor.assumeIsolated { self?.ended(app) }
        }
    }

    nonisolated private static func app(in notice: Notification) -> NSRunningApplication? {
        notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }

    private func note(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular else { return }
        regular.insert(app.processIdentifier)
        if let id = app.bundleIdentifier { model.quits.launched(id) }
    }

    private func ended(_ app: NSRunningApplication) {
        guard regular.remove(app.processIdentifier) != nil,
              let id = app.bundleIdentifier, let url = app.bundleURL else { return }
        model.quits.quit(QuitApp(bundleID: id, name: app.localizedName ?? id, location: url, quitAt: Date()))
    }
}

/// Apple Music and Spotify each announce track changes to every app. This
/// needs no permission and no private framework, but it knows nothing about
/// music in a browser, or a song that started before Taand did.
@MainActor
final class MusicWatcher {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] notice in
                let track = Track(notice: notice.userInfo ?? [:])
                MainActor.assumeIsolated { self?.model.track = track }
            }
        }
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
