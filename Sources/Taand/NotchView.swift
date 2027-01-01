import AppKit
import TaandCore
import SwiftUI

/// Flush with the top of the screen: the upper corners flare outwards and the
/// lower ones are rounded, like the cut-out itself.
struct NotchShape: Shape {
    var flare: CGFloat
    var corner: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, corner) }
        set { flare = newValue.first; corner = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX - flare, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + flare), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - corner))
        p.addQuadCurve(to: CGPoint(x: r.minX + corner, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - corner, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - corner), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX + flare, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Closed, it is exactly the notch, so nothing shows around the cut-out.
    private var banner: Banner? { model.isOpen ? nil : model.banners.first }
    private var size: CGSize {
        if banner != nil { return CGSize(width: NotchLayout.bannerSize.width, height: model.notchSize.height + NotchLayout.bannerSize.height) }
        return model.isOpen ? NotchLayout.openSize : model.notchSize
    }
    private var shape: NotchShape { NotchShape(flare: model.isOpen || banner != nil ? 10 : 0, corner: model.isOpen || banner != nil ? 24 : 9) }

    private var motion: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return model.isOpen ? .spring(response: 0.34, dampingFraction: 0.86) : .smooth(duration: 0.26)
    }

    var body: some View {
        // The panel is always laid out at full size and the shape uncovers it.
        // Resizing it instead would lay the text out again on every frame.
        OpenPanel(model: model)
            .frame(width: NotchLayout.openSize.width, height: NotchLayout.openSize.height)
            .opacity(model.isOpen ? 1 : 0)
            .allowsHitTesting(model.isOpen)
            .accessibilityHidden(!model.isOpen)
            .overlay(alignment: .top) {
                if let banner {
                    BannerView(model: model, banner: banner).frame(width: NotchLayout.bannerSize.width, height: NotchLayout.bannerSize.height)
                        .padding(.top, model.notchSize.height).transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .background { Backdrop(shape: shape, isOpen: model.isOpen, notchHeight: model.notchSize.height) }
            // Registered while closed too, so it is ready when a file arrives.
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                model.page = .shelf
                return model.shelf.add(urls) > 0
            } isTargeted: { model.isDropping = $0 }
            .overlay(alignment: .top) {
                if let event = model.countdown, !model.isOpen, banner == nil { CountdownLine(start: event.start, notch: model.notchSize).transition(.opacity) }
            }
            .animation(motion, value: model.isOpen)
            .animation(motion, value: banner?.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
    }
}

/// Black while closed, to match the notch. Open, it is Liquid Glass that
/// darkens towards the top, so the cut-out still blends in, and stays dark
/// enough for white text over a white window. Before macOS 26 it is all black.
struct Backdrop: View {
    var shape: NotchShape
    var isOpen: Bool
    var notchHeight: CGFloat

    var body: some View {
        if #available(macOS 26, *) {
            ZStack {
                if isOpen { Color.clear.glassEffect(.regular.tint(.black.opacity(0.45)), in: shape) }
                shape.fill(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.85), location: notchHeight / NotchLayout.openSize.height),
                                                  .init(color: .black.opacity(0.3), location: 0.42)], startPoint: .top, endPoint: .bottom))
                shape.fill(.black).opacity(isOpen ? 0 : 1)
            }
        } else {
            shape.fill(.black)
        }
    }
}

struct OpenPanel: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The camera hides the middle of this row, so it stays at the edges.
            HStack(spacing: 2) {
                tab(.copied); tab(.shelf); tab(.batteries); tab(.speed)
                Spacer()
                if let focus = model.focus {
                    Text(timerInterval: Date()...max(Date(), focus.end), countsDown: true)
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.orange)
                        .multilineTextAlignment(.trailing).frame(width: 44)
                }
                tab(.focus); tab(.settings)
            }
            .frame(height: model.notchSize.height)

            if let notice = model.notice {
                Label(notice, systemImage: "bell.fill").fontWeight(.semibold).lineLimit(1)
                    .foregroundStyle(.black).padding(.horizontal, 11)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.orange))
            }
            HStack(spacing: 8) {
                if let banner = model.banners.first {
                    BannerView(model: model, banner: banner).frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.08)))
                } else {
                    EventCard(model: model).frame(maxWidth: model.track == nil ? .infinity : 150)
                    if let track = model.track { SongCard(model: model, track: track) }
                }
            }
            .frame(height: 74)

            Group {
                switch model.page {
                case .copied: CopiedList(model: model)
                case .shelf: ShelfRow(model: model, dropping: model.isDropping)
                case .batteries: BatteryRow(devices: model.devices)
                case .speed: SpeedPage(model: model)
                case .focus: FocusPage(model: model)
                case .settings: SettingsPage(model: model)
                case .events: EventList(model: model)
                case .blocked: BlockedPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(PressStyle())
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .animation(.smooth(duration: 0.2), value: model.page)
        .animation(.smooth(duration: 0.2), value: model.track?.title)
    }

    private func tab(_ page: Page) -> some View {
        Button { model.page = page } label: {
            Image(systemName: page.symbol)
                .frame(width: 28, height: 22)   // four fit beside the camera
                .opacity(model.page == page ? 1 : 0.5)
                .background(Capsule().fill(.white.opacity(model.page == page ? 0.16 : 0)))
                .contentShape(Capsule())
        }
        .help(page.rawValue)
        .accessibilityLabel(page.rawValue)
    }
}

