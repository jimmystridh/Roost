import CoreGraphics

/// Where a helper panel goes to sit just below another window. Coordinates have their origin at the bottom left.
public enum Docking {
    /// Window lists measure from the top of the primary screen.
    public static func flipped(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Centers the panel under the part of the window right of its sidebar. Overlaps the window when the screen ends too soon.
    public static func origin(of panel: CGSize, below window: CGRect, sidebar: CGFloat, gap: CGFloat, within screen: CGRect) -> CGPoint {
        let x = (window.minX + sidebar + window.maxX) / 2 - panel.width / 2
        let y = window.minY - gap - panel.height
        return CGPoint(x: min(max(x, screen.minX), max(screen.minX, screen.maxX - panel.width)), y: max(y, screen.minY))
    }
}
