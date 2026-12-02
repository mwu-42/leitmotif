# leitmotif

The owner's own Messages app: their iMessages on their Mac and their Windows PC, organised into
**clusters** (named groupings of chats, shown side by side, each chat marked when it has new messages).
It reads Messages' own database and sends through Messages itself, as BlueBubbles does, without any
Private API. It's integrable with Oyl (the owner's notch app at `~/Oyl`) the way toyl is.

## Build and check (never on screen)

```bash
./test.sh                # the headless checks, on a synthetic chat.db made in the test (fails if it doesn't compile)
./build.sh --no-install  # just build/leitmotif.app
./build.sh               # build, install ~/Applications/leitmotif.app, link ~/.local/bin/leitmotif
                         # (stops, without installing, while leitmotif is running)
./build.sh --replace     # install over a running leitmotif: quits it and reopens it behind your work
```

```bash
# the window, drawn offscreen from a made-up world (no Dock icon, no window, no Contacts, no sending):
./test.sh && export LEITMOTIF_HOME=/tmp/lm LEITMOTIF_CHATDB=/tmp/lm/chat.db
build/test/leitmotif-tests --demo          # a synthetic chat.db and three clusters in /tmp/lm
leitmotif __snapshot /tmp/b.png [clusters|settings|intro|add:<n>|chat:<n>|notch|notch-popped|notch-open|notch-spread|notch-drag|notch-drop] [dark] [contacts] [swiped] [narrow]
leitmotif __snapshot /tmp/w.png web|web-chat [dark]   # the PC page: the real server on 127.0.0.1, a web view paired through the real route
```

- The PC page listens on the tailnet IPv4 only (`WebController`, port 47670 exactly), never on all
  interfaces. Try it only on 127.0.0.1 with scratch data (`__snapshot web`, or the tests); never print the
  tailnet address or name it finds.

- Build with the command line tools' `swiftc` only. No Xcode project, no packages. For a quick compile
  check that installs nothing: `mkdir -p build/check && swiftc -Onone -j "$(sysctl -n hw.ncpu)" -swift-version 5
  -parse-as-library -target "$(uname -m)-apple-macos26.0" $(find Sources -name '*.swift') -o build/check/leitmotif`.
