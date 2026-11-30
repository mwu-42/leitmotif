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
