# Third-party code

- **BlueBubbles server** (github.com/BlueBubblesApp/bluebubbles-server), Apache License 2.0, in
  `bluebubbles-server-LICENSE` beside this file. leitmotif's AppleScript for sending
  (`Sources/Core/Sender.swift`: sending to a chat by its id, to a person on iMessage, and a file as a
  `POSIX file` followed by `delay 1`) is adapted from its `packages/server/src/server/api/apple/scripts.ts`.
  Changed: what's sent is passed as the script's arguments instead of being escaped into it. The rest of
  leitmotif was written fresh, after reading how BlueBubbles reads Messages' database.
- **Oyl** (the owner's own, `~/Oyl`): `Sources/Core/Web.swift` is adapted from its `PhoneServer.swift`.
