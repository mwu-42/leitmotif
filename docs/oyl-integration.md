# Integrating leitmotif into Oyl

Instructions for the agent working on Oyl (`~/Oyl`). Read all of this before you change anything, then
read "Keeping in step" at the end: leitmotif keeps changing, and that section is how Oyl follows it.

## The goal

leitmotif is the owner's Messages app: a separate Mac app at `~/leitmotif`, installed as
`~/Applications/leitmotif.app` (bundle id `local.leitmotif`). It reads the owner's iMessages and
organises chats into **clusters**: groupings the owner names and fills ("School", "Family"), each chat
marked when it has new messages. It also serves the same clusters to the owner's PC, and shows them in a slim notch outside the left edge of
Apple's Messages window (leitmotif's own notch, nothing to do with Oyl's). Clusters were called boards until entry 3.

What it offers Oyl is a **read-only snapshot of the clusters**: each cluster's name, its chats (their ids,
names and unread counts), and when each last changed. Oyl uses it for two things:

- **Cluster badges**: how many new messages each cluster has, on the notch.
- **A sound** when a cluster the owner chose gets a message.

When leitmotif is present (its snapshot file exists) and the setting is on, Oyl shows these. When it's
absent, Oyl shows nothing of it and nothing else changes: someone without leitmotif must not notice.

Constraints:
- Don't edit anything in `~/leitmotif`, and never write to leitmotif's files (see the rules below).
- **Never launch, relaunch or activate leitmotif (or Oyl) while testing.** Test headlessly (see Testing).
- Don't listen on port **47670**: leitmotif's PC page uses it (on the tailnet address only). Oyl keeps 47640
  (phone remote) and 47681 (other computers); toyl has 47650.
- Names in the snapshot are the owner's contacts. **Never log them**, never send them anywhere: log cluster
  ids and counts.
- Don't commit unless the owner asks. Follow Oyl's commit style when they do.

## Where it is

Two ways to read the same thing. Prefer the file (no process to run); the command is for checking.

- **The file:** `~/Library/Application Support/leitmotif/clusters.json`.
  - `LEITMOTIF_HOME` overrides the folder; honour it too (that's how you test, below).
  - leitmotif writes it **atomically** (a whole new file moved into place), and **only when its contents
    change**, so watch the **folder**, not the file, as `TodStore` watches toyl's (a `DispatchSource` on
    the folder opened `O_EVTONLY`, `.write/.delete/.rename`, debounced ~0.2 s, with a 3 s backstop that
    compares the file's stat signature). See `TodStore.swift` around its folder watcher.
  - It's readable by the owner only (0600). Oyl runs as the owner, so that's fine.
- **The command:** `leitmotif clusters --json` prints the same JSON (the file as it is, plus a newline).
  `leitmotif boards --json`, the old name, prints the same for now; use `clusters`.
  - At `~/.local/bin/leitmotif`, else `~/Applications/leitmotif.app/Contents/MacOS/leitmotif`. Run it as
    `ToylCommand` runs toyl's (stdin `/dev/null`, a 3 s watchdog). It honours `LEITMOTIF_HOME`.
  - It only reads the file: it needs no permission and doesn't start the app.
  - It exits 1 (printing nothing on stdout) when there's no snapshot yet.

**Whether leitmotif is running:** the file is only rewritten on changes, so its age says nothing. Check
`NSRunningApplication.runningApplications(withBundleIdentifier: "local.leitmotif")`. When it isn't running
the counts are as it last saw them: show them dimmed, or not at all.

## The snapshot's format

```json
{
  "clusters" : [
    {
      "chats" : [
        { "changed" : 1764456000000, "group" : false, "id" : "c1a2b3c4d5e6f7a8b", "incoming" : 1764456000000, "name" : "Alex Example", "unread" : 2 },
        { "group" : false, "id" : "c0f9e8d7c6b5a4f3e", "name" : "Sam Sample", "unread" : 0 }
      ],
      "changed" : 1764456000000,
      "id" : "b3f2a1c0d9e8",
      "incoming" : 1764456000000,
      "name" : "Family",
      "unread" : 2
    }
  ],
  "leitmotif" : 1,
  "readable" : true,
  "updated" : 1764456012345
}
```

- **Top level:**
  - `leitmotif`: the format's version, `1`. If it's ever a number Oyl doesn't know, keep going with the fields
    it does know.
  - `updated`: when the contents last changed (ms since 1970).
  - `readable`: whether leitmotif can read Messages (it needs Full Disk Access). `false`: the clusters are there,
    but their `chats` are empty or stale. Show no counts, and don't ring.
  - `clusters`: in the owner's order.
- **A cluster:** `id` (stable; "b" and hex), `name`, `unread` (its chats' together), `changed` (its newest
  message, either way), `incoming` (its newest message from someone else), `chats`.
- **Sub-clusters:** a cluster can hold sub-clusters (one level). Its `chats` (and `unread`, `changed`, `incoming`)
  still cover every chat in it, its sub-clusters' included, so a badge needs nothing more. A cluster that has any
  also carries `subclusters: [{id, name, chats}]`, each with the ids of its chats (each also in the cluster's
  `chats`); the key is absent otherwise. Oyl may group a cluster's chats by them, but needn't.
- **A chat:** `id` (stable and opaque: a salted hash, "c" and hex, never a number), `name` (a contact's name,
  a group's name, or a number when Contacts isn't allowed), `unread`, `changed`, `incoming`, `group` (a group
  chat).
- Times are **milliseconds**. `changed` and `incoming` are **absent** when there's no such message.
- A chat can be on more than one cluster; then it's counted on each.
- **Keep every field you don't know**, and don't fail on one that's missing: decode tolerantly (optionals,
  or `[String: Any]`).

