# leitmotif

Your iMessages on your Mac, organised into clusters. A Mac app of its own, built with the command line
tools (`./build.sh`), that works alongside Oyl.

**Clusters.** A cluster is a group of chats you name, like School or Family. The window shows your clusters side
by side. Make one with New cluster, name it (double-click a name to change it), and fill it with Add chats,
which lists every chat in Messages, the most recent first, with a search. Drag a chat from one cluster to
another, or use its right-click menu to move it or take it off. A cluster's menu moves it left or right, or
deletes it (its chats stay in Messages). A chat can be in several clusters. The clusters are kept in
`~/Library/Application Support/leitmotif/leitmotif.json`.

**New messages.** Each chat in a cluster has a blue dot and a count when it has messages you haven't read, and
each cluster shows its total. A message counts as new when it's from someone else, Messages hasn't marked it
read, and it came after the last message Messages saw read in that chat. That leaves out tapbacks, group
renames and old messages left unread forever, which Messages itself doesn't count either. Reading a chat on
your iPhone clears its mark here within a second or two.

**Opening a chat.** Clicking a chat opens it in Messages, at its newest message.

**Replying.** Right-click a chat and choose Reply here to read its latest messages in leitmotif and answer
without leaving it: type and press Return (or ⌘Return), and attach files with the paperclip. leitmotif sends
through Messages itself, by AppleScript, as BlueBubbles does without its Private API: to the chat by its id,
and for a one-to-one chat, failing that, to the person on iMessage. The first time, macOS asks whether
leitmotif may control Messages. If Messages takes too long to answer, leitmotif says the message may have gone
and doesn't try another way, so nothing is ever sent twice. Text goes to Messages exactly as typed (accents and
Korean included). A file is first copied into a folder of leitmotif's own in Messages'
attachments folder (`~/Library/Messages/Attachments/leitmotif`), which Messages sends from without copying
again, so those copies are kept, as Messages' own are.

**On Messages.** While Messages is the app in front, leitmotif's notch sits on the outside of its window's left
edge, near the top: the Mac's notch turned on its side, slim and long, its ends curving into the window's edge,
in the same colour as Messages and with nothing on it. Point at it and it pops out a little, then springs open
(on Oyl's own springs) into a drawer of your clusters, stacked one under another, each a pile of its chats'
faces with a blue dot on any with new messages. Click a cluster and its faces flow out into all its chats, each
a round face (a group's photo, or initials) with its count; click it again to stack it back. Choosing a chat
opens it in Messages and folds the notch away. It also folds when the pointer leaves, unless you've pinned it
open. The drawer never covers any of Messages: with little room to the left of the window it's narrower, with
too little it doesn't open, and with none (a window against the screen's left edge) there's no notch. It
follows the window as you move it, and goes when you switch to another app. It finds Messages' window from the
list of windows on screen, which needs no permission. Turn it off in Settings, under On Messages.

**Group photos.** A group chat shows the photo it has in Messages, which leitmotif reads from Messages' own
database. You can also choose one in leitmotif, as you would in Messages: right-click the group (in the notch
or the window) and choose Choose Group Photo…. A photo chosen there wins over Messages' own, and Use Messages'
Group Photo goes back to it. Chosen photos are kept small, in `~/Library/Application Support/leitmotif/photos`.

**Reading Messages.** Apple has no Messages API, so leitmotif reads Messages' own database
(`~/Library/Messages/chat.db`), only ever reading it, as BlueBubbles does. It looks at the database every
second and reads it again only when it has changed. Each read opens it, reads, and closes it again, so it never
holds Messages up. Most message text since macOS 13 is stored in an archived form, which leitmotif reads
itself.

**Full Disk Access.** macOS keeps Messages' database behind Full Disk Access. Until leitmotif has it, the window
says so and why, with a button to the right page of System Settings, and Quit and Reopen (macOS lets an
app in only from its next start). Your clusters are still there to see and
change, but their chats can't be shown.

**Names.** With your say-so (Use Contacts, in the window or in Settings), leitmotif shows your contacts' names
instead of their numbers. Without it you see numbers, written the usual way. A group with no name of its own
is called by its people's names.

**For Oyl.** leitmotif writes a snapshot of your clusters for Oyl to read: each cluster's name and new-message
count, its chats' ids, names and counts, and when each last changed. It's in
`~/Library/Application Support/leitmotif/clusters.json`, written whole and only when something changes.
`leitmotif clusters --json` prints the same thing, and `leitmotif clusters` prints it readably.
`docs/oyl-integration.md` tells Oyl's agent how to use it, and `docs/oyl-changes.md` keeps a numbered note of
each change Oyl needs to know about.

**Your PC.** Turn on "Show your clusters on your PC" in Settings, and leitmotif serves a page with the same
clusters to your Windows PC: open the address Settings shows (your Mac's Tailscale name, or its Tailscale
address, on port 47670) in any browser. Nothing is installed on the PC. leitmotif listens on your Mac's
tailnet address only, never on its other networks, so only your own devices on Tailscale can reach it. The
first time, the page asks for a code: choose Pair a browser in Settings and type the six digits it shows
(they work once, for five minutes, five tries; Settings says when a code's used up). The browser then keeps a key of its own; Forget paired
browsers takes them all away. On the page, the clusters sit side by side as on the Mac, with the same marks.
Click a chat to read it beside them, photos and videos shown (iPhone photos made JPEG and voice messages
made M4A, so Windows can show and play them), and other files to download. New messages arrive within a
few seconds. You can reply from the page, and attach files: a draft
stays with its chat, files chosen for one chat never go to another, and a message that couldn't be sent says
why. Videos play from where you seek, and a photo still downloading to the Mac is tried again. Only chats in your clusters are reachable from the
page. Reading a chat there doesn't mark it read in Messages (that needs the Private API). The setting is off
until you turn it on, and the page stops when Tailscale isn't running.

**One at a time.** Only one leitmotif runs: opening it again brings the running one forward, and typing
`leitmotif` alone in a terminal prints what it does. It keeps itself awake (without keeping the Mac awake) so
it still looks at Messages every second with its window closed.

**Privacy.** Your messages, names and numbers stay on your devices. leitmotif's logs hold only ids (a chat's
id is a salted hash, never its number) and counts. Its files are readable by you alone.

**Left out.** There are no reactions, edits, unsending, typing indicators or marking as read: those need
BlueBubbles' Private API, which needs System Integrity Protection off. Chats that aren't in a cluster aren't
reachable from the PC page.

## Building and checking

```bash
./build.sh               # build, install ~/Applications/leitmotif.app, link ~/.local/bin/leitmotif
./test.sh                # the checks, on a made-up Messages database (never your real one)
```

Credits: how to read Messages' database and send through it comes from reading BlueBubbles. The AppleScript
that sends (in `Sources/Core/Sender.swift`) is adapted from bluebubbles-server's `scripts.ts`, which is under the
Apache License 2.0: its license is in `third_party/`, and the file says what was changed. The web server is
adapted from Oyl's own.
