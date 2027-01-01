import Foundation

/// Anything in the calendar: a meeting, an errand, or a whole day off.
public struct CalendarEvent: Equatable, Identifiable {
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let declined: Bool
    public let joinURL: URL?
    /// The calendar's colour: red, green and blue from 0 to 1.
    public let color: [Double]
    public var id: String { "\(title)|\(start.timeIntervalSince1970)|\(end.timeIntervalSince1970)" }

    public init(title: String, start: Date, end: Date, isAllDay: Bool = false, declined: Bool = false,
                joinURL: URL? = nil, color: [Double] = [1, 0.6, 0]) {
        self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
        self.declined = declined; self.joinURL = joinURL; self.color = color
    }

    public var alerts: Bool { !isAllDay && !declined }

    /// The event worth showing: the soonest one today, or one that began in the
    /// last ten minutes, since that is the one you are late for. Then come
    /// today's all-day events, and after those whatever is next.
    public static func next(in all: [CalendarEvent], now: Date, calendar: Calendar = .current) -> CalendarEvent? {
        let open = all.filter { !$0.declined && $0.end > now }.sorted { $0.start < $1.start }
        return open.first { !$0.isAllDay && $0.start > now.addingTimeInterval(-600) && calendar.isDate(max($0.start, now), inSameDayAs: now) }
            ?? open.first { $0.isAllDay && $0.start <= now }
            ?? open.first { $0.start > now }
    }

    /// Today's or tomorrow's events that aren't over, all-day ones first.
    public static func list(from all: [CalendarEvent], tomorrow: Bool, now: Date, calendar: Calendar = .current) -> [CalendarEvent] {
        let midnight = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: tomorrow ? 1 : 0, to: midnight),
              let to = calendar.date(byAdding: .day, value: 1, to: from) else { return [] }
        return all.filter { !$0.declined && $0.end > max(now, from) && $0.start < to && (!tomorrow || $0.isAllDay || $0.start >= from) }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
    }

    public func countdown(now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// Decides when the notch counts down to an event, and when it says one is starting.
public struct EventAlerts {
    public static let lead: TimeInterval = 300
    private var announced: Set<String> = []
    public init() {}

    /// The event to count down to: the soonest that starts within five minutes.
    public static func countdown(in all: [CalendarEvent], now: Date) -> CalendarEvent? {
        all.filter { $0.alerts && $0.start > now && $0.start <= now.addingTimeInterval(lead) }.min { $0.start < $1.start }
    }

    /// Events that have just begun, each given once. A minute's grace covers a
    /// late timer. After longer, such as the Mac sleeping, it would be old news.
    public mutating func starting(in all: [CalendarEvent], now: Date) -> [CalendarEvent] {
        let fresh = all.filter { $0.alerts && $0.start <= now && $0.start > now.addingTimeInterval(-60) && !announced.contains($0.id) }
        announced.formUnion(fresh.map(\.id))
        return fresh
    }

    /// When to look again, so neither alert waits for the next routine look.
    public static func nextMoment(in all: [CalendarEvent], now: Date) -> Date? {
        all.filter(\.alerts).flatMap { [$0.start.addingTimeInterval(-lead), $0.start] }.filter { $0 > now }.min()
    }
}

/// Finds a video call link in an event's text. The host is compared as a host,
/// so "zoom.us.example.com" and "notzoom.us" don't pass as Zoom.
public enum JoinLink {
    static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com"]
    private static let pattern = try! NSRegularExpression(pattern: #"https://[^\s<>"'\\)\]]+"#, options: .caseInsensitive)

    public static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text) else { continue }
                let raw = text[r].trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
                guard let url = URL(string: raw), url.user == nil, url.path.count > 1,
                      let host = url.host?.lowercased(),
                      hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { continue }
                return url
            }
        }
        return nil
    }
}

public struct Track: Equatable, Decodable {
    public let title: String
    public let artist: String?
    public let app: String?
    /// The player's bundle identifier.
    public var player: String? = nil
    public var duration: Double? = nil
    /// How far in it was at `measuredAt`, in seconds since 1970.
    public var elapsed: Double? = nil
    public var measuredAt: Double? = nil
    public var rate: Double? = nil
    public var isPlaying: Bool

    /// Seconds into the song. macOS reports it only now and then, so this
    /// counts on from the last report.
    public func position(now: Date) -> Double? {
        guard let elapsed, let duration, duration > 0 else { return nil }
        let since = isPlaying ? now.timeIntervalSince1970 - (measuredAt ?? now.timeIntervalSince1970) : 0
        return min(max(0, elapsed + since * (rate ?? 1)), duration)
    }

    /// Reads one line from the now-playing script. Nil when nothing is on.
    public static func read(_ json: Data) -> Track? {
        guard let t = try? JSONDecoder().decode(Track.self, from: json), !t.title.isEmpty else { return nil }
        return t
    }
}

/// The numbers macOS uses for each playback command.
public enum MusicCommand: Int { case playPause = 2, next = 4, previous = 5 }