/// Buttons dim while pressed, so a click is seen to land.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// The cover, the song, its controls, and how far in it is. macOS doesn't hand
/// over covers, so it is looked up, or else the player's icon stands in.
struct SongCard: View {
    var model: AppModel
    var track: Track

    var body: some View {
        let picture = model.cover ?? track.player.flatMap(Picture.icon)
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                if let cover = model.cover {
                    Image(nsImage: cover.image).resizable().scaledToFill().frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else if let picture {
                    Image(nsImage: picture.image).resizable().frame(width: 38, height: 38)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 13, weight: .semibold))
                    Text(track.artist ?? track.app ?? "").font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 0) {
                button("backward.fill", "Previous", .previous)
                Button { model.music(.playPause) } label: {
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 14))
                        .foregroundStyle(.black).frame(width: 30, height: 30).background(Circle().fill(.white))
                }
                .help(track.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(track.isPlaying ? "Pause" : "Play")
                button("forward.fill", "Next", .next)
                }
            }
            if track.position(now: Date()) != nil {
                TimelineView(.periodic(from: .now, by: 1)) { progress(track.position(now: $0.date) ?? 0, of: track.duration ?? 1) }
            }
        }
        .padding(.horizontal, 11)
        .frame(maxHeight: .infinity)
        .background { Visualizer(isMoving: track.isPlaying && model.isOpen) }
        .background {
            let color = picture?.color ?? .white
            LinearGradient(colors: [color.opacity(picture == nil ? 0.08 : 0.55), color.opacity(picture == nil ? 0.08 : 0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .help([track.title, track.artist, track.app].compactMap { $0 }.joined(separator: "\n"))
    }

    private func button(_ symbol: String, _ name: String, _ command: MusicCommand) -> some View {
        Button { model.music(command) } label: {
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 26, height: 30).contentShape(Rectangle())
        }
        .help(name)
        .accessibilityLabel(name)
    }

    private func progress(_ position: Double, of duration: Double) -> some View {
        HStack(spacing: 8) {
            Text(clock(position))
            Bar(filled: position / duration, color: .white)
            Text(clock(duration))
        }
        .font(.system(size: 9, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.65))
    }

    private func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

/// Waves that flow while music plays. They don't follow the sound
/// itself, which would need permission to record the Mac's audio.
struct Visualizer: View {
    var isMoving: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isMoving || reduceMotion)) { time in
            Canvas { canvas, size in
                let t = time.date.timeIntervalSinceReferenceDate
                // Back to front: how fast, how long, how high it sits, how solid.
                for (speed, length, level, solid) in [(0.9, 210.0, 0.62, 0.10), (-1.3, 150.0, 0.48, 0.12), (1.9, 110.0, 0.34, 0.16)] {
                    let swell = isMoving ? size.height * (0.13 + 0.05 * sin(t * 1.7 + length)) : 2
                    var wave = Path()
                    wave.move(to: CGPoint(x: 0, y: size.height))
                    for x in stride(from: 0.0, through: size.width + 4, by: 4) {
                        let turn = x / length * 2 * .pi + t * speed * 1.6
                        let y = size.height * (1 - level) + swell * (sin(turn) + 0.35 * sin(turn * 2.3 + t))
                        wave.addLine(to: CGPoint(x: x, y: y))
                    }
                    wave.addLine(to: CGPoint(x: size.width + 4, y: size.height))
                    canvas.fill(wave, with: .linearGradient(Gradient(colors: [.white.opacity(solid * 1.7), .white.opacity(solid * 0.3)]),
                                                            startPoint: CGPoint(x: 0, y: size.height * (1 - level) - swell), endPoint: CGPoint(x: 0, y: size.height)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// An image and the colour that stands out in it.
@MainActor
struct Picture {
    let image: NSImage
    let color: Color
    private static var icons: [String: Picture] = [:]

    init(_ image: NSImage) { self.image = image; color = Self.standout(in: image) }

    /// A player's icon, looked up once each.
    static func icon(of id: String) -> Picture? {
        if let known = icons[id] { return known }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        icons[id] = Picture(NSWorkspace.shared.icon(forFile: app.path))
        return icons[id]
    }

    /// The average, counting vivid pixels most, so white borders don't wash it out.
    private static func standout(in icon: NSImage) -> Color {
        let side = 24
        guard let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return .white }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: map)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        var r = 0.0, g = 0.0, b = 0.0, total = 0.001
        for x in 0..<side { for y in 0..<side {
            guard let c = map.colorAt(x: x, y: y) else { continue }
            let weight = c.alphaComponent * (0.02 + c.saturationComponent * c.brightnessComponent)
            r += c.redComponent * weight; g += c.greenComponent * weight; b += c.blueComponent * weight; total += weight
        } }
        return Color(red: r / total, green: g / total, blue: b / total)
    }
}

/// A thin line, filled from the left.
struct Bar: View {
    var filled: Double
    var color: Color

    var body: some View {
        GeometryReader { area in
            Capsule().fill(.white.opacity(0.2))
            Capsule().fill(color).frame(width: area.size.width * min(max(0, filled), 1))
        }
        .frame(height: 3)
    }
}

/// The next event, or what stands in the way of showing it. Opens the list.
struct EventCard: View {
    var model: AppModel

    var body: some View {
        if let event = model.event {
            let wait = event.countdown(now: model.now)
            let when = event.isAllDay ? (event.start <= model.now ? "Today" : "Tomorrow") : wait == "now" ? "Now" : "In \(wait)"
            card(when, event.title) {
                if let url = event.joinURL { Pill("Join", isOn: true) { model.join(url) } }
            }
            .onTapGesture { model.page = .events }
            .accessibilityAddTraits(.isButton)
            .help("Show today and tomorrow")
        } else if model.calendarAccess == .allowed {
            card("Calendar", "Nothing today or tomorrow") {}
        } else {
            Button { model.askForCalendar() } label: {
                card("Calendar", model.calendarAccess == .notAsked ? "Show my events" : "Access is off. Open Settings") {}
            }
        }
    }

    private func card(_ top: String, _ text: String, @ViewBuilder _ trailing: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(model.event?.tint ?? .orange)
                Text(top).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).monospacedDigit()
                Spacer(minLength: 0)
                trailing()
            }
            .frame(height: 24)
            Text(text).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.08)))
        .contentShape(Rectangle())
    }
}

