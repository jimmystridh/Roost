import AppKit
import RoostCore
import UniformTypeIdentifiers

/// Actions that need to ask something first: pickers, menus, sharing and export.
@MainActor
final class BookmarkActions: NSObject, @preconcurrency NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private let workspace: Workspace
    private unowned let window: NSWindow
    private var beingShared: [String] = []

    init(workspace: Workspace, window: NSWindow) {
        self.workspace = workspace
        self.window = window
    }

    private var library: Library { workspace.library }

    func perform(_ action: CardAction, on ids: [String], in scope: Scope? = nil) {
        guard !ids.isEmpty else { return }
        switch action {
        case .read: workspace.toggleReading(ids)
        case .share: pickPerson(for: ids)
        case .project: pickProject(for: ids)
        case .finish: workspace.finish(ids, in: scope ?? workspace.scope)
        }
    }

    // MARK: Pickers

    private func subject(_ ids: [String]) -> String {
        ids.count == 1 ? "1 bookmark" : "\(ids.count) bookmarks"
    }

    func pickProject(for ids: [String]) {
        let suggestions = library.suggestedProjects(for: ids)
        Palette.present(over: window, title: "Add \(subject(ids)) to a project", placeholder: "Find or create a project") { [workspace] query in
            let matches = suggestions.filter { query.isEmpty || $0.project.name.foldedForSearch.contains(query.foldedForSearch) }
            var rows = matches.map { project, isStrong in
                Palette.Row(icon: .dot(Theme.color(of: project)), title: project.name, detail: isStrong ? "Suggested" : "",
                            isChecked: ids.allSatisfy { workspace.library.curation($0).projects.contains(project.id) }) {
                    workspace.toggle(project, for: ids)
                }
            }
            if !query.isEmpty, !matches.contains(where: { $0.project.name.foldedForSearch == query.foldedForSearch }) {
                rows.append(Palette.Row(icon: .symbol("plus.circle.fill", color: .controlAccentColor), title: "Create “\(query)”") {
                    if let project = workspace.library.createProject(named: query) { workspace.toggle(project, for: ids) }
                })
            }
            return rows
        }
    }

    func pickPerson(for ids: [String]) {
        let people = library.people
        let isQueued = ids.allSatisfy { library.curation($0).sharing == .queued }
        Palette.present(over: window, title: "Save \(subject(ids)) to share", placeholder: "Who would like this?") { [workspace] query in
            let matches = people.filter { query.isEmpty || $0.foldedForSearch.contains(query.foldedForSearch) }
            var rows: [Palette.Row] = []
            if query.isEmpty {
                rows.append(isQueued
                    ? Palette.Row(icon: .symbol("xmark.circle", color: .secondaryLabelColor), title: "Don’t share") { workspace.cancelShare(ids) }
                    : Palette.Row(icon: .symbol("paperplane", color: Theme.sharing), title: "Decide who later") { workspace.queueShare(ids, with: nil) })
            }
            rows += matches.map { person in
                let isChecked = ids.allSatisfy { workspace.library.curation($0).sharing == .queued && workspace.library.curation($0).people.contains(person) }
                return Palette.Row(icon: .symbol("person.crop.circle", color: Theme.sharing), title: person, isChecked: isChecked) {
                    isChecked ? workspace.removePerson(person, from: ids) : workspace.queueShare(ids, with: person)
                }
            }
            if !query.isEmpty, !matches.contains(where: { $0.foldedForSearch == query.foldedForSearch }) {
                rows.append(Palette.Row(icon: .symbol("person.badge.plus", color: .controlAccentColor), title: "Share with “\(query)”") {
                    workspace.queueShare(ids, with: query)
                })
            }
            return rows
        }
    }

    func goTo() {
        let scopes: [(Scope, NSImage)] = [
            (.inbox, .symbol("tray", color: Theme.inbox)), (.reading, .symbol("book", color: Theme.reading)),
            (.sharing, .symbol("paperplane", color: Theme.sharing)),
        ] + library.projects.map { (.project($0.id), .dot(Theme.color(of: $0))) }
            + library.people.map { (.person($0), .symbol("person.crop.circle", color: Theme.sharing)) }
            + [(.all, .symbol("square.stack")), (.finished, .symbol("checkmark.circle", color: Theme.done))]
        Palette.present(over: window, title: "Go to", placeholder: "List, project or person") { [workspace] query in
            scopes.filter { query.isEmpty || workspace.title(of: $0.0).foldedForSearch.contains(query.foldedForSearch) }.map { scope, icon in
                Palette.Row(icon: icon, title: workspace.title(of: scope), detail: workspace.library.count(in: scope).formatted()) { workspace.scope = scope }
            }
        }
    }

    // MARK: Sending

    func send(_ ids: [String], from view: NSView) {
        let urls = ids.compactMap(library.bookmark).map(\.webURL)
        guard !urls.isEmpty else { return }
        beingShared = ids
        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = self
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
        workspace.markShared(beingShared)
        beingShared = []
    }

    // MARK: Projects

    func createProject() {
        ask("New Project", button: "Create", value: "") { [workspace] name in
            if let project = workspace.library.createProject(named: name) { workspace.scope = .project(project.id) }
        }
    }

    private func ask(_ title: String, button: String, value: String, then: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: value)
        field.placeholderString = "Name"
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            if response == .alertFirstButtonReturn, !name.isEmpty { then(name) }
        }
    }

    func fillProjectMenu(_ menu: NSMenu, _ project: Project) {
        menu.addItem(ActionItem("Rename…", symbol: "pencil") { [self] in
            ask("Rename Project", button: "Rename", value: project.name) { [workspace] name in
                var renamed = project
                renamed.name = name
                workspace.library.update(renamed)
            }
        })
        let colors = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        colors.submenu = NSMenu()
        for (index, name) in Theme.projectColorNames.enumerated() {
            var recolored = project
            recolored.colorIndex = index
            let item = ActionItem(name) { [workspace] in workspace.library.update(recolored) }
            item.image = .dot(Theme.color(of: recolored))
            item.state = project.colorIndex % Theme.projectColorNames.count == index ? .on : .off
            colors.submenu?.addItem(item)
        }
        menu.addItem(colors)
        menu.addItem(.separator())
        menu.addItem(ActionItem("Copy as Markdown", symbol: "doc.on.doc") { [self] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(markdown(project), forType: .string)
            workspace.showToast("Copied \(project.name) as Markdown", false)
        })
        menu.addItem(ActionItem("Export as Markdown…", symbol: "square.and.arrow.up") { [self] in export(project) })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Delete Project…", symbol: "trash") { [self] in delete(project) })
    }

    private func markdown(_ project: Project) -> String {
        Markdown.document(title: project.name, bookmarks: library.results(in: .project(project.id)), library: library)
    }

    private func export(_ project: Project) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = project.name.replacingOccurrences(of: "/", with: "-") + ".md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try markdown(project).write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    private func delete(_ project: Project) {
        let count = library.count(in: .project(project.id))
        let alert = NSAlert()
        alert.messageText = "Delete “\(project.name)”?"
        alert.informativeText = count == 0 ? "The project is empty." : "Its \(count) bookmarks stay in your library. Any without another place go back to the Inbox. You can’t undo this."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [workspace] response in
            if response == .alertFirstButtonReturn { workspace.library.deleteProject(project.id) }
        }
    }

    // MARK: Card menu

    func contextMenu(for id: String) -> NSMenu {
        let ids = workspace.selection
        let menu = NSMenu()
        let isQueued = ids.allSatisfy { library.curation($0).reading == .queued }
        menu.addItem(ActionItem(isQueued ? "Remove from To Read" : "Read Later", symbol: "book") { [self] in perform(.read, on: ids) })
        menu.addItem(ActionItem("Save to Share…", symbol: "paperplane") { [self] in perform(.share, on: ids) })
        menu.addItem(ActionItem("Add to Project…", symbol: "folder.badge.plus") { [self] in perform(.project, on: ids) })
        menu.addItem(ActionItem(workspace.scope == .finished ? "Move Back" : "Done", symbol: "checkmark") { [self] in perform(.finish, on: ids) })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Open on X", symbol: "safari") { [workspace] in workspace.open(ids) })
        if let link = library.bookmark(id)?.links.first {
            menu.addItem(ActionItem("Open \(link.host)", symbol: "link") { [workspace] in workspace.openLink([id]) })
        }
        menu.addItem(ActionItem(ids.count == 1 ? "Copy Link" : "Copy \(ids.count) Links", symbol: "doc.on.doc") { [workspace] in workspace.copyLinks(ids) })
        if let author = library.bookmark(id)?.author {
            let theirs = workspace.results.filter { $0.author.username == author.username }.map(\.id)
            if theirs.count > 1 {
                menu.addItem(.separator())
                menu.addItem(ActionItem("Select All \(theirs.count) from @\(author.username)", symbol: "person") { [workspace] in workspace.selection = theirs })
            }
        }
        return menu
    }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, symbol: String? = nil, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        image = symbol.map { .symbol($0) }
    }

    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
