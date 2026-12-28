import AppKit

final class Preferences: NSWindowController {
    static let birdKey = "birdDirectory"
    static let profileKey = "chromeProfile"
    static let defaultBird = "~/code/3rd/bird"

    private let birdField = NSTextField()
    private let profileField = NSTextField()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 170), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Settings"
        super.init(window: window)
        birdField.placeholderString = Self.defaultBird
        birdField.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values.\(Self.birdKey)", options: [.continuouslyUpdatesValue: true, .nullPlaceholder: Self.defaultBird])
        profileField.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values.\(Self.profileKey)", options: [.continuouslyUpdatesValue: true, .nullPlaceholder: "Default"])
        birdField.widthAnchor.constraint(equalToConstant: 250).isActive = true
        let choose = CallbackButton(symbol: "folder", title: "Choose…") { [weak self] _ in self?.chooseBird() }
        let grid = NSGridView(views: [
            [NSTextField.label("bird folder:"), birdField, choose],
            [NSTextField.label("Chrome profile:"), profileField, NSGridCell.emptyContentView],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 12
        window.contentView?.pin(grid, insets: NSEdgeInsets(top: 28, left: 24, bottom: 28, right: 24))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func chooseBird() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard let window else { return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let path = panel.url?.path { UserDefaults.standard.set(path, forKey: Self.birdKey) }
        }
    }
}
