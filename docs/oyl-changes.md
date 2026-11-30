# leitmotif changes for Oyl

Every change in leitmotif that matters to Oyl, numbered, oldest first: the snapshot's format, the files in
leitmotif's folder, the `leitmotif` command's output, ports, the PC page's code. Each says what changed and
what Oyl should do. Oyl keeps the number it has taken in at `~/Oyl/.leitmotif-sync`;
`docs/oyl-sync/pending.sh` prints the entries after it.

Headings are `## <number> · <date> · <what>`. Never renumber or rewrite an entry once it's written: add a new one.

## 1 · 2026-11-29 · the integration

Integrate leitmotif into Oyl as `docs/oyl-integration.md` describes: read its boards' snapshot
(`~/Library/Application Support/leitmotif/boards.json`, or `leitmotif boards --json`), show each board's new
messages on the notch in both looks, and ring a chosen board's messages. That document is up to date as of this
entry. It already covers the snapshot's format (version 1), `readable`, how to tell whether leitmotif is
running, and leitmotif's port (47670, which Oyl must not use).

When it's taken in, write `1` into `~/Oyl/.leitmotif-sync`.

## 2 · 2026-11-29 · ringing chat by chat, and the Midnight pill's color

Two corrections to `docs/oyl-integration.md` (now up to date with both). If entry 1 is still pending, take them in
with it; if it's done, change what entry 1 made:

- **The ring rule compares chat by chat.** Entry 1's document said to ring when the chosen *board's* `incoming`
  grew and its `unread` was above 0. That rings wrongly: for a message already read on the phone while another chat
  on the board has an old unread one, for a chat with an old unread message just added or moved onto the board,
  and for yesterday's messages once Full Disk Access is granted. Keep each chat's last-seen `incoming` (by chat id)
  and ring only when one chat's `incoming` grows and that same chat's `unread` is above 0. A chat new to the board,
  a chat whose `incoming` was absent, and `readable` turning true are first sight: remember, don't ring.
- **Midnight's badge color:** pass `.notchPill` the raw color in both looks. It applies `theme.tint` itself; passing
  `theme.tint(color)` paled it twice.

The snapshot's format and the command's output are unchanged.

When it's taken in, write `2` into `~/Oyl/.leitmotif-sync`.

## 3 · 2026-11-30 · boards are clusters now: the file, the command and the keys

The owner renamed boards to clusters, all the way through. `docs/oyl-integration.md` is up to date with it.

- **The file** is `~/Library/Application Support/leitmotif/clusters.json` (it was `boards.json`, which leitmotif
  now removes).
- **The command** is `leitmotif clusters --json`. `leitmotif boards --json` still prints the same, for now; use
  `clusters`.
- **The JSON:** the top-level `boards` array is now `clusters`. Each entry is the same as before (`id`, `name`,
  `unread`, `changed`, `incoming`, `chats`), and so are the chats in it. Ids didn't change.
- **In Oyl's words:** say "clusters" wherever Oyl shows them ("cluster badges", the sound row's "Messages sound:
  <cluster>").
- Oyl hadn't taken in entries 1 or 2 when this was written. If that's still so, take in 1 to 3 together from the
  integration document, which already says clusters. If Oyl did take them in, rename what it reads.

When it's taken in, write `3` into `~/Oyl/.leitmotif-sync`.

## 4 · 2026-11-30 · sub-clusters within a cluster

- A cluster can now hold sub-clusters (one level deep). In `clusters.json` (and `leitmotif clusters --json`) a
  cluster that has any carries `subclusters: [{id, name, chats: [chat id, ...]}]`; the key is absent otherwise.
- A cluster's `chats`, `unread`, `changed` and `incoming` still cover every chat in it, its sub-clusters' included,
  so badges and the ring rule work unchanged. Keep the new field (as every field); Oyl may group a cluster's chats
  by sub-cluster where it lists them, but needn't. `docs/oyl-integration.md` says the same.

When it's taken in, write `4` into `~/Oyl/.leitmotif-sync`.
