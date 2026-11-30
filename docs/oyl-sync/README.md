# Keeping Oyl in step with leitmotif

leitmotif writes a numbered entry in `docs/oyl-changes.md` for every change that matters to Oyl. Oyl remembers
the last one it took in, in `~/Oyl/.leitmotif-sync`. These pieces tie the two together; the owner (or Oyl's
agent) adds them to Oyl.

- **`pending.sh`** prints the entries Oyl hasn't taken in (nothing when it's up to date). `--latest` prints the
  newest entry's number. `LEITMOTIF_REPO` and `OYL_REPO` move where it looks.
- **`leitmotif-sync.md`** is a Claude Code command for Oyl: copy it to `~/Oyl/.claude/commands/leitmotif-sync.md`,
  then `/leitmotif-sync` in a Claude Code session in `~/Oyl` takes in whatever's pending.
- **Two hooks** for Oyl, in `~/Oyl/.claude/settings.json`, beside toyl's in the same arrays:
  - at the start of each session, Claude is told when leitmotif has changed;
  - when Claude would end a turn with entries still pending, it's stopped and told to take them in first (once
    a turn: it lets the turn end if it's already been stopped).

```json
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "out=$(\"$HOME/leitmotif/docs/oyl-sync/pending.sh\" 2>/dev/null); [ -n \"$out\" ] && printf 'leitmotif has changed since Oyl last took it in. Tell the owner, and offer to run /leitmotif-sync:\\n\\n%s\\n' \"$out\"; exit 0"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "timeout": 30,
            "statusMessage": "Checking leitmotif for changes",
            "command": "input=$(cat); case \"$input\" in *'\"stop_hook_active\":true'*|*'\"stop_hook_active\": true'*) exit 0;; esac; out=$(\"$HOME/leitmotif/docs/oyl-sync/pending.sh\" 2>/dev/null); [ -z \"$out\" ] && exit 0; printf 'leitmotif has changed since Oyl last took it in. Before finishing, take these entries in as /leitmotif-sync says (make the changes, test headlessly, write the latest number into ~/Oyl/.leitmotif-sync), then tell the owner in a line or two what changed:\\n\\n%s\\n' \"$out\" >&2; exit 2"
          }
        ]
      }
    ]
  }
}
```

The Stop hook blocks by exiting 2 with its reason on stderr, which Claude Code hands to Claude.

Fully hands-off is possible too: a git `post-commit` hook in `~/leitmotif` that runs `claude -p "/leitmotif-sync"`
in `~/Oyl` whenever `docs/oyl-changes.md` changes. It isn't set up, because it would edit Oyl with nobody
watching, possibly over someone's unfinished work there.
