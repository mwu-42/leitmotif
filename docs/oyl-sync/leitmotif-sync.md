---
description: Take in what's changed in leitmotif since Oyl last did (from ~/leitmotif/docs/oyl-changes.md)
---

Bring Oyl up to date with leitmotif.

- Run `~/leitmotif/docs/oyl-sync/pending.sh` to see the leitmotif changes Oyl hasn't taken in yet. If it prints
  nothing, say Oyl's up to date and stop.
- Read `~/leitmotif/docs/oyl-integration.md` for how Oyl and leitmotif fit together, and its rules: never launch
  or activate Oyl or leitmotif while testing, don't edit anything in `~/leitmotif`, never write to leitmotif's
  folder, never log names, don't commit unless asked, and leave uncommitted work that isn't yours alone.
- Make each change the entries ask for, in order, with and without leitmotif there, as the integration document
  says. Test headlessly as it describes (a scratch `LEITMOTIF_HOME`).
- Then write the latest entry's number (`~/leitmotif/docs/oyl-sync/pending.sh --latest`) into
  `~/Oyl/.leitmotif-sync`.
- Finish with a short list of what changed in Oyl, and anything you couldn't do or need the owner to decide.