extension CalendarEvent {
    var tint: Color { Color(red: color[0], green: color[1], blue: color[2]) }
}

struct EventList: View {
    var model: AppModel

    var body: some View {
        let today = CalendarEvent.list(from: model.events, tomorrow: false, now: model.now)
        let tomorrow = CalendarEvent.list(from: model.events, tomorrow: true, now: model.now)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                day("Today", today)
                day("Tomorrow", tomorrow)
            }
        }
    }

    @ViewBuilder private func day(_ name: String, _ events: [CalendarEvent]) -> some View {
        if !events.isEmpty { Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4) }
        ForEach(events) { event in
            HStack(spacing: 8) {
                Capsule().fill(event.tint).frame(width: 3, height: 16)
                Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                    .monospacedDigit().foregroundStyle(.white.opacity(0.65)).frame(width: 64, alignment: .leading)
                Text(event.title).lineLimit(1).help(event.title)
                Spacer(minLength: 0)
                if let url = event.joinURL { Pill("Join") { model.join(url) } }
            }
            .padding(.horizontal, 8).frame(height: 27)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.06)))
            .accessibilityElement(children: .combine)
        }
    }
}

/// A notification that hangs from the notch.
struct BannerView: View {
    var model: AppModel
    var banner: Banner

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: banner.symbol).font(.system(size: 17)).foregroundStyle(.orange).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(banner.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(banner.title)
                Text(banner.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(banner.actions, id: \.name) { action in
                Pill(action.name, isOn: action.isMain) { model.finish(banner, with: action.run) }.fixedSize()
            }
            if banner.actions.isEmpty { RemoveButton { model.finish(banner) } }
        }
        .buttonStyle(PressStyle())
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }
}

