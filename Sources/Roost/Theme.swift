import AppKit
import RoostCore

enum Theme {
    static let reading = NSColor.systemIndigo
    static let sharing = NSColor.systemPink
    static let done = NSColor.systemGreen
    static let inbox = NSColor.controlAccentColor

    private static let projectColors: [NSColor] = [
        .systemOrange, .systemTeal, .systemPurple, .systemBlue, .systemYellow, .systemMint, .systemBrown, .systemRed,
    ]
    static let projectColorNames = ["Orange", "Teal", "Purple", "Blue", "Yellow", "Mint", "Brown", "Red"]

    static func color(of project: Project) -> NSColor { projectColors[project.colorIndex % projectColors.count] }

    static let card = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.065) : .white }
    static let cardBorder = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.09) : NSColor(white: 0, alpha: 0.09) }
    static let canvas = NSColor(name: nil) { $0.isDark ? NSColor(white: 0.11, alpha: 1) : NSColor(white: 0.955, alpha: 1) }
    static let well = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.04) }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSImage {
    static func symbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .medium, color: NSColor? = nil) -> NSImage {
        var configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        if let color { configuration = configuration.applying(.init(paletteColors: [color])) }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) ?? NSImage()
    }

    static func dot(_ color: NSColor, diameter: CGFloat = 10) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { bounds in
            color.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: (16 - diameter) / 2, dy: (16 - diameter) / 2)).fill()
            return true
        }
    }
}

extension NSTextField {
    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, lines: Int = 1) -> NSTextField {
        let label = lines == 1 ? NSTextField(labelWithString: text) : NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.maximumNumberOfLines = lines
        label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

extension NSView {
    func pin(_ child: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A rounded, theme-aware background.
class PanelView: FlippedView {
    var fill: NSColor { didSet { needsDisplay = true } }
    var stroke: NSColor? { didSet { needsDisplay = true } }
    var radius: CGFloat

    init(fill: NSColor = Theme.well, stroke: NSColor? = nil, radius: CGFloat = 12) {
        self.fill = fill
        self.stroke = stroke
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderColor = stroke?.cgColor
        layer?.borderWidth = stroke == nil ? 0 : 1
    }
}

func shortDate(_ date: Date) -> String {
    let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
    if Date.now.timeIntervalSince(date) < 86_400 * 6 { return date.formatted(.relative(presentation: .named, unitsStyle: .narrow)) }
    return date.formatted(sameYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
}
