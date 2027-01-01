import AppKit
import Carbon.HIToolbox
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
        guard ClipboardHistory.privateTypes.isDisjoint(with: types) else { return }
        if let text = board.string(forType: .string) {
            model.clipboard.add(text, types: types, now: Date())
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff), let image = NSBitmapImageRep(data: data),
                  let png = types.contains(NSPasteboard.PasteboardType.png.rawValue) ? data : image.representation(using: .png, properties: [:]) {
            model.clipboard.add(image: png, named: "Image, \(image.pixelsWide) × \(image.pixelsHigh)", types: types, now: Date())
        }
    }
}

/// Control-Option-T from any app. This older Carbon call is still the public
/// way to do it without asking for Accessibility access.
@MainActor
final class Shortcut {
    private static var action: () -> Void = {}

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { Shortcut.action() }
            return noErr
        }, 1, &pressed, nil, nil)
        var key: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x7461_6e64, id: 1), GetApplicationEventTarget(), 0, &key)
    }
}

/// Runs one of the Mac's own command line tools and returns what it prints.
private func output(of tool: String, _ arguments: [String], in process: Process = Process()) -> Data {
    let out = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return Data() }
    return out.fileHandleForReading.readDataToEndOfFile()
}

/// Asks what is playing and how full the batteries are while the panel is
/// open. The rest of the time it only looks for a low battery, every 5 minutes.
@MainActor
final class PanelWatcher {
    private let model: AppModel
    private var tasks: [Task<Void, Never>] = []
    private var alerts = LowBatteryAlerts()
    private var searched: String?
    private var alertTask: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        model.music = { [weak self] in self?.send($0) }
        alertTask = keepAsking(every: 300, { Device.read(power: Self.power(), bluetooth: Data()) }) { [weak self] devices in
            guard let self, let low = alerts.check(devices).first else { return }
            model.alert("\(low.name) is down to \(low.percent ?? 0)%.", .batteries)
        }
    }

    func panelChanged(open: Bool) {
        tasks.forEach { $0.cancel() }
        if !open, model.cover == nil { searched = nil }   // try again next time
        guard open else { return }
        tasks = [
            keepAsking(every: 2, { Track.read(Self.music()) }) { [weak self, model] in
                if model.track != $0 { model.track = $0 }
                self?.findCover()
            },
            keepAsking(every: 30, {
                Device.read(power: Self.power(), bluetooth: output(of: "/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]))
            }) { [model] in
                if model.devices != $0 { model.devices = $0 }
            },
        ]
    }

    nonisolated private static func power() -> String {
        String(decoding: output(of: "/usr/bin/pmset", ["-g", "accps"]), as: UTF8.self)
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

    /// Sends out a song's title and artist, once a song. Never for a browser, where a title may be any page or video.
    private func findCover() {
        guard model.findsCovers else { searched = nil; return }
        let song = model.track.map { "\($0.title)\n\($0.artist ?? "")" }
        guard song != searched else { return }
        searched = song
        model.cover = nil
        guard let track = model.track, let player = track.player, !Self.browsers().contains(player) else { return }
        Task {
            for search in AlbumArt.searches(for: track, region: Locale.current.region?.identifier ?? "US") {
                for url in AlbumArt.covers(in: await Self.fetch(search), for: track) {
                    let image = Thumbnail.small(await Self.fetch(url))
                    guard searched == song else { return }
                    if let image { model.cover = Picture(image); return }
                }
                guard searched == song else { return }
            }
        }
    }

    private static let web = URLSession(configuration: .ephemeral)   // keeps nothing on disk

    /// Empty if it fails. MusicBrainz is often busy for a moment, so then it waits and asks again.
    private static func fetch(_ url: URL) async -> Data {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("album-art-lookup/1.0", forHTTPHeaderField: "User-Agent")
        for _ in 0..<4 {
            guard let (data, answer) = try? await web.data(for: request) else { return Data() }
            let status = (answer as? HTTPURLResponse)?.statusCode
            if status == 200 { return data }
            guard status == 503 else { return Data() }
            try? await Task.sleep(for: .seconds(2))
        }
        return Data()
    }

    private static func browsers() -> [String] {
        NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier }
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
          const client = now.localNowPlayingPlayerPath.client
          const get = key => ObjC.unwrap(now.localNowPlayingItem.nowPlayingInfo.valueForKey('kMRMediaRemoteNowPlayingInfo' + key))
          return JSON.stringify({ title: get('Title'), artist: get('Artist'), isPlaying: now.localIsPlaying,
                                  duration: get('Duration'), elapsed: get('ElapsedTime'), rate: get('PlaybackRate'),
                                  measuredAt: get('Timestamp') && get('Timestamp').getTime() / 1000,
                                  app: ObjC.unwrap(client.displayName), player: ObjC.unwrap(client.bundleIdentifier) })
        }
        """
}

/// Measures the internet connection, only when asked. Ookla's `speedtest` has the
/// nearest servers, but its licence means people install it themselves. Without
/// it Cloudflare is next, which answers from
/// its nearest city but allows just a few tests an hour, so Apple's
/// `networkQuality` steps in while Cloudflare wants a break. With Cloudflare, and each direction
/// stops after six seconds or its data limit, whichever comes first.
@MainActor
final class SpeedTester {
    nonisolated static let seconds = 6.0   // each way
    private let model: AppModel
    private var test: Task<Void, Never>?
    private var cloudflareRestsUntil = Date.distantPast

    init(model: AppModel) {
        self.model = model
        model.startSpeedTest = { [weak self] in self?.start() }
        model.stopSpeedTest = { [weak self] in self?.stop() }
    }

    private func start() {
        stop()
        test = Task {
            if await askOokla() || Task.isCancelled { return }
            if cloudflareRestsUntil < Date() {
                guard let wait = await askCloudflare() else { return }
                cloudflareRestsUntil = Date() + Double(wait)
            }
            await askApple()
        }
    }

    /// False if Ookla's tool is missing or didn't finish.
    private func askOokla() async -> Bool {
        // Where Homebrew puts it. Apps don't get the Terminal's search path.
        guard let tool = ["/opt/homebrew/bin/speedtest", "/usr/local/bin/speedtest"].first(where: FileManager.default.isExecutableFile) else { return false }
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-f", "jsonl", "--progress-update-interval=200"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        model.speedTest.phase = .delay
        guard (try? process.run()) != nil else { return false }
        await withTaskCancellationHandler {
            do {
                for try await line in out.fileHandleForReading.bytes.lines where !Task.isCancelled { model.speedTest.add(ookla: line) }
            } catch {}
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        return !Task.isCancelled && model.speedTest.phase == .done
    }

    private func askApple() async {
        guard !Task.isCancelled else { return }
        model.speedTest = SpeedRun()
        model.speedTest.phase = .both
        let process = Process()
        let answer = await withTaskCancellationHandler {
            await Task.detached { output(of: "/usr/bin/networkQuality", ["-c", "-M", "10"], in: process) }.value
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        guard !Task.isCancelled else { return }
        if let run = SpeedRun.read(answer) { model.speedTest = run } else { model.speedTest.phase = .failed }
    }

    /// Returns the seconds to wait if Cloudflare wants a break.
    private func askCloudflare() async -> Int? {
        model.speedTest = SpeedRun()
        model.speedTest.phase = .delay
        await measureDelay()
        for (phase, line, limit) in [(SpeedRun.Phase.down, \SpeedRun.down, 100_000_000), (.up, \.up, 50_000_000)] {
            guard !Task.isCancelled, model.speedTest.phase != .failed else { return nil }
            model.speedTest.phase = phase
            let traffic = Traffic(isUpload: phase == .up), began = ProcessInfo.processInfo.systemUptime
            traffic.start()
            defer { traffic.stop() }
            var time = 0.0
            while time < Self.seconds, traffic.bytes < limit, traffic.secondsToWait == nil, !Task.isCancelled {
                model.speedTest[keyPath: line].add(traffic.bytes, at: time)
                try? await Task.sleep(for: .milliseconds(200))
                time = ProcessInfo.processInfo.systemUptime - began
            }
            guard !Task.isCancelled else { return nil }
            if let wait = traffic.secondsToWait { return wait }
            model.speedTest[keyPath: line].add(traffic.bytes, at: time)
            if traffic.bytes == 0 { model.speedTest.phase = .failed; return nil }
        }
        model.speedTest.phase = .done
        return nil
    }

    private func stop() {
        test?.cancel()
        model.speedTest = SpeedRun()
    }

    /// The quickest of six empty requests. The first also opens the connection.
    private func measureDelay() async {
        let web = URLSession(configuration: Traffic.settings)
        defer { web.finishTasksAndInvalidate() }
        for i in 0..<6 {
            let began = ProcessInfo.processInfo.systemUptime
            guard let (_, answer) = try? await web.data(from: Traffic.download(bytes: 0)), !Task.isCancelled else {
                if !Task.isCancelled { model.speedTest.phase = .failed }
                return
            }
            let took = Int(((ProcessInfo.processInfo.systemUptime - began) * 1000).rounded())
            if i > 0 { model.speedTest.delay = min(took, model.speedTest.delay ?? took) }
            // Cloudflare ends this header with the airport code of its city.
            let ray = (answer as? HTTPURLResponse)?.value(forHTTPHeaderField: "cf-ray")
            model.speedTest.server = "Cloudflare" + (ray?.split(separator: "-").last.map { ", " + $0 } ?? "")
        }
    }
}

/// Keeps six connections busy in one direction and counts the bytes.
private final class Traffic: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let isUpload: Bool
    private let lock = NSLock()
    private var count = 0
    private var wait: Int?
    private var sessions: [URLSession] = []
    private static let filler = Data((0..<10_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 7) })

    init(isUpload: Bool) { self.isUpload = isUpload }

    var bytes: Int { lock.withLock { count } }
    /// Set once Cloudflare says this connection has tested too much.
    var secondsToWait: Int? { lock.withLock { wait } }

    static var settings: URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 6
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.httpAdditionalHeaders = ["User-Agent": "speed-test"]
        return settings
    }
    static func download(bytes: Int) -> URL { URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytes)")! }

    func start() {
        // A session each, or they would all share one connection.
        sessions = (0..<6).map { _ in URLSession(configuration: Self.settings, delegate: self, delegateQueue: nil) }
        sessions.forEach(next)
    }

    func stop() { sessions.forEach { $0.invalidateAndCancel() } }

    private func next(on session: URLSession) {
        if isUpload {
            var request = URLRequest(url: URL(string: "https://speed.cloudflare.com/__up")!)
            request.httpMethod = "POST"
            session.uploadTask(with: request, from: Self.filler).resume()
        } else {
            session.dataTask(with: Self.download(bytes: 10_000_000)).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if !isUpload, (dataTask.response as? HTTPURLResponse)?.statusCode == 200 { lock.withLock { count += data.count } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData sent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        lock.withLock { count += Int(sent) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error == nil, let answer = task.response as? HTTPURLResponse else { return }
        if answer.statusCode == 200 { next(on: session) }
        if answer.statusCode == 429 { lock.withLock { wait = answer.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) } ?? 3600 } }
    }
}

/// Reads the calendars set up in the Mac's own Calendar app. It asks for
/// access only when the person presses the button for it.
@MainActor
final class CalendarWatcher {
    private let model: AppModel
    private let store = EKEventStore()
    private var timer: Timer?
    /// Fires exactly when a countdown begins or an event starts.
    private var moment: Timer?
    private var alerts = EventAlerts()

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
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return NSWorkspace.shared.openSettings("Privacy_Calendars") }
        Signing.offer()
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
        model.events = model.calendarAccess == .allowed ? read(now: now) : []
        model.event = CalendarEvent.next(in: model.events, now: now)
        model.countdown = EventAlerts.countdown(in: model.events, now: now)
        for event in alerts.starting(in: model.events, now: now) { announce(event) }

        moment?.invalidate()
        if let next = EventAlerts.nextMoment(in: model.events, now: now) {
            let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            RunLoop.main.add(timer, forMode: .common)
            moment = timer
        }
    }

    private func read(now: Date) -> [CalendarEvent] {
        let today = Calendar.current.startOfDay(for: now)
        let end = Calendar.current.date(byAdding: .day, value: 2, to: today) ?? now
        var seen: Set<String> = []   // the same event can be in two calendars
        return store.events(matching: store.predicateForEvents(withStart: today, end: end, calendars: nil)).map { event in
            let color = event.calendar?.color.usingColorSpace(.sRGB)
            return CalendarEvent(
                title: event.title ?? "Untitled",
                start: event.startDate, end: event.endDate,
                isAllDay: event.isAllDay,
                declined: event.status == .canceled || event.attendees?.first { $0.isCurrentUser }?.participantStatus == .declined,
                joinURL: JoinLink.find(in: [event.url?.absoluteString, event.location, event.notes]),
                color: color.map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map(Double.init) } ?? [1, 0.6, 0])
        }.filter { seen.insert($0.id).inserted }
    }

    private func announce(_ event: CalendarEvent) {
        var banner = Banner(id: "event:" + event.id, symbol: "calendar", title: event.title,
                            detail: "Starting now, until \(event.end.formatted(date: .omitted, time: .shortened))", seconds: 25)
        if let url = event.joinURL { banner.actions = [.init("Join", isMain: true) { [model] in model.join(url) }] }
        banner.actions.insert(.init("Dismiss") {}, at: 0)
        model.show(banner)
    }
}
