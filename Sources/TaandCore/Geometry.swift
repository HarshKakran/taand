import Foundation

/// Where things sit on screen. AppKit coordinates: y grows upwards.
public struct NotchLayout: Equatable {
    public static let openSize = CGSize(width: 520, height: 216)
    public static let wingWidth: CGFloat = 54

    public let screen: CGRect
    public let notch: CGSize
    public let hasRealNotch: Bool

    /// `leftArea` and `rightArea` are the menu bar strips on either side of the
    /// notch, as macOS reports them. Both are nil on a screen without one.
    public init(screen: CGRect, leftArea: CGFloat?, rightArea: CGFloat?, topInset: CGFloat, menuBarHeight: CGFloat) {
        self.screen = screen
        if let l = leftArea, let r = rightArea, topInset > 0, screen.width - l - r > 40 {
            notch = CGSize(width: screen.width - l - r, height: topInset)
            hasRealNotch = true
        } else {
            notch = CGSize(width: 180, height: max(24, menuBarHeight))
            hasRealNotch = false
        }
    }

    /// The closed shape. It grows a wing on each side while something is live.
    public func closedSize(live: Bool) -> CGSize {
        CGSize(width: notch.width + (live ? Self.wingWidth * 2 : 0), height: notch.height)
    }

    /// The window never changes size. Only the shape drawn inside it does.
    public var windowRect: CGRect { topCentred(CGSize(width: Self.openSize.width + 40, height: Self.openSize.height + 30)) }

    /// The area that reacts to the pointer. It reaches past the top edge,
    /// because a pointer pushed against it reports y == screen.maxY, which
    /// CGRect.contains treats as outside.
    public func hotRect(open: Bool, live: Bool) -> CGRect {
        var r = topCentred(open ? Self.openSize : closedSize(live: live))
        r.size.height += 4
        return r
    }

    private func topCentred(_ s: CGSize) -> CGRect {
        CGRect(x: screen.midX - s.width / 2, y: screen.maxY - s.height, width: s.width, height: s.height)
    }
}

/// Opens after a short rest on the notch and closes after a short absence, so
/// passing over it on the way to a menu doesn't flash the panel.
public struct HoverGate {
    public var openDelay: TimeInterval = 0.12
    public var closeDelay: TimeInterval = 0.35
    public private(set) var isOpen = false
    private var pendingSince: TimeInterval?

    public init() {}

    /// Returns how long to wait before asking again, or nil when settled.
    public mutating func update(inside: Bool, now: TimeInterval) -> TimeInterval? {
        guard inside != isOpen else { pendingSince = nil; return nil }
        let since = pendingSince ?? now
        pendingSince = since
        let left = since + (inside ? openDelay : closeDelay) - now
        if left > 0.001 { return left }
        isOpen = inside
        pendingSince = nil
        return nil
    }

    public mutating func openNow() { isOpen = true; pendingSince = nil }
}
