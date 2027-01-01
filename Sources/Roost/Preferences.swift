import AppKit

final class Preferences: NSWindowController {
    nonisolated static let profileKey = "chromeProfile"

    nonisolated static var chromeProfile: String? {
        UserDefaults.standard.string(forKey: profileKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    private let profileField = NSTextField()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 80), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Settings"
        super.init(window: window)
        profileField.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values.\(Self.profileKey)", options: [.continuouslyUpdatesValue: true, .nullPlaceholder: "Default"])
        profileField.widthAnchor.constraint(equalToConstant: 250).isActive = true
        let grid = NSGridView(views: [
            [NSTextField.label("Chrome profile:"), profileField],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        window.contentView?.pin(grid, insets: NSEdgeInsets(top: 28, left: 24, bottom: 28, right: 24))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }
}
