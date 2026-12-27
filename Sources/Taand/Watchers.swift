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

/// Runs one of the Mac's own command line tools and returns what it prints.
private func output(of tool: String, _ arguments: [String]) -> Data {
    let process = Process(), out = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return Data() }
    return out.fileHandleForReading.readDataToEndOfFile()
}

/// Asks what is playing and how full the batteries are. Only while the panel
/// is open, so it costs nothing the rest of the time.
@MainActor
final class PanelWatcher {
    private let model: AppModel
    private var tasks: [Task<Void, Never>] = []

    init(model: AppModel) {
        self.model = model
        model.music = { [weak self] in self?.send($0) }
    }

    func panelChanged(open: Bool) {
        tasks.forEach { $0.cancel() }
        guard open else { return }
        tasks = [
            keepAsking(every: 2, { Track.read(Self.music()) }) { [model] in
                if model.track != $0 { model.track = $0 }
            },
            keepAsking(every: 30, {
                Device.read(power: String(decoding: output(of: "/usr/bin/pmset", ["-g", "accps"]), as: UTF8.self),
                            bluetooth: output(of: "/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]))
            }) { [model] in
                if model.devices != $0 { model.devices = $0 }
            },
        ]
    }

    private func keepAsking<T: Sendable>(every seconds: Double, _ ask: @escaping @Sendable () -> T, then use: @escaping @MainActor (T) -> Void) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                let answer = await Task.detached { ask() }.value
                if !Task.isCancelled { use(answer) }
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }

    private func send(_ command: MusicCommand) {
        // Show the change at once. The next look corrects it if it didn't take.
        if command == .playPause { model.track?.isPlaying.toggle() }
        Task {
            _ = await Task.detached { Self.music(command) }.value
            if model.isOpen { panelChanged(open: true) }
        }
    }

    /// Sends a command if given one, or else prints what is playing.
    ///
    /// macOS keeps both in a private framework that answers only Apple's own
    /// programs, so they go through Apple's `osascript`. An update to macOS
    /// could close that door, and then the panel simply shows no music.
    nonisolated private static func music(_ command: MusicCommand? = nil) -> Data {
        output(of: "/usr/bin/osascript", ["-l", "JavaScript", "-e", script] + (command.map { ["\($0.rawValue)"] } ?? []))
    }

    nonisolated private static let script = """
        function run(argv) {
          ObjC.import('Foundation')
          $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load
          if (argv.length) {
            ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']])
            $.MRMediaRemoteSendCommand(Number(argv[0]), $())
            // It is sent in the background, so don't quit before it has left.
            $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.3))
            return
          }
          const now = $.NSClassFromString('MRNowPlayingRequest')
          const get = key => ObjC.unwrap(now.localNowPlayingItem.nowPlayingInfo.valueForKey('kMRMediaRemoteNowPlayingInfo' + key))
          return JSON.stringify({ title: get('Title'), artist: get('Artist'), isPlaying: now.localIsPlaying,
                                  app: ObjC.unwrap(now.localNowPlayingPlayerPath.client.displayName) })
        }
        """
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