/// This Mac or a connected Bluetooth device. `percent` is nil when the device
/// doesn't tell macOS its battery level.
public struct Device: Equatable, Identifiable {
    public let name: String
    public let kind: String
    public let percent: Int?
    public let isCharging: Bool
    public var id: String { name }
    public var isLow: Bool { !isCharging && (percent ?? 100) <= 20 }

    private static let line = try! NSRegularExpression(pattern: #"^ -(.+) \(id=\d+\)\s+(\d+)%; ([^;]+)"#, options: .anchorsMatchLines)

    /// `power` is what `pmset -g accps` prints, which has every battery level.
    /// `bluetooth` is `system_profiler SPBluetoothDataType -json`, which adds
    /// what kind each device is, and those that give no level.
    public static func read(power: String, bluetooth: Data) -> [Device] {
        let root = (try? JSONSerialization.jsonObject(with: bluetooth)) as? [String: Any]
        let info = (root?["SPBluetoothDataType"] as? [[String: Any]])?.first
        var kinds: [String: String] = [:]
        for entry in info?["device_connected"] as? [[String: [String: Any]]] ?? [] {
            for (name, about) in entry { kinds[name] = about["device_minorType"] as? String ?? "" }
        }
        var devices = line.matches(in: power, range: NSRange(power.startIndex..., in: power)).map { m in
            let part = (1...3).map { i in Range(m.range(at: i), in: power).map { String(power[$0]) } ?? "" }
            let isMac = part[0].hasPrefix("InternalBattery")
            return Device(name: isMac ? "This Mac" : part[0], kind: isMac ? "Mac" : kinds[part[0]] ?? "",
                          percent: Int(part[1]), isCharging: !part[2].hasPrefix("discharging"))
        }
        for (name, kind) in kinds.sorted(by: { $0.key < $1.key }) where !devices.contains(where: { $0.name == name }) {
            devices.append(Device(name: name, kind: kind, percent: nil, isCharging: false))
        }
        return devices
    }
}

/// Picks the connected devices to warn about, once each time they run low.
public struct LowBatteryAlerts {
    private var warned: Set<String> = []
    public init() {}

    /// macOS already warns about the Mac's own battery, so that one is skipped.
    public mutating func check(_ devices: [Device]) -> [Device] {
        for d in devices where d.isCharging || (d.percent ?? 0) > 25 { warned.remove(d.name) }
        return devices.filter { $0.kind != "Mac" && $0.isLow && warned.insert($0.name).inserted }
    }
}

/// Finds a song's cover in public music catalogues.
public enum AlbumArt {
    /// Where to look, in order: Apple's store for the Mac's region, its US store,
    /// then MusicBrainz, which has fewer songs but isn't tied to a shop.
    public static func searches(for track: Track, region: String) -> [URL] {
        guard let artist = track.artist, !artist.isEmpty else { return [] }
        let title = plain(track.title)
        let stores = region == "US" ? ["US"] : [region, "US"]
        let quoted = [title, artist].map { $0.filter { $0 != "\"" && $0 != "\\" } }
        return stores.compactMap {
            url("https://itunes.apple.com/search", ["term": "\(artist) \(title)", "entity": "song", "limit": "10", "country": $0])
        } + [url("https://musicbrainz.org/ws/2/recording",
                 ["query": "recording:\"\(quoted[0])\" AND artist:\"\(quoted[1])\"", "fmt": "json", "limit": "5"])].compactMap { $0 }
    }

    /// Covers to try, from results that have both the same song and artist.
    /// No cover is better than a wrong one.
    public static func covers(in answer: Data, for track: Track) -> [URL] {
        struct Answer: Decodable { let results: [Song]?; let recordings: [Recording]? }
        struct Song: Decodable { let trackName: String?; let artistName: String?; let artworkUrl100: String? }
        struct Recording: Decodable {
            let title: String
            let artists: [Artist]?
            let releases: [Release]?
            enum CodingKeys: String, CodingKey { case title, artists = "artist-credit", releases }
        }
        struct Artist: Decodable { let name: String }
        struct Release: Decodable {
            let group: Group?
            enum CodingKeys: String, CodingKey { case group = "release-group" }
        }
        struct Group: Decodable { let id: UUID }

        guard let answer = try? JSONDecoder().decode(Answer.self, from: answer) else { return [] }
        if let song = answer.results?.first(where: { same($0.trackName, track.title) && same($0.artistName, track.artist) }) {
            guard let small = song.artworkUrl100,
                  let url = URL(string: small.replacingOccurrences(of: "100x100", with: "300x300")),
                  url.scheme == "https", url.host?.hasSuffix(".mzstatic.com") == true else { return [] }
            return [url]
        }
        // MusicBrainz names albums. Not all of them have a cover, so try a few.
        var albums: [UUID] = []
        for song in answer.recordings ?? [] where same(song.title, track.title) && same(song.artists?.map(\.name).joined(separator: " "), track.artist) {
            for album in song.releases?.compactMap(\.group?.id) ?? [] where !albums.contains(album) { albums.append(album) }
        }
        return albums.prefix(3).compactMap { URL(string: "https://coverartarchive.org/release-group/\($0.uuidString.lowercased())/front-250") }
    }

