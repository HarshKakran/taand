#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Where things sit on screen. AppKit coordinates: y grows upwards.
public struct NotchLayout: Equatable {
    public static let openSize = CGSize(width: 460, height: 254)
    /// A notification, below the camera.
    public static let bannerSize = CGSize(width: 400, height: 58)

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

    /// The window never changes size. Only the shape drawn inside it does.
    public var windowRect: CGRect { topCentred(CGSize(width: Self.openSize.width + 40, height: Self.openSize.height + 30)) }

    /// The area that reacts to the pointer. It reaches past the top edge,
    /// because a pointer pushed against it reports y == screen.maxY, which
    /// CGRect.contains treats as outside.
    public func hotRect(open: Bool) -> CGRect {
        var r = topCentred(open ? Self.openSize : notch)
        r.size.height += 4
        return r
    }

    /// The whole notification, with the strip beside the camera.
    public var bannerRect: CGRect { topCentred(CGSize(width: Self.bannerSize.width, height: notch.height + Self.bannerSize.height)) }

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
    private var isHeld = false
    private var pendingSince: TimeInterval?

    public init() {}

    /// Returns how long to wait before asking again, or nil when settled.
    public mutating func update(inside: Bool, now: TimeInterval) -> TimeInterval? {
        if inside { isHeld = false }   // from here on it closes when the pointer leaves
        guard inside != isOpen, !isHeld else { pendingSince = nil; return nil }
        let since = pendingSince ?? now
        pendingSince = since
        let left = since + (inside ? openDelay : closeDelay) - now
        if left > 0.001 { return left }
        isOpen = inside
        pendingSince = nil
        return nil
    }

    public mutating func openNow() { isOpen = true; pendingSince = nil }
    public mutating func closeNow() { isOpen = false; isHeld = false; pendingSince = nil }

    /// Opens without the pointer, for the keyboard shortcut and alerts, and
    /// stays open until the pointer has been in and out, or `release`.
    public mutating func hold() { openNow(); isHeld = true }
    public mutating func release() { isHeld = false }
}