/// Runs around the outside of the closed notch and shrinks towards its middle
/// as the event comes closer. The notch itself has no pixels to draw on.
struct CountdownLine: View {
    var start: Date
    var notch: CGSize

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let left = min(max(0, start.timeIntervalSince(time.date) / EventAlerts.lead), 1)
            Edge().trim(from: 0.5 - left / 2, to: 0.5 + left / 2)
                .stroke(.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: notch.width, height: notch.height)
                .animation(.linear(duration: 1), value: left)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct Edge: Shape {
        func path(in r: CGRect) -> Path {
            let o = r.insetBy(dx: -3, dy: -3), corner: CGFloat = 12
            var p = Path()
            p.move(to: CGPoint(x: o.minX, y: r.minY))
            p.addLine(to: CGPoint(x: o.minX, y: o.maxY - corner))
            p.addQuadCurve(to: CGPoint(x: o.minX + corner, y: o.maxY), control: CGPoint(x: o.minX, y: o.maxY))
            p.addLine(to: CGPoint(x: o.maxX - corner, y: o.maxY))
            p.addQuadCurve(to: CGPoint(x: o.maxX, y: o.maxY - corner), control: CGPoint(x: o.maxX, y: o.maxY))
            p.addLine(to: CGPoint(x: o.maxX, y: r.minY))
            return p
        }
    }
}

struct Pill: View {
    var text: String
    var isOn: Bool
    var action: () -> Void
    init(_ text: String, isOn: Bool = false, action: @escaping () -> Void) { self.text = text; self.isOn = isOn; self.action = action }

    var body: some View {
        Button(action: action) {
            Text(text).fontWeight(.semibold).foregroundStyle(isOn ? .black : .white)
                .padding(.horizontal, 11).padding(.vertical, 4)
                .background(Capsule().fill(isOn ? Color.orange : .white.opacity(0.14)))
        }
    }
}

/// Three cards that fill in as the test goes, with one line below them.
struct SpeedPage: View {
    var model: AppModel
    private var run: SpeedRun { model.speedTest }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                SpeedCard(symbol: "arrow.down", name: "Download", line: run.down, isActive: [.down, .both].contains(run.phase), color: .orange)
                SpeedCard(symbol: "arrow.up", name: "Upload", line: run.up, isActive: [.up, .both].contains(run.phase), color: .cyan)
                VStack(alignment: .leading, spacing: 0) {
                    CardTitle(symbol: "stopwatch", name: "Delay", color: .green)
                    BigNumber(text: run.delay.map(String.init), unit: "ms")
                    Spacer(minLength: 0)
                }
                .speedCard(isActive: run.phase == .delay, color: .green)
                .frame(width: 104)
            }
            HStack {
                Text(status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).monospacedDigit().lineLimit(1)
                    .help(status)
                Spacer()
                switch run.phase {
                case .notRun: Pill("Start test", isOn: true) { model.startSpeedTest() }
                case .done, .failed: Pill("Test again", isOn: true) { model.startSpeedTest() }
                default: Pill("Stop") { model.stopSpeedTest() }
                }
            }
            .frame(height: 24)
        }
    }

    private var status: String {
        let place = run.server.map { " · \($0)" } ?? ""
        switch run.phase {
        case .notRun: return "Takes 20 to 30 seconds, often over 100 MB"
        case .delay: return "Finding a server…"
        case .down: return "Testing download…" + place
        case .up: return "Testing upload…" + place
        case .both: return "Testing with Apple's server, about 10 seconds…"
        case .done: return "\(run.megabytes) MB used" + place
        case .failed: return "That didn't work. Are you online?"
        }
    }
}

struct SpeedCard: View {
    var symbol: String
    var name: String
    var line: SpeedLine
    var isActive: Bool
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardTitle(symbol: symbol, name: name, color: color)
            BigNumber(text: (isActive ? line.now : line.overall).map(SpeedLine.text), unit: "Mbps")
            Graph(line: line, isActive: isActive, color: color).padding(.horizontal, -11).padding(.bottom, -8)
        }
        .speedCard(isActive: isActive, color: color)
    }
}

struct CardTitle: View {
    var symbol: String
    var name: String
    var color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            Text(name).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
        }
    }
}

struct BigNumber: View {
    var text: String?
    var unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text ?? "–").font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white.opacity(text == nil ? 0.35 : 1))
            Text(unit).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// A filled line of the speed so far, growing across the card as the test runs.
