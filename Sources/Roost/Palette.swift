import AppKit

/// A keyboard-first picker: type to narrow, arrows to move, Return to choose.
final class Palette: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    struct Row {
        var icon: NSImage
        var title: String
        var detail = ""
        var isChecked = false
        var action: () -> Void
    }

    private static var current: Palette?
    static var isOpen: Bool { current != nil }

    private let rows: (String) -> [Row]
    private var shown: [Row] = []
    private let field = NSTextField()
    private let table = NSTableView()

    static func present(over window: NSWindow, title: String, placeholder: String, rows: @escaping (String) -> [Row]) {
        current?.dismiss()
        let palette = Palette(title: title, placeholder: placeholder, rows: rows)
        current = palette
        let frame = window.frame
        palette.setFrameOrigin(NSPoint(x: frame.midX - palette.frame.width / 2, y: frame.maxY - palette.frame.height - min(150, frame.height * 0.18)))
        window.addChildWindow(palette, ordered: .above)
        palette.makeKeyAndOrderFront(nil)
        palette.makeFirstResponder(palette.field)
    }

    private init(title: String, placeholder: String, rows: @escaping (String) -> [Row]) {
        self.rows = rows
        super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 380), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        delegate = self

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        contentView = background

        let heading = NSTextField.label(title, size: 11, weight: .semibold, color: .secondaryLabelColor)
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: 19)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        let divider = NSBox()
        divider.boxType = .separator

        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 34
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(choose)
        table.refusesFirstResponder = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true

        for child in [heading, field, divider, scroll] {
            child.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(child)
            let inset: CGFloat = child === scroll || child === divider ? 0 : 18
            child.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: inset).isActive = true
            child.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -inset).isActive = true
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: background.topAnchor, constant: 14),
            field.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 5),
            divider.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 11),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -6),
        ])
        reloadRows()
    }

    override var canBecomeKey: Bool { true }

    private func reloadRows() {
        shown = rows(field.stringValue.trimmingCharacters(in: .whitespaces))
        table.reloadData()
        select(0)
    }

    private func select(_ row: Int) {
        guard shown.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func choose() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard shown.indices.contains(row) else { return }
        let action = shown[row].action
        dismiss()
        action()
    }

    private func dismiss() {
        guard Self.current === self else { return }
        Self.current = nil
        let owner = parent
        owner?.removeChildWindow(self)
        orderOut(nil)
        owner?.makeKey()
    }

    func windowDidResignKey(_ notification: Notification) { dismiss() }
    override func cancelOperation(_ sender: Any?) { dismiss() }
    func controlTextDidChange(_ notification: Notification) { reloadRows() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveDown): select(table.selectedRow + 1)
        case #selector(moveUp): select(table.selectedRow - 1)
        case #selector(insertNewline): choose()
        case #selector(cancelOperation): dismiss()
        default: return false
        }
        return true
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { AccentRowView() }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let content = shown[row]
        let icon = NSImageView(image: content.icon)
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let title = NSTextField.label(content.title, size: 14)
        title.setContentHuggingPriority(.init(1), for: .horizontal)
        let detail = NSTextField.label(content.detail, size: 11.5, color: .secondaryLabelColor)
        detail.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let check = NSImageView(image: content.isChecked ? .symbol("checkmark", size: 12, weight: .bold) : NSImage())
        let stack = NSStackView(views: [icon, title, detail, check])
        let cell = NSTableCellView()
        cell.textField = title
        cell.pin(stack, insets: NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 8))
        return cell
    }
}

/// Keeps the accent highlight while the keyboard focus stays in the search field.
private final class AccentRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}