    private static func url(_ address: String, _ query: KeyValuePairs<String, String>) -> URL? {
        var url = URLComponents(string: address)
        url?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url?.url
    }

    /// Without "(Album Version)" and the like, which differ between services.
    private static func plain(_ s: String) -> String {
        let cut = s.replacingOccurrences(of: #"\s*[(\[].*?[)\]]"#, with: "", options: .regularExpression)
        return cut.isEmpty ? s : cut
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        let (a, b) = (letters(a), letters(b))
        return !a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a))
    }
    private static func letters(_ s: String?) -> String {
        plain(s ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}

/// A speed test, from before it starts to its result.
public struct SpeedRun: Equatable {
    public enum Phase { case notRun, delay, down, up, both, done, failed }
    public var phase = Phase.notRun
    public var down = SpeedLine()
    public var up = SpeedLine()
    public var delay: Int?       // milliseconds there and back
    public var server: String?   // whose it is, and where
    public var megabytes: Int { Int((Double(down.total + up.total) / 1e6).rounded()) }

    public init() {}

    /// Takes in one line of Ookla's `speedtest -f jsonl`, which reports as it goes.
    public mutating func add(ookla line: String) {
        struct Moment: Decodable { let bandwidth: Double; let bytes, elapsed: Int }   // bytes a second, milliseconds
        struct Ping: Decodable { let latency: Double }
        struct Place: Decodable { let name, location: String }
        struct Event: Decodable { let type: String; let ping: Ping?; let download, upload: Moment?; let server: Place? }
        guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else { return }
        if let place = event.server { server = place.name + ", " + place.location }
        if let ping = event.ping { delay = Int(ping.latency.rounded()) }
        for (moment, path) in [(event.download, \SpeedRun.down), (event.upload, \.up)] {
            guard let moment else { continue }
            self[keyPath: path].expectedSeconds = 15
            self[keyPath: path].add(moment.bytes, at: Double(moment.elapsed) / 1000)
            if event.type == "result" { self[keyPath: path].measured = moment.bandwidth * 8 / 1e6 }
        }
        switch event.type {
        case "testStart", "ping": phase = .delay
        case "download": phase = .down
        case "upload": phase = .up
        case "result": phase = .done
        default: break
        }
    }

    /// What Apple's `networkQuality -c` measured.
    public static func read(_ json: Data) -> SpeedRun? {
        struct Answer: Decodable {
            let dl_throughput, ul_throughput: Double
            let dl_bytes_transferred, ul_bytes_transferred: Int?
            let base_rtt: Double?
            let test_endpoint: String?
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: json), a.dl_throughput > 0 else { return nil }
        var run = SpeedRun()
        run.phase = .done
        run.down = SpeedLine(measured: a.dl_throughput / 1e6, bytes: a.dl_bytes_transferred ?? 0)
        run.up = SpeedLine(measured: a.ul_throughput / 1e6, bytes: a.ul_bytes_transferred ?? 0)
        run.delay = a.base_rtt.map { Int($0.rounded()) }
        // Named like "hkhkg1-edge…": a country, then an airport code.
        run.server = "Apple" + (a.test_endpoint.map { ", " + $0.dropFirst(2).prefix(3).uppercased() } ?? "")
        return run
    }
}

/// How many bytes had moved at each moment, and the speeds that gives in
/// megabits a second.
public struct SpeedLine: Equatable {
    private var points: [Point] = []
    private struct Point: Equatable { let time: Double; let bytes: Int }

    /// The final speed, when the tool that ran the test worked it out.
    var measured: Double?
    public var expectedSeconds = 6.0   // how long this direction may take

    public init() {}
    init(measured: Double, bytes: Int) { self.measured = measured; add(bytes, at: 0) }
    public mutating func add(_ bytes: Int, at time: Double) { points.append(Point(time: time, bytes: bytes)) }

    public var total: Int { points.last?.bytes ?? 0 }
    /// Speeds over time, each across about a second, to draw.
    public var speeds: [Double] { points.indices.dropFirst().map { speed(from: max(0, $0 - 5), to: $0) } }
    /// When each of those speeds was reached, in seconds.
    public var times: [Double] { points.dropFirst().map(\.time) }
    public var now: Double? { speeds.last }
    /// The overall speed. Connections start slowly, so the first third is left out.
    public var overall: Double? { measured ?? (points.count < 3 ? nil : speed(from: points.count / 3, to: points.count - 1)) }

    private func speed(from a: Int, to b: Int) -> Double {
        let time = points[b].time - points[a].time
        return time > 0 ? Double(points[b].bytes - points[a].bytes) * 8 / 1e6 / time : 0
    }

    /// One decimal for slow lines, none for fast ones.
    public static func text(_ megabits: Double) -> String { String(format: megabits < 10 ? "%.1f" : "%.0f", megabits) }
}
