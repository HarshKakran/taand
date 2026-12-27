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
            .background(shape.fill(.black))
            .clipShape(shape)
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

struct OpenPanel: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The camera hides the middle of this row, so it stays at the edges.
            HStack(spacing: 2) {
                ForEach(Page.allCases, id: \.self) { page in
                    Button { model.page = page } label: {
                        Image(systemName: page.symbol)
                            .frame(width: 34, height: 22)
                            .foregroundStyle(model.page == page ? .white : .secondary)
                            .background(Capsule().fill(.white.opacity(model.page == page ? 0.16 : 0)))
                            .contentShape(Capsule())
                    }
                    .help(page.rawValue)
                    .accessibilityLabel(page.rawValue)
                }
                Spacer()
                Button { NSApplication.shared.terminate(nil) } label: {
                    Image(systemName: "power").foregroundStyle(.secondary)
                        .frame(width: 34, height: 22).contentShape(Rectangle())
                }
                .help("Quit Taand")
                .accessibilityLabel("Quit Taand")
            }
            .frame(height: model.notchSize.height)

            HStack(spacing: 8) {
                MeetingTile(model: model)
                if let track = model.track { MusicTile(track: track) }
            }
            .frame(height: 46)

            Group {
                switch model.page {
                case .copied: CopiedList(model: model)
                case .shelf: ShelfRow(model: model, dropping: model.isDropping)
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
        .animation(.smooth(duration: 0.2), value: model.track)
    }
}

/// Buttons dim while pressed, so a click is seen to land.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// A symbol beside two lines of text, on a soft card.
struct Tile<Trailing: View>: View {
    var symbol: String
    var tint: Color
    var title: String
    var detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.08)))
        .contentShape(Rectangle())
    }
}

struct MeetingTile: View {
    var model: AppModel

    var body: some View {
        if let m = model.meeting {
            let wait = m.countdown(now: model.now)
            Tile(symbol: "calendar", tint: .orange, title: m.title, detail: wait == "now" ? "Now" : "In \(wait)") {
                if let url = m.joinURL {
                    Button { model.join(url) } label: {
                        Text("Join").fontWeight(.semibold).foregroundStyle(.black)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(.orange))
                    }
                }
            }
        } else if model.calendarAccess == .allowed {
            Tile(symbol: "calendar", tint: .secondary, title: "No meetings", detail: "Next 12 hours") {}
        } else {
            Button { model.askForCalendar() } label: {
                Tile(symbol: "calendar.badge.plus", tint: .orange, title: "Next meeting",
                     detail: model.calendarAccess == .notAsked ? "Allow calendar access" : "Access is off. Open Settings") {}
            }
        }
    }
}

struct MusicTile: View {
    var track: Track

    var body: some View {
        Tile(symbol: track.isPlaying ? "waveform" : "pause.fill", tint: track.isPlaying ? .orange : .secondary,
             title: track.title, detail: track.artist ?? track.app ?? "") {}
            .symbolEffect(.variableColor.iterative, isActive: track.isPlaying)
            .help([track.title, track.artist, track.app].compactMap { $0 }.joined(separator: "\n"))
    }
}

struct CopiedList: View {
    var model: AppModel

    var body: some View {
        if model.clipboard.clips.isEmpty {
            Hint("Text you copy shows up here for a day, until you quit Taand.")
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.clipboard.clips) { clip in
                        HStack {
                            Button { model.copy(clip); model.justCopied = clip.id } label: {
                                Text(clip.preview).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .help("Copy this again")
                            if model.justCopied == clip.id { Image(systemName: "checkmark").foregroundStyle(.orange) }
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
