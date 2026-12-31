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

This builds Roost and opens it with the bookmarks you see here, in a library of its own. You need macOS 15 or later, Xcode 16 or later, and Node 22 or later.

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
2. Allow Roost under **System Settings › Privacy & Security › Full Disk Access**, then reopen it. macOS protects browser data, and this is the setting that lets Roost read your X login.
3. Press `⌘R`. The first import fetches your whole history and continues where it stopped if it's interrupted. After that, Roost checks for new bookmarks when you open it or switch back to it, at most every half hour.

**Before you do:**

- Full Disk Access is a broad permission. Roost uses it only to find your X login, but the code is here if you want to check.
- Roost isn't made by or connected to X. It fetches bookmarks the way the website does, through [bird](https://www.npmjs.com/package/@steipete/bird), and not through X's official API. X can change that at any time and may not approve of it.
- The app is signed locally, so macOS may ask for the permission again after you rebuild it.

<details>
<summary><b>If syncing doesn't work</b></summary>

| Roost says | What to do |
| --- | --- |
| macOS is keeping Roost from reading your login | Allow Full Disk Access as above. If Roost is already listed, remove it, add it again and reopen Roost. |
| macOS didn't answer | Answer any open permission prompt. If there isn't one, restart your Mac. |
| Couldn't read your X login | Sign in to x.com in your browser. If you use another Chrome profile, enter its folder name in Settings, such as `Profile 1`. |
| X is rate-limiting requests | Wait about 15 minutes and sync again. |
| Node.js wasn't found | Roost looks for Node from Homebrew, the nodejs.org installer, fnm and Volta. `brew install node` works. |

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

[**jimmystridh/bird**](https://github.com/jimmystridh/bird) is a fork of bird for the command line, and for scripts and coding agents. It adds a `bookmarks` command, updates search, mentions and threads for X's new web client, and can translate posts into English.

```sh
git clone https://github.com/jimmystridh/bird.git
cd bird
pnpm install && pnpm run binary   # needs pnpm and Bun
./bird bookmarks -n 50 --json
```

It's a separate tool: Roost comes with its own copy of bird, so you don't need the fork to use the app.

## Under the hood

Roost is written in Swift and AppKit, without any Swift packages. A small Node script runs bird and hands the bookmarks to the app.

| Folder | What's in it |
| --- | --- |
| `Sources/Roost` | The app |
| `Sources/RoostCore` | Library, search, sync, project suggestions and grid layout, with no UI |
| `bridge` | The Node script. `scripts/build.sh` bundles it with bird 0.8.0. Settings can point to another copy, as long as it's built from the 0.8 series. |
| `demo` | The made-up bookmarks, and the script that draws their pictures |

```sh
scripts/check.sh         # build and run all tests (needs ag: brew install the_silver_searcher)
scripts/build.sh debug   # build/Roost-debug.app, with its own settings
scripts/screenshots.sh   # retake the pictures in this README (needs cwebp: brew install webp)
```

Set `ROOST_HOME` to a folder to run Roost with a separate library.

## Thanks and license

Thanks to Peter Steinberger for the original [bird](https://www.npmjs.com/package/@steipete/bird), which does the talking to X. It's under the MIT license, and so is Roost: see [LICENSE](LICENSE).