- **Install right away (on the owner's Mac).** The owner wants every change that builds and passes `./test.sh`
  installed at once, without asking: `./build.sh --replace` (it quits a running leitmotif and reopens it in
  the background). On anyone else's Mac, ask before `--replace` quits a running leitmotif.
- **Never open, relaunch or activate leitmotif yourself** otherwise (no `open`, no `osascript … activate`, no running
  the app binary without a subcommand). Ask the owner first. Check the look offscreen with `__snapshot`
  and the logic with `./test.sh`.
- **Never run `leitmotif clusters` (or read `clusters.json` or `leitmotif.json`) without a scratch
  `LEITMOTIF_HOME`**: the real ones hold the owner's contacts' names.
- The notch's springs can't be seen offscreen: `__snapshot` draws each state (above); how it moves is checked
  on screen, by the owner. It must never draw over Messages' window
  (its window's right edge is Messages' left edge).
- They were called boards before: `leitmotif boards` is still an alias, and leitmotif.json (leitmotif's own)
  keeps them under `boards` on disk, so an older build still reads them. The PC page's /api/state carries
  `boards` too, and its page version, so a page left open across a new build reloads itself.
- SwiftUI: write `@Local`, not `@State` (in the macOS 26 SDK `@State` is a macro whose plugin only ships with
  Xcode). Use a plain `VStack` in lists, not `LazyVStack`, which can freeze on macOS 26 (toyl's finding).

## How it's built

- `Sources/Core` (no AppKit; what the tests build):
  - `Messages.swift`: reads `chat.db` read-only, each call opening and closing it; `TypedStream.swift`
    reads `attributedBody`; `Names.swift` matches numbers to contacts and names chats.
  - `Library.swift`: the model the app, the PC page and the tests share: clusters, chats, sending, the snapshot.
  - `Store.swift` (`leitmotif.json`, paths, ids), `Snapshot.swift` (`clusters.json`, what Oyl reads).
  - `Sender.swift` (AppleScript plans, with `DryRun`), `Spawn.swift` (runs a program with its arguments
    byte for byte), `Attachments.swift` (kinds, safe names, small photos), `Updates.swift` (is this copy of
    the source behind the branch it follows: `git fetch`, then a count).
- `Sources/App`: `Main.swift` (the app, or a subcommand), `App.swift`, the window (`Views.swift`), the reply
  sheet (`ChatView.swift`), the notch on Messages' window (`Panel.swift`) and rearranging it by dragging
  (`Rearrange.swift`), leitmotif's mark in the menu bar (`MenuBar.swift`), Messages' list scrolled to a chat
  (`MessagesSidebar.swift`, through Accessibility), the clusters' window docked over that list
  (`SidebarDock.swift`), `Osascript.swift` (the real runner), `Picture.swift`
  (offscreen pictures).
- `Sources/CLI`: `leitmotif clusters [--json]`.
- `Sources/PC` and `Sources/App/PC`: the PC page (its server, routes, page, attachments for the browser, the
  library as its backend; its controller and offscreen picture). `./build.sh --without pc` leaves both folders
  out and sets `LEITMOTIF_NO_PC` (guarding the few places the app reaches the PC page); `--without oyl` sets
  `LEITMOTIF_NO_OYL` (no clusters.json written; the command says so). The choice is kept in `.leitmotif-build`
  (not committed). `./test.sh` always builds everything. After touching any of it, compile all four
  variants (full, no pc, no oyl, neither).
- `Tests/`: `Synthetic.swift` makes the made-up `chat.db`; `Tests.swift` holds the checks.

## Rules

- **Privacy.**
  - Message text, names and numbers never leave the owner's own devices, and go only over the tailnet.
  - Never log them: log ids and counts. Chat ids are opaque (a salted hash), so they're safe to log.
  - Never print or commit the owner's Tailscale IP, MagicDNS name, the PC page's pairing code or keys,
    or their email. Don't print what `Tailnet.address()` or `Tailnet.dnsName()` return in anything whose
    output you'll see.
  - Never read the real `~/Library/Messages/chat.db` while working on this; it's private.
- **Tests run headless.**
  - On a **synthetic** SQLite database built in the test, never the real `chat.db`.
  - Never send a message from a test: the send path has a dry run that returns the AppleScript (and
    its arguments) it would run.
  - Tests must not trigger permission prompts: no Contacts store, no Apple events, no osascript. The test
    binary is built from `Sources/Core` and `Tests/` only, so the Contacts reader and the real runner
    (`Sources/App`) aren't in it at all; sending goes through `DryRun`. It runs only with a scratch
    `LEITMOTIF_HOME` in a temporary folder (which it empties first).
  - Test the web routes by calling them directly (or a server on 127.0.0.1), never on the tailnet.
- **Hands off the owner's other things.**
  - Don't edit anything in `~/Oyl` or `~/toyl`.
  - Never launch, relaunch or activate Oyl or toyl.
  - Ask the owner before launching leitmotif on their screen the first time, and before granting it
    any permission.
- Don't change macOS security settings. Never turn SIP off. No Private API (it needs SIP off), so
  no reactions, edits, unsending, typing indicators or marking as read.

## The repo and pushing

These are the owner's rules for this repo; on a fork, follow its owner's.

- The GitHub repo is **public** (the owner made it so). It's still never to hold anything of their messages.
- Never commit a `chat.db`, an export, contacts, or test data made from real messages.
- Work on `dev`; keep `main` a fast-forward of it. After each piece of work that builds and passes
  its tests: commit to `dev` and push, then
  `git checkout main && git merge --ff-only dev && git push && git checkout dev`.
- Commit often. Commit messages are **all lower case** and detailed: a first line saying what
  changed, then a bulleted body of what and why.
- Scan each diff for secrets before committing: tailnet addresses (`100.64.0.0/10`), `ts.net`
  names, `@` addresses, codes and keys.
- In replies to the owner, put 📦 after a commit, with its short hash.
- **Versions.** The version is `CFBundleShortVersionString` in `Info.plist` (shown beside the name in the
  window, and in Settings); build.sh writes in the commit and the source folder (`LeitmotifCommit`,
  `LeitmotifSource`). A release is a tag on `main`, `v<version>` (`git tag v1.1 && git push origin v1.1`),
  after raising the version. People are told of updates by commits on the branch their copy follows, not by
  tags: at most once a week by itself, or when they press Check Now; `./build.sh --update` takes them in.
- Keep `README.md` short: an install guide for agents first, then a few lines on what it does (the owner's
  wish, 2026-11-30). How things work in detail belongs in code comments and here, not there.

## Oyl

Oyl reads leitmotif's snapshot (see `docs/oyl-integration.md`). **Every change to that surface**
(the snapshot file's format, `leitmotif clusters --json`'s output, ports, the pairing code) gets a new
numbered entry in `docs/oyl-changes.md` in the same commit: what changed and what Oyl should do.
Entries are never renumbered or rewritten; a correction is a new entry. Keep
`docs/oyl-integration.md` true too. Never edit `~/Oyl` from here.
