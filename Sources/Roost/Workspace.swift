import AppKit
import RoostCore

enum CardStyle: Int { case cards, list }

struct SyncState {
    var isRunning = false
    var imported = 0
    var problem: String?
}

/// What the window is showing, and every action that changes the library.
@MainActor
final class Workspace {
    static let resultsChanged = Notification.Name("RoostResultsChanged")
    static let selectionChanged = Notification.Name("RoostSelectionChanged")
    static let syncChanged = Notification.Name("RoostSyncChanged")
    static let styleChanged = Notification.Name("RoostStyleChanged")

    let library: Library
    let dataDirectory: URL
    let undoManager = UndoManager()
    var askForAccess: (String) -> Void = { _ in }
    var showToast: (String, _ canUndo: Bool) -> Void = { _, _ in }

    var scope = Scope.inbox {
        didSet {
            guard scope != oldValue else { return }
            selection = []
            refresh()
        }
    }
    var search = "" { didSet { if search != oldValue { refresh() } } }
    var kinds: Set<Kind> = [] { didSet { refresh() } }
    var order = Order.newest {
        didSet {
            if order == .shuffled { seed = .random(in: 0 ... .max) }
            refresh()
        }
    }
    var style = CardStyle(rawValue: UserDefaults.standard.integer(forKey: "cardStyle")) ?? .cards {
        didSet {
            UserDefaults.standard.set(style.rawValue, forKey: "cardStyle")
            post(Self.styleChanged)
        }
    }
    var selection: [String] = [] { didSet { if selection != oldValue { post(Self.selectionChanged) } } }

    private(set) var results: [Bookmark] = []
    private(set) var sync = SyncState() { didSet { post(Self.syncChanged) } }
    private var seed: UInt64 = 0
    private var syncTask: Task<Void, Never>?

