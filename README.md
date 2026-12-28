# Roost

A native macOS (AppKit) app for organizing X bookmarks. It fetches them with [bird](https://github.com/jawond/bird) and the X login in your browser. Everything you organize is stored locally.

```sh
scripts/build.sh          # builds build/Roost.app
open build/Roost.app
```

Needs macOS 15+, Node, and a built copy of bird in `~/code/3rd/bird` (change it in Settings).

### Permission to sync

macOS blocks new apps from reading browser data. When Roost asks, add it under **System Settings › Privacy & Security › Full Disk Access** and reopen it. The app is ad-hoc signed, so macOS may ask again after a rebuild.

If sync says macOS didn’t answer, a permission prompt is waiting or macOS’s privacy service is stuck. If no prompt is open, restart the Mac. Reading `~/Desktop` from a terminal hangs too when the service is stuck.

## How it works

A bookmark can be **to read**, **to share** (optionally with someone), and in any number of **projects**, all at once. The **Inbox** is everything with none of these.

| Key | Action | Key | Action |
| --- | --- | --- | --- |
| `R` | Read later | `J` `K` / arrows | Move (⇧ extends) |
| `S` | Save to share | `O` / `L` | Open on X / open the link |
| `⇧S` | Send now | `Space` | Play video or enlarge picture |
| `P` | Add to project | `N` | Write a note |
| `E` | Done | `T` | Triage the Inbox one by one |
| `Z` / `⇧Z` | Undo / redo | `/` · `⌘K` · `?` | Search · go to · all shortcuts |

Search understands `from:name`, `has:video`, `has:image`, `has:link`, `has:note`, `is:long` and `"exact phrases"`.
Right-click a project to rename it, recolor it, or export it as Markdown.

## Code

- `bridge/`: Node script that runs bird's bookmark client and streams simplified posts as NDJSON.
- `Sources/RoostCore/`: library (SQLite), search, sync, project suggestions, grid geometry. No UI.
- `Sources/Roost/`: the app.
- `scripts/check.sh`: compiles, runs all tests, bundles `build/Roost-debug.app`. Debug builds accept `ROOST_TOUR` (see `UITour.swift`) for scripted UI checks, and all builds accept `ROOST_HOME` for a separate library.

Data lives in `~/Library/Application Support/Roost/library.sqlite`.
