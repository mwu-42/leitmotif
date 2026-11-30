# leitmotif

The owner's own Messages app: their iMessages on their Mac and their Windows PC, organised into
**boards** (named groupings of chats, shown side by side, each chat marked when it has new messages).
It reads Messages' own database and sends through Messages itself, as BlueBubbles does, without any
Private API. It's integrable with Oyl (the owner's notch app at `~/Oyl`) the way toyl is.

## Build and check (never on screen)

```bash
./build.sh               # build, install ~/Applications/leitmotif.app, link ~/.local/bin/leitmotif
./build.sh --no-install  # just build/leitmotif.app
./test.sh                # the headless checks, on a synthetic chat.db made in the test
```

- Build with the command line tools' `swiftc` only. No Xcode project, no packages.
- **Never open, relaunch or activate leitmotif yourself** (no `open`, no `leitmotif://`, no
  `osascript … activate`, no running the app binary without a subcommand). Ask the owner first.
  Check the look offscreen with `__snapshot` and the logic with `./test.sh`.

## Rules

- **Privacy.**
  - Message text, names and numbers never leave the owner's own devices, and go only over the tailnet.
  - Never log them: log ids and counts. Chat ids are opaque (a salted hash), so they're safe to log.
  - Never print or commit the owner's Tailscale IP, MagicDNS name, the PC page's pairing code or keys,
    or their email. Don't echo `tailnetAddresses()` in anything whose output you'll see.
  - Never read the real `~/Library/Messages/chat.db` while working on this; it's private.
- **Tests run headless.**
  - On a **synthetic** SQLite database built in the test, never the real `chat.db`.
  - Never send a message from a test: the send path has a dry run that returns the AppleScript (and
    its arguments) it would run.
  - Tests must not trigger permission prompts: no Contacts store, no Apple events, no real `Process`
    for osascript. The test binary refuses to run if any of them would be reached.
  - Test the web routes by calling them directly (or a server on 127.0.0.1), never on the tailnet.
- **Hands off the owner's other things.**
  - Don't edit anything in `~/Oyl` or `~/toyl`.
  - Never launch, relaunch or activate Oyl or toyl.
  - Ask the owner before launching leitmotif on their screen the first time, and before granting it
    any permission.
- Don't change macOS security settings. Never turn SIP off. No Private API (it needs SIP off), so
  no reactions, edits, unsending, typing indicators or marking as read.

## The repo and pushing

- The GitHub repo is **private** (it's about the owner's messages).
- Never commit a `chat.db`, an export, contacts, or test data made from real messages.
- Work on `dev`; keep `main` a fast-forward of it. After each piece of work that builds and passes
  its tests: commit to `dev` and push, then
  `git checkout main && git merge --ff-only dev && git push && git checkout dev`.
- Commit often. Commit messages are **all lower case** and detailed: a first line saying what
  changed, then a bulleted body of what and why.
- Scan each diff for secrets before committing: tailnet addresses (`100.64.0.0/10`), `ts.net`
  names, `@` addresses, codes and keys.
- In replies to the owner, put 📦 after a commit, with its short hash.
- Keep `README.md` in plain words, one paragraph per feature, saying what it does now.

## Oyl

Oyl reads leitmotif's snapshot (see `docs/oyl-integration.md`). **Every change to that surface**
(the snapshot file's format, `leitmotif boards --json`'s output, ports, the pairing code) gets a new
numbered entry in `docs/oyl-changes.md` in the same commit: what changed and what Oyl should do.
Entries are never renumbered or rewritten; a correction is a new entry. Keep
`docs/oyl-integration.md` true too. Never edit `~/Oyl` from here.
