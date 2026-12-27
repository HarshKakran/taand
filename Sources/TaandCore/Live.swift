import Foundation

public struct Meeting: Equatable {
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let declined: Bool
    public let joinURL: URL?

    public init(title: String, start: Date, end: Date, isAllDay: Bool = false, declined: Bool = false, joinURL: URL? = nil) {
        self.title = title; self.start = start; self.end = end
        self.isAllDay = isAllDay; self.declined = declined; self.joinURL = joinURL
    }

    /// The meeting worth showing: the soonest one ahead, or one that began in
    /// the last ten minutes, since that is the one you are late for.
    public static func next(in all: [Meeting], now: Date) -> Meeting? {
        all.filter { !$0.isAllDay && !$0.declined && $0.end > now && $0.start > now.addingTimeInterval(-600) }
            .min { $0.start < $1.start }
    }

    public func countdown(now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// Close enough to show on the closed notch.
    public func isSoon(now: Date) -> Bool { start.timeIntervalSince(now) <= 15 * 60 }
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

public struct Track: Equatable {
    public let title: String
    public let artist: String
    public let isPlaying: Bool

    /// Reads the notice that Apple Music and Spotify each broadcast when
    /// playback changes. Returns nil when playback has stopped.
    public init?(notice: [AnyHashable: Any]) {
        guard let state = notice["Player State"] as? String, state != "Stopped",
              let name = notice["Name"] as? String, !name.isEmpty else { return nil }
        title = name
        artist = notice["Artist"] as? String ?? ""
        isPlaying = state == "Playing"
    }
}
