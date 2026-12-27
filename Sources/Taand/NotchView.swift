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
    private var size: CGSize { model.isOpen ? NotchLayout.openSize : model.notchSize }
    private var shape: NotchShape { NotchShape(flare: model.isOpen ? 10 : 0, corner: model.isOpen ? 24 : 9) }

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
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .background { Backdrop(shape: shape, isOpen: model.isOpen, notchHeight: model.notchSize.height) }
            // Registered while closed too, so it is ready when a file arrives.
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                model.page = .shelf
                return model.shelf.add(urls) > 0
            } isTargeted: { model.isDropping = $0 }
            .animation(motion, value: model.isOpen)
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
                MeetingCard(model: model).frame(maxWidth: model.track == nil ? .infinity : 150)
                if let track = model.track { SongCard(model: model, track: track) }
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

/// The next meeting, or what stands in the way of showing it.
struct MeetingCard: View {
    var model: AppModel

    var body: some View {
        if let m = model.meeting {
            let wait = m.countdown(now: model.now)
            card(wait == "now" ? "Now" : "In \(wait)", m.title) {
                if let url = m.joinURL { Pill("Join", isOn: true) { model.join(url) } }
            }
        } else if model.calendarAccess == .allowed {
            card("Calendar", "Nothing in the next 12 hours") {}
        } else {
            Button { model.askForCalendar() } label: {
                card("Calendar", model.calendarAccess == .notAsked ? "Show my next meeting" : "Access is off. Open Settings") {}
            }
        }
    }

    private func card(_ top: String, _ text: String, @ViewBuilder _ trailing: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(.orange)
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

struct SpeedPage: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 9) {
            switch model.speedTest {
            case .notRun:
                Text("How fast is the internet right now?")
                start("Start test")
                note("Takes about \(SpeedTester.seconds) seconds. On a fast line it can use over 100 MB.")
            case .running(let since):
                Text("Measuring…")
                TimelineView(.periodic(from: since, by: 0.25)) {
                    Bar(filled: $0.date.timeIntervalSince(since) / Double(SpeedTester.seconds + 1), color: .orange).frame(width: 220)
                }
                Pill("Stop") { model.stopSpeedTest() }
            case .done(let speed):
                HStack(spacing: 34) {
                    figure("arrow.down", "Download", speed.down)
                    figure("arrow.up", "Upload", speed.up)
                }
                note((speed.delay.map { "\($0) ms delay · " } ?? "") + "\(speed.megabytesUsed) MB used")
                start("Test again")
            case .failed:
                Text("The test didn't work. Are you online?")
                start("Try again")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start(_ text: String) -> some View { Pill(text, isOn: true) { model.startSpeedTest() } }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)) }

    private func figure(_ symbol: String, _ name: String, _ megabits: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).foregroundStyle(.orange)
            Text(Speed.text(megabits)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
            Text("Mbps").font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) \(Speed.text(megabits)) megabits a second")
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
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SettingsPage: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            row("Start at login") {
                Pill(model.startsAtLogin ? "On" : "Off", isOn: model.startsAtLogin) { model.setStartsAtLogin(!model.startsAtLogin) }
            }
            row("Look up album art online") {
                Pill(model.findsCovers ? "On" : "Off", isOn: model.findsCovers) { model.findsCovers.toggle() }
            }
            row("Open from the keyboard") { Text("⌃⌥T").foregroundStyle(.secondary) }
            row("Taand") { Pill("Quit") { NSApplication.shared.terminate(nil) } }
        }
    }

    private func row(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack { Text(title); Spacer(); control() }.frame(height: 25).padding(.horizontal, 4)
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