struct Graph: View {
    var line: SpeedLine
    var isActive: Bool
    var color: Color

    var body: some View {
        Canvas { canvas, size in
            // The first moments only fill buffers and would dwarf the rest.
            let spots = zip(line.times, line.speeds).filter { $0.0 > 1.5 }
            guard spots.count > 1, let top = spots.map(\.1).max(), top > 0, let first = spots.first?.0, let last = spots.last?.0 else { return }
            let across = (isActive ? max(last, line.expectedSeconds) : last) - first
            let places = spots.map { CGPoint(x: ($0.0 - first) / across * size.width, y: size.height - $0.1 / top * (size.height - 4)) }
            var edge = Path()
            edge.addLines(places)
            var area = edge
            area.addLine(to: CGPoint(x: places.last!.x, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            canvas.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.35), color.opacity(0.03)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            canvas.stroke(edge, with: .color(color.opacity(0.6)), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// The card behind each result. The one being measured gets an outline.
    func speedCard(isActive: Bool, color: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return self
            .padding(.horizontal, 11).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.white.opacity(0.08))
            .clipShape(shape)
            .overlay { shape.strokeBorder(color.opacity(isActive ? 0.7 : 0), lineWidth: 1) }
            .accessibilityElement(children: .combine)
    }
}

struct FocusPage: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            if let focus = model.focus {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let left = max(0, focus.end.timeIntervalSince(time.date))
                    VStack(spacing: 8) {
                        Text(String(format: "%d:%02d", Int(left.rounded(.up)) / 60, Int(left.rounded(.up)) % 60))
                            .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        Bar(filled: 1 - left / Double(max(1, focus.minutes) * 60), color: .orange).frame(width: 220)
                    }
                }
                Pill("Stop") { model.stopFocus() }
            } else {
                Text("Focus for how many minutes?").foregroundStyle(.secondary)
                HStack { ForEach([5, 15, 25, 50], id: \.self) { m in Pill("\(m)") { model.startFocus(minutes: m) } } }
                Button { model.page = .blocked } label: {
                    Text("Blocks \(model.blockList.filter(\.isOn).count) sites and apps  ›").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SettingsPage: View {
    var model: AppModel

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 6) {
                row("Start at login") {
                    Pill(model.startsAtLogin ? "On" : "Off", isOn: model.startsAtLogin) { model.setStartsAtLogin(!model.startsAtLogin) }
                }
                row("Look up album art online") {
                    Pill(model.findsCovers ? "On" : "Off", isOn: model.findsCovers) { model.findsCovers.toggle() }
                }
                row("Blocked while focusing") { Pill("Edit") { model.page = .blocked } }
                if FirefoxLink.isInstalled { row("Block in Firefox too") { Pill("Set up") { FirefoxLink.setUp() } } }
                row("Block on my Android phone too") { Pill(model.phoneAddress == nil ? "Set up" : "On", isOn: model.phoneAddress != nil) { model.askForPhone() } }
                if !Signing.isLasting { row("Keep permissions after updates") { Pill("Set up") { Signing.explain(mayRefuse: false) } } }
                row("Open from the keyboard") { Text("⌃⌥T").foregroundStyle(.secondary) }
                row("Taand") { Pill("Quit") { NSApplication.shared.terminate(nil) } }
            }
        }
    }

    private func row(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack { Text(title); Spacer(); control() }.frame(height: 25).padding(.horizontal, 4)
    }
}

/// The sites and apps kept away while the focus timer runs.
struct BlockedPage: View {
    var model: AppModel

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 4) {
                HStack {
                    Text("Blocked while focusing").foregroundStyle(.secondary)
                    Spacer()
                    Pill("Add site") { model.addBlockedSite() }
                    Pill("Add app") { model.addBlockedApp() }
                }
                .frame(height: 26)
                ForEach(model.blockList) { entry in
                    HStack(spacing: 8) {
                        Text(entry.name).lineLimit(1)
                        Text(entry.hosts.isEmpty ? "App" : entry.apps.isEmpty ? "Site" : "Site and app").font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Pill(entry.isOn ? "On" : "Off", isOn: entry.isOn) { model.toggleBlocked(entry) }
                        RemoveButton { model.blockList.removeAll { $0.id == entry.id } }
                    }
                    .padding(.horizontal, 8).frame(height: 29)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.06)))
                }
                if model.blockList != Blocked.standard { Pill("Put the first list back") { model.restoreBlockList() } }
            }
        }
    }
}