    init(library: Library, dataDirectory: URL) {
        self.library = library
        self.dataDirectory = dataDirectory
        undoManager.groupsByEvent = false
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Library.didChange, object: library)
        refresh()
    }

    @objc private func refresh() {
        if case .project(let id) = scope, library.project(id) == nil { scope = .inbox }
        results = library.results(in: scope, search: search, kinds: kinds, order: order, seed: seed)
        post(Self.resultsChanged)
        if let error = library.writeError { showToast("Couldn’t save: \(error.localizedDescription)", false) }
    }

    private func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: self) }

    var isFiltering: Bool { !search.isEmpty || !kinds.isEmpty }

    func title(of scope: Scope) -> String {
        switch scope {
        case .inbox: "Inbox"
        case .reading: "To Read"
        case .sharing: "To Share"
        case .person(let name): "For \(name)"
        case .project(let id): library.project(id)?.name ?? "Project"
        case .all: "All Bookmarks"
        case .finished: "Done"
        }
    }

    // MARK: Filing

    private func perform(_ message: String, on ids: [String], _ change: (inout Curation) -> Void) {
        guard !ids.isEmpty else { return }
        let before = library.curate(ids, change)
        guard before != library.snapshot(ids) else { return }
        registerUndo(before)
        showToast(ids.count == 1 ? message : "\(message) · \(ids.count) bookmarks", true)
    }

    private func registerUndo(_ states: [String: Curation]) {
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { workspace in
            let current = workspace.library.snapshot(Array(states.keys))
            workspace.library.restore(states)
            workspace.registerUndo(current)
            let restored = workspace.results.map(\.id).filter { states[$0] != nil }
            if !restored.isEmpty { workspace.selection = restored }
        }
    }

    func toggleReading(_ ids: [String]) {
        let isQueued = ids.allSatisfy { library.curation($0).reading == .queued }
        perform(isQueued ? "Removed from To Read" : "Added to To Read", on: ids) { $0.reading = isQueued ? .none : .queued }
    }

    func queueShare(_ ids: [String], with person: String?) {
        perform(person.map { "Saved to share with \($0)" } ?? "Added to To Share", on: ids) { $0.queueShare(with: person) }
    }

    func removePerson(_ person: String, from ids: [String]) {
        perform("Removed \(person)", on: ids) {
            $0.people.remove(person)
            if $0.people.isEmpty { $0.sharing = .none }
        }
    }

    func cancelShare(_ ids: [String]) { perform("Removed from To Share", on: ids) { $0.cancelShare() } }
    func markShared(_ ids: [String]) { perform("Marked as shared", on: ids) { $0.sharing = .done } }

    func toggle(_ project: Project, for ids: [String]) {
        let isMember = ids.allSatisfy { library.curation($0).projects.contains(project.id) }
        perform(isMember ? "Removed from \(project.name)" : "Added to \(project.name)", on: ids) {
            if isMember { $0.projects.remove(project.id) } else { $0.projects.insert(project.id) }
        }
    }

    /// Finishes whatever the current list is about; elsewhere, everything still pending.
    func finish(_ ids: [String], in context: Scope) {
        switch context {
        case .reading: perform("Marked as read", on: ids) { $0.reading = .done }
        case .sharing, .person: markShared(ids)
        case .finished:
            perform("Moved back", on: ids) {
                $0.archived = false
                if $0.reading == .done { $0.reading = .none }
                if $0.sharing == .done { $0.cancelShare() }
            }
        case .inbox, .project, .all:
            perform("Done", on: ids) {
                let hasPending = $0.reading == .queued || $0.sharing == .queued
                if $0.reading == .queued { $0.reading = .done }
                if $0.sharing == .queued { $0.sharing = .done }
                if !hasPending { $0.archived = true }
            }
        }
    }

    func setNote(_ note: String, for id: String) { library.curate([id]) { $0.note = note } }

    func drop(_ ids: [String], on scope: Scope) {
        switch scope {
        case .reading: perform("Added to To Read", on: ids) { $0.reading = .queued }
        case .sharing: queueShare(ids, with: nil)
        case .person(let name): queueShare(ids, with: name)
        case .project(let id):
            guard let project = library.project(id) else { return }
            perform("Added to \(project.name)", on: ids) { $0.projects.insert(id) }
        case .finished: finish(ids, in: .all)
        case .inbox, .all: break
        }
    }

    // MARK: Links

    func open(_ ids: [String]) { ids.prefix(10).compactMap(library.bookmark).forEach { NSWorkspace.shared.open($0.webURL) } }

    func openLink(_ ids: [String]) {
        guard let bookmark = ids.first.flatMap(library.bookmark) else { return }
        NSWorkspace.shared.open(bookmark.links.first?.url ?? bookmark.webURL)
    }

    func copyLinks(_ ids: [String]) {
        let links = ids.compactMap(library.bookmark).map(\.webURL.absoluteString)
        guard !links.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
        showToast(links.count == 1 ? "Link copied" : "\(links.count) links copied", false)
    }

    // MARK: Sync

    private func birdDirectory(besides script: URL) -> URL {
        guard let chosen = UserDefaults.standard.string(forKey: Preferences.birdKey), !chosen.isEmpty else {
            return script.deletingLastPathComponent().appending(path: "node_modules/@steipete/bird")
        }
        return URL(filePath: (chosen as NSString).expandingTildeInPath)
    }

    func stopSync() { syncTask?.cancel() }

    func startSync() {
        guard !sync.isRunning else { return }
        guard let script = Bundle.main.url(forResource: "bridge", withExtension: "mjs", subdirectory: "bridge") else {
            sync.problem = "The app bundle is incomplete. Rebuild it with scripts/build.sh."
            return
        }
        let profile = UserDefaults.standard.string(forKey: Preferences.profileKey).flatMap { $0.isEmpty ? nil : $0 }
        let source = BirdSource(birdDirectory: birdDirectory(besides: script), bridgeScript: script, cacheDirectory: dataDirectory, chromeProfile: profile)
        sync = SyncState(isRunning: true)
        syncTask = Task {
            do {
                let count = try await Syncer.sync(library, from: source) { self.sync.imported = $0 }
                sync = SyncState()
                if count > 0 { showToast(count == 1 ? "1 new bookmark" : "\(count.formatted()) new bookmarks", false) }
            } catch {
                sync = SyncState(problem: error.localizedDescription)
                if error as? SyncProblem == .accessDenied { askForAccess(error.localizedDescription) }
            }
        }
    }
}
