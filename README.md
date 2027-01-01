# Roost

**A home for your X bookmarks.** Roost is a native Mac app that turns an endless pile of bookmarks into things to read, things to share and projects you're collecting for.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/inbox-dark.webp">
  <img src="docs/inbox-light.webp" alt="The Roost inbox: a sidebar with lists, people and projects, a grid of bookmark cards, and the selected bookmark in full on the right">
</picture>

- **One bookmark, many places.** It can be to read, saved for a friend and part of three projects at the same time. Whatever you haven't filed yet stays in the Inbox.
- **Made for the keyboard.** File, search, undo and move around without touching the mouse.
- **Fast with thousands of bookmarks.** The whole library is searched as you type.
- **Yours.** Everything lives in one SQLite file on your Mac. Roost only reads from X and never changes or removes your bookmarks there.

*The people and posts in these pictures are made up.*

## Try it without an X account

```sh
git clone https://github.com/jimmystridh/Roost.git
cd Roost
scripts/demo.sh
```

This builds Roost and opens it with the bookmarks you see here, in a library of its own. You need macOS 15 or later and Xcode 16 or later.

## Clear the backlog

Press `T` to go through the Inbox one card at a time. Each arrow key is a decision, `Space` skips, and `Z` takes back the last one.

![Triage: a single bookmark in the middle of the window, with Done, Project, Share, Read and Skip below it](docs/triage.webp)

## Collect for a project

Press `P` and start typing to find a project or create one. Roost suggests projects that already hold similar bookmarks. Right-click a project to rename it, change its color or export it as Markdown.

![The project picker, suggesting "Cabin build" for a post about a cabin](docs/projects.webp)

## Remember who it was for

Press `S` to save something to share, for someone in particular if you like. Each person gets their own list, so everything is ready the next time you talk. `⇧S` sends it right away through the macOS share menu.

![The To Share list, with labels showing who each bookmark is for](docs/sharing.webp)

## Use it with your own bookmarks

```sh
scripts/build.sh
cp -R build/Roost.app /Applications/
open /Applications/Roost.app
```

1. Sign in to [x.com](https://x.com) in Chrome, Firefox or Safari. Roost uses that login.
2. Press `⌘R`. macOS protects browser data, so Roost asks for the folder that holds your X login. It's already selected: choose **Allow**.
3. Syncing starts by itself. The first import fetches your whole history and continues where it stopped if it's interrupted. After that, Roost checks for new bookmarks when you open it or switch back to it, at most every half hour.

**Before you do:**

- The folder you allow is your browser profile, which holds more than your X login. Roost only reads the cookies in it, and the code is here if you want to check.
- Roost isn't made by or connected to X. It fetches bookmarks the way the website does, and not through X's official API. X can change that at any time and may not approve of it.
- The app is signed locally, so macOS may ask for the permission again after you rebuild it.

<details>
<summary><b>If syncing doesn't work</b></summary>

| Roost says | What to do |
| --- | --- |
| macOS is keeping Roost from reading your login | Press `⌘R` and choose **Allow**. If that isn't enough, Roost opens **Files & Folders** in System Settings and shows you what to do there. |
| macOS can't open file dialogs | A network or cloud drive has probably stopped answering. Reconnect it or restart your Mac, then sync again. |
| macOS didn't answer | Answer any open permission prompt. If there isn't one, restart your Mac. |
| No X login found | Sign in to x.com in your browser. If you use another Chrome profile, enter its folder name in Settings, such as `Profile 1`. |
| X is rate-limiting requests | Wait about 15 minutes and sync again. |
| Chrome's X login is locked | Sync again and choose Always Allow when macOS asks about "Chrome Safe Storage". That key unlocks Chrome's cookies. |
| X has changed how bookmarks are fetched | Roost needs an update. Your library still works. |

</details>

## Shortcuts

| Key | Action | Key | Action |
| --- | --- | --- | --- |
| `R` | Read later | `J` `K` or arrows | Move (hold `⇧` to select more) |
| `S` | Save to share | `O` | Open on X |
| `⇧S` | Send now | `L` | Open the link |
| `P` | Add to project | `Space` | Play video or enlarge picture |
| `E` | Done | `N` | Write a note |
| `T` | Triage the Inbox | `/` | Search |
| `Z` `⇧Z` | Undo, redo | `⌘K` | Go to a list, project or person |

`?` shows them all in the app.

Search understands `from:name`, `has:video`, `has:image`, `has:link`, `has:note`, `is:long` and `"exact phrases"`, in any combination.

## Your data

Your library is in `~/Library/Application Support/Roost`. To back it up, quit Roost and copy that folder. Your lists, projects and notes exist only there, so syncing again can't bring them back.

Pictures are cached in `~/Library/Caches/se.roost.Roost`, which is safe to delete.

## Prefer the terminal?

[**jimmystridh/bird**](https://github.com/jimmystridh/bird) is a fork of [bird](https://www.npmjs.com/package/@steipete/bird) for the command line, and for scripts and coding agents. It adds a `bookmarks` command, updates search, mentions and threads for X's new web client, and can translate posts into English.

```sh
git clone https://github.com/jimmystridh/bird.git
cd bird
pnpm install && pnpm run binary   # needs pnpm and Bun
./bird bookmarks -n 50 --json
```

It's a separate tool, and you don't need it to use Roost.

## Under the hood

Roost is written in Swift and AppKit, with nothing else to install or bundle.

| Folder | What's in it |
| --- | --- |
| `Sources/Roost` | The app |
| `Sources/RoostCore` | Library, search, project suggestions and grid layout, with no UI. `XLogin.swift` finds your X login, `XClient.swift` fetches bookmarks with it. |
| `demo` | The made-up bookmarks, and the script that draws their pictures |

```sh
scripts/check.sh         # build and run all tests (needs ag: brew install the_silver_searcher)
scripts/build.sh debug   # build/Roost-debug.app, with its own settings
scripts/screenshots.sh   # retake the pictures in this README (needs cwebp: brew install webp)
```

Set `ROOST_HOME` to a folder to run Roost with a separate library.

## Thanks and license

How Roost talks to X comes from [bird](https://www.npmjs.com/package/@steipete/bird) by Peter Steinberger. Thank you! bird is under the MIT license ([NOTICE](NOTICE.md)), and so is Roost ([LICENSE](LICENSE)).