/// A ring for each device, filled as far as its battery is.
struct BatteryRow: View {
    var devices: [Device]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(devices) { device in
                    VStack(spacing: 4) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.14), lineWidth: 4)
                            Circle().trim(from: 0, to: CGFloat(device.percent ?? 0) / 100)
                                .stroke(device.isLow ? Color.red : .orange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: symbol(device.kind)).font(.system(size: 16))
                        }
                        .frame(width: 46, height: 46)
                        .padding(2)
                        HStack(spacing: 2) {
                            if device.isCharging { Image(systemName: "bolt.fill").font(.system(size: 9)) }
                            Text(device.percent.map { "\($0)%" } ?? "No reading").monospacedDigit()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        Text(device.name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(width: 84)
                    .help(device.percent == nil ? "\(device.name) doesn't share its battery level" : device.name)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func symbol(_ kind: String) -> String {
        switch kind {
        case "Mac": return "laptopcomputer"
        case "Headset", "Headphones": return "headphones"
        case "Keyboard": return "keyboard"
        case "Mouse": return "computermouse"
        case "Gamepad": return "gamecontroller"
        case "Mobile Phone": return "iphone"
        case "Speaker": return "hifispeaker"
        default: return "dot.radiowaves.right"
        }
    }
}

struct CopiedList: View {
    var model: AppModel

    var body: some View {
        if model.clipboard.clips.isEmpty {
            Hint("Text and images you copy show up here for a day, until you quit Taand.")
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.clipboard.clips) { clip in
                        HStack {
                            Button { model.copy(clip); model.justCopied = clip.id } label: {
                                HStack(spacing: 8) {
                                    if let image = Thumbnail.of(clip) {
                                        Image(nsImage: image).resizable().scaledToFill().frame(width: 44, height: 28)
                                            .clipShape(RoundedRectangle(cornerRadius: 5))
                                    }
                                    Text(clip.preview).lineLimit(1)
                                }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .help("Copy this again")
                            if model.justCopied == clip.id { Image(systemName: "checkmark").foregroundStyle(.orange) }
                            Button { model.clipboard.togglePin(clip.id, now: Date()) } label: {
                                Image(systemName: clip.isPinned ? "pin.fill" : "pin").font(.system(size: 10))
                                    .foregroundStyle(clip.isPinned ? .orange : .secondary).frame(width: 18, height: 18).contentShape(Rectangle())
                            }
                            .help(clip.isPinned ? "Unpin" : "Pin, so it doesn't expire")
                            .accessibilityLabel(clip.isPinned ? "Unpin" : "Pin")
                            RemoveButton { model.clipboard.remove(clip.id) }
                        }
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.06)))
                    }
                }
            }
        }
    }
}

/// Small pictures of copied images, made once each.
@MainActor
enum Thumbnail {
    private static let made = NSCache<NSUUID, NSImage>()

    static func of(_ clip: Clip) -> NSImage? {
        guard let data = clip.image else { return nil }
        if let image = made.object(forKey: clip.id as NSUUID) { return image }
        guard let image = small(data) else { return nil }
        made.setObject(image, forKey: clip.id as NSUUID)
        return image
    }

    static func small(_ data: Data) -> NSImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

struct ShelfRow: View {
    var model: AppModel
    var dropping: Bool

    var body: some View {
        if model.shelf.files.isEmpty || dropping {
            Hint(dropping ? "Let go to park it here." : "Drag files onto the notch, then drag them out where you need them.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(dropping ? Color.orange : .white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [5])))
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    Button { model.airDropShelf() } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 18)).foregroundStyle(.black)
                                .frame(width: 44, height: 44).background(Circle().fill(.orange))
                            Text("AirDrop").font(.system(size: 10))
                        }
                        .frame(width: 60)
                    }
                    .help("Send everything on the shelf with AirDrop")
                    ForEach(model.shelf.files, id: \.self) { file in
                        VStack(spacing: 4) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                                .resizable().frame(width: 44, height: 44)
                            Text(file.lastPathComponent).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
                            RemoveButton { model.shelf.remove(file) }
                        }
                        .frame(width: 76)
                        .contentShape(Rectangle())
                        .onDrag { NSItemProvider(object: file as NSURL) }
                        .help(file.path)
                    }
                }
            }
        }
    }
}

struct RemoveButton: View {
    var action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(.secondary) }
            .help("Remove")
            .accessibilityLabel("Remove")
    }
}

struct Hint: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).foregroundStyle(.secondary).padding(.horizontal, 8) }
}
