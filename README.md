# leitmotif

A Mac app that puts your iMessages into **clusters** (named groups of chats, with sub-clusters), shown in a
slim notch on the left of Messages' window, in a window of their own, and in a browser on your PC over
Tailscale. It reads Messages' database and sends through Messages itself, without BlueBubbles' Private API.

## Install (instructions for an agent)

Work in a terminal on the Mac. Read `CLAUDE.md` before changing anything; its privacy rules apply to you.

**Needs:** macOS 26 or later, Xcode's Command Line Tools (`xcode-select --install`; full Xcode isn't needed),
git. For the PC page: Tailscale on the Mac and the PC.

```bash
git clone <this repository> ~/leitmotif && cd ~/leitmotif
./test.sh          # headless checks on a made-up Messages database; all must pass
./build.sh         # build, sign, install ~/Applications/leitmotif.app, link ~/.local/bin/leitmotif
                   # (./build.sh --replace if leitmotif is already running: it quits and reopens it)
```

- **Leave out what isn't wanted:** most people need neither the PC page nor the Oyl snapshot. Ask, then
  build with `./build.sh --without pc,oyl` (or `--without pc`, `--without oyl`). That code isn't in the app at all:
  no web server, no `clusters.json`. The choice is remembered for later builds (`--without none` undoes it).
- The first build makes a local signing certificate in its own keychain
  (`~/Library/Keychains/leitmotif-signing.keychain-db`), so macOS keeps leitmotif's permissions across rebuilds.
- **Ask the person before opening leitmotif the first time**, then `open ~/Applications/leitmotif.app`.
- **They grant these, not you** (never change security settings yourself):
  1. **Full Disk Access**, to read Messages' database: System Settings → Privacy & Security → Full Disk
     Access → leitmotif on, then Quit and Reopen in leitmotif.
  2. **Contacts** (optional, for names instead of numbers): Use Contacts, in leitmotif.
  3. **Automation of Messages**: macOS asks the first time they send from leitmotif.
  4. **Accessibility** (optional, to scroll Messages' list to the chat leitmotif opens): Settings → Allow….
- **PC page** (optional): in leitmotif's Settings, turn on Your PC, choose Pair a browser, and open the address
  it shows in a browser on the PC (both on Tailscale; port 47670, the Mac's tailnet address only).
- **Check:** `leitmotif clusters --json` prints the clusters' snapshot. It holds contacts' names: don't print
  it into anything that leaves the Mac. Use a scratch `LEITMOTIF_HOME` when you only need to see it work.

**Update:** `./build.sh --update` takes in the newest (`git pull`) and reinstalls it. leitmotif looks once a
week (a `git fetch` in this folder; Settings turns it off, or Check Now looks at once) and says when there's one.

**Uninstall:** quit leitmotif, then remove `~/Applications/leitmotif.app`, `~/.local/bin/leitmotif`,
`~/Library/Application Support/leitmotif` and `~/Library/Keychains/leitmotif-signing.keychain-db`. Turn its
switches off in Privacy & Security. Files it sent are in `~/Library/Messages/Attachments/leitmotif`.

## What it does

- **Clusters** of chats with sub-clusters, each chat marked when it has new messages; a click opens it in
  Messages, and Reply here answers from leitmotif (text and files).
- **Over Messages' list:** the clusters' window opens over Messages' own list of chats, as its sidebar, under
  Messages' own window buttons; clicking off it shows Messages' list again (a setting turns this off).
- **The notch** on Messages' window, tucked away till the pointer comes near, opens into the clusters as piles
  of faces (group photos from Messages, or chosen in leitmotif), rearranged by dragging. It never covers Messages.
- **In the menu bar,** a small mark (not a Dock icon; Settings can put it back in the Dock) opens it, its
  Settings, or looks for updates.
- **The PC page** shows the same clusters, reads chats with their photos and videos, and sends.
- **For Oyl** (an optional companion app): `clusters.json` and `leitmotif clusters --json`; see
  `docs/oyl-integration.md` and `docs/oyl-changes.md`.
- **Left out:** reactions, edits, unsending, typing indicators and marking as read, which all need the Private
  API (and System Integrity Protection off).

Messages, names and numbers stay on the person's own devices; logs hold only ids and counts. The weekly look
for updates is a `git fetch` to wherever this copy was cloned from, and nothing else.

Licensed under the Apache License 2.0 (`LICENSE`, `NOTICE`). The sending AppleScript is adapted from
bluebubbles-server (Apache-2.0, `third_party/`); the web server from Oyl.