## How Oyl should show it

Gate everything on a new feature in `Features.swift`, say `leitmotif` ("leitmotif"), with the hover help
"with leitmotif installed, the notch shows how many new messages each of your clusters has." Default: on
when the snapshot file exists. Add its row to the settings page only when leitmotif is there, as the toyl
row is (`if TodStore.hasToyl { … }`), with a check like `LeitmotifClusters.isPresent`.

### Cluster badges

Oyl has no badge slot today (no tab or page badges, nothing on the closed notch but the watched hand or a
held timer), so this is new UI. Make it small and quiet, and only when something's new:

- **Where:** at the right end of the open notch's strip, beside the next timer's ring and the awake icon
  (`NotchView.swift`, the strip's trailing items). One mark per cluster with `unread > 0`, in the clusters' order,
  at most three (then "+2").
- **What:** the cluster's name, short (cut to ~10 characters), and its count. The count shows when it's 1 or
  more; nothing for a cluster with none.
- **Oyl's look:** `.notchPill(color, text: .black)` with the name and count in
  `.notchFont(size: 10, weight: .semibold, digits: true)`, the color a soft blue
  (`Color(red: 0.36, green: 0.62, blue: 1)`). Match `DeskAtWork`'s count (`.system(size: 10, weight:
  .semibold, design: .rounded)`).
- **Midnight Oyl:** the same `.notchPill(color, …)` with the same, raw, color: `notchPill` applies the look's
  tint itself (an outlined capsule in the paled tint), so don't pass it `theme.tint(color)` (that pales it
  twice, nearly to white). The name in `Midnight.italic(11)`, and a `Sparkle` (as `AttentionBadge` draws in
  Midnight) before it instead of a dot. Use `theme.tint(…)` only for colors drawn outside `notchPill`, such as
  the Sparkle's fill.
- **Hover help:** "School: 3 new (Alex Example 2, Study group 1)". Names appear only in the help, which is on
  screen, never in a log.
- **Clicking a mark** opens leitmotif (`NSWorkspace.shared.open` on its app): that's the owner's own click,
  so it's allowed. Never open it otherwise.
- With `readable: false`: no marks, and in the settings row's hint, "leitmotif can't read Messages yet."
- Optional, for the closed notch: a single `AttentionBadge`-style dot when any **chosen** cluster (see Sound)
  has new messages. Only if it fits Oyl's closed-notch rules; skip it if not.

### A sound when a chosen cluster gets a message

- **Choosing:** a settings row, like the per-source chime rows: "🔔 Messages sound: <cluster>" with ‹ › to
  step through the clusters (and "none"), stored in UserDefaults by cluster **id**. A second row picks the voice
  from `ChimeVoice.all()`, played on each step, as the agents' rows do. Off to begin (put the feature for the
  sound in `offToBegin`, as `agentSounds` is).
- **When to ring:** compare **chat by chat**, never the cluster's totals. Keep, for each chat id on the chosen
  cluster, the `incoming` Oyl last saw. Ring when one of those chats' `incoming` is newer than its own last-seen
  value **and that chat's** `unread` is more than 0 (so a message already read on the phone doesn't ring, and
  another chat's old unread message doesn't make a new one ring). Then remember the new values.
  - **First sight, no ring, just remember:** Oyl starting, the setting just turned on, leitmotif just appearing,
    a different cluster chosen, a chat id Oyl hasn't seen on that cluster before (one just added or moved there:
    its message isn't new), a chat whose `incoming` was absent, and `readable` just turning true (Full Disk
    Access just granted: yesterday's messages aren't news).
  - Not while Messages (`com.apple.MobileSMS`) or leitmotif (`local.leitmotif`) is in front, unless the lid is
    shut, as `AgentChimes.isInFront` gates agents' chimes.
  - Never while Oyl is off, at most once every 1.5 s (`AgentChimes.apart`), and call `aboutToSound()` (the
    keep-awake sound pass-through) just before playing.
  - With `readable: false`, never.
- **The sound, in both looks:** play through `ChimeVoice` so it follows the look: Oyl's tones already differ
  by `midnight:` (softer and slower, with the shimmer, in Midnight). A message deserves its own short tune:
  add an `AgentChimes.Kind` (say `.message`) and give `ChimeTone.notes` a two-note figure for it, or reuse
  `.waiting` if a new kind is too much. System and folder sounds are the same in both looks.

## Rules for Oyl

- **Read only.** leitmotif documents no way for Oyl to write anything, so Oyl never writes to leitmotif's
  folder: not `clusters.json`, not `leitmotif.json` (the owner's clusters and settings, and the PC page's paired
  browsers), not anything else there. If Oyl ever needs to change something in leitmotif, ask for it in
  leitmotif's repo; it'll come with a numbered entry.
- Keep every field you don't know; never rely on field order.
- Don't read Messages' database (`~/Library/Messages/chat.db`) yourself. leitmotif is what reads it.
- Don't use port 47670.
- Never log names or chat ids alongside names. Cluster and chat ids and counts are fine to log.

## Testing (headless; never on screen)

- **A scratch snapshot:** make a folder, write a `clusters.json` into it by hand (the example above is a good
  start; change `incoming` and `unread` to make it ring), and point Oyl at it with `LEITMOTIF_HOME`.
  `LEITMOTIF_HOME=/tmp/l leitmotif clusters --json` prints the file back as it is.
- **Watching:** rewrite the file atomically (`mv` a new one into place) and check Oyl's model sees the
  change, with a harness like the one toyl's integration used (compile the files you touch with a small
  `@main`, as `Tests/run.sh` does).
- **Both looks:** draw the badges with `ImageRenderer` in both looks, as `Tests/AlertsTest.swift` does
  (`.environment(\.notchTheme, look)`), and look at the pictures.
- **Don't open, relaunch or `osascript activate` Oyl or leitmotif.**

## Done when

- With leitmotif installed and the setting on, the open notch shows each cluster with new messages and its
  count, in both looks, and they follow the file within a second or so.
- With a cluster chosen and the sound on, a new message on that cluster rings once, in the look's own voice, and
  not while Messages or leitmotif is in front.
- With the setting off, or leitmotif not installed, Oyl behaves exactly as before.
- Oyl never writes to leitmotif's folder.
- `~/Oyl/.leitmotif-sync` holds the number of the latest entry in `~/leitmotif/docs/oyl-changes.md`.

## Keeping in step with leitmotif

leitmotif will keep changing. So Oyl doesn't drift:
- **leitmotif's side:** every change that matters to Oyl (the snapshot's format, `leitmotif clusters --json`'s
  output, the folder's files, ports, the PC page's code) gets a numbered entry in
  `~/leitmotif/docs/oyl-changes.md`, saying what changed and what Oyl should do about it.
- **Oyl's side:** `~/Oyl/.leitmotif-sync` holds the number of the last entry Oyl has taken in (commit it with
  the work that took it in).
- **Seeing what's new:** `~/leitmotif/docs/oyl-sync/pending.sh` prints the entries Oyl hasn't taken in yet
  (nothing when it's up to date). `docs/oyl-sync/README.md` has a Claude Code command (`/leitmotif-sync`) and
  the hooks that use it.
- When you finish this integration, write the latest entry's number into `~/Oyl/.leitmotif-sync`.
