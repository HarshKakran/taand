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
    @State private var dropping = false

    private var size: CGSize {
        if model.isOpen { return NotchLayout.openSize }
        let wings: CGFloat = model.isLive ? NotchLayout.wingWidth * 2 : 0
        return CGSize(width: model.notchSize.width + wings, height: model.notchSize.height)
    }

    private var motion: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return model.isOpen ? .spring(response: 0.36, dampingFraction: 0.78) : .spring(response: 0.30, dampingFraction: 1)
    }

    var body: some View {
        ZStack(alignment: .top) {
            NotchShape(flare: model.isOpen ? 10 : 5, corner: model.isOpen ? 22 : 9)
                .fill(Color.black)
            if model.isOpen {
                OpenPanel(model: model, dropping: dropping).transition(.opacity)
            } else if model.isLive {
                Wings(model: model).transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(motion, value: model.isOpen)
        .animation(motion, value: model.isLive)
        // Registered while closed too, so it is ready when a file arrives.
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            model.page = .shelf
            return model.shelf.add(urls) > 0
        } isTargeted: { dropping = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

/// The closed notch: what's live on the left, how much or how soon on the right.
struct Wings: View {
    var model: AppModel

    var body: some View {
        HStack {
            Image(systemName: symbol).frame(width: NotchLayout.wingWidth)
            Spacer()
            Group {
                if let word { Text(word).monospacedDigit().lineLimit(1) } else { Image(systemName: "waveform") }
            }
            .frame(width: NotchLayout.wingWidth)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(tint)
        .frame(height: model.notchSize.height)
    }

    // A meeting about to start outranks music, and music outranks parked files.
    private var symbol: String {
        if model.soonMeeting != nil { return "calendar" }
        return model.track?.isPlaying == true ? "music.note" : "tray.full"
    }
    private var word: String? {
        if let m = model.soonMeeting { return m.countdown(now: model.now) }
        return model.track?.isPlaying == true ? nil : "\(model.shelf.files.count)"
    }
    private var tint: Color { model.soonMeeting != nil ? .orange : .white.opacity(0.85) }
}

struct OpenPanel: View {
    var model: AppModel
    var dropping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The camera hides the middle of this row, so it stays at the edges.
            HStack {
                ForEach(Page.allCases, id: \.self) { page in
                    Button { model.page = page } label: {
                        Image(systemName: page.symbol)
                            .frame(width: 30, height: 20)
                            .background(Capsule().fill(.white.opacity(model.page == page ? 0.18 : 0)))
                    }
                    .help(page.rawValue)
                    .accessibilityLabel(page.rawValue)
                }
                Spacer()
                Button { NSApplication.shared.terminate(nil) } label: { Image(systemName: "power") }
                    .help("Quit Taand")
                    .accessibilityLabel("Quit Taand")
            }
            .frame(height: model.notchSize.height)

            NowRow(model: model)

            Group {
                switch model.page {
                case .copied: CopiedList(model: model)
                case .shelf: ShelfRow(model: model, dropping: dropping)
                case .reopen: ReopenRow(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }
}

/// The next meeting, then what's playing.
struct NowRow: View {
    var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            if let m = model.meeting {
                Text(m.countdown(now: model.now)).foregroundStyle(.orange).monospacedDigit()
                Text(m.title).fontWeight(.semibold).lineLimit(1)
                if let url = m.joinURL {
                    Button { model.join(url) } label: {
                        Text("Join").fontWeight(.semibold)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Capsule().fill(.orange))
                            .foregroundStyle(.black)
                    }
                }
            } else {
                switch model.calendarAccess {
                case .notAsked: Button("Show my next meeting") { model.askForCalendar() }.foregroundStyle(.orange)
                case .refused: Button("Calendar access is off. Open Settings") { model.askForCalendar() }.foregroundStyle(.secondary)
                case .allowed: Text("Nothing in the next 12 hours").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let t = model.track {
                Image(systemName: t.isPlaying ? "music.note" : "pause.fill")
                Text(t.artist.isEmpty ? t.title : "\(t.title) · \(t.artist)")
                    .lineLimit(1).frame(maxWidth: 170, alignment: .trailing)
            }
        }
        .frame(height: 24)
    }
}

struct CopiedList: View {
    var model: AppModel
    @State private var justCopied: UUID?

    var body: some View {
        if model.clipboard.clips.isEmpty {
            Hint("Text you copy shows up here for a day, until you quit Taand.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.clipboard.clips) { clip in
                        HStack {
                            Button { model.copy(clip); justCopied = clip.id } label: {
                                Text(clip.preview).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .help("Copy this again")
                            if justCopied == clip.id { Image(systemName: "checkmark").foregroundStyle(.orange) }
                            RemoveButton { model.clipboard.remove(clip.id) }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.07)))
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
            ScrollView(.horizontal) {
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

struct ReopenRow: View {
    var model: AppModel

    var body: some View {
        if model.quits.apps.isEmpty {
            Hint("Apps you quit from now on wait here.")
        } else {
            HStack(alignment: .top, spacing: 10) {
                ForEach(model.quits.apps) { quit in
                    Button { model.reopen(quit) } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: quit.location.path))
                                .resizable().frame(width: 44, height: 44)
                            Text(quit.name).font(.system(size: 10)).lineLimit(1)
                        }
                        .frame(width: 70)
                        .contentShape(Rectangle())
                    }
                    .help("Open \(quit.name) again")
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
