# Saved window links

Reprise remembers which workspaces an app belongs to, and one zone per workspace. It saves this at once when a window is linked, moved or placed in a zone, without a prompt. After a restart, a matching window is linked again. If the app is not running, Reprise [opens it](resume-apps.md) when the user switches to one of its workspaces.

## How a window is linked

A window can belong to several workspaces. All of them are equal. There are four ways to link it to the active one:

- **Bring it forward.** With **Koppla fönster automatiskt** on, which is the default, a window is linked once it has been in front for about 0.7 seconds after a click or key press. This works the same on every workspace, and also if the window was unlinked there before. A short notice at the window's top edge says so.
- **Place it in a zone** by dragging, with the keyboard, from the menu or by arranging the workspace. This links it if needed and saves the zone for this workspace only. With the setting off, only windows already linked here keep a zone.
- **Hyper + W** or **Koppla eller lossa fönster**. On a window that is already linked here, the first press changes nothing and says so. A second press on the same window within three seconds unlinks it from this workspace only and minimizes it. Choosing another window or workspace in between starts over. A press that waited more than half a second before Reprise could handle it is dropped, so presses made while Reprise was blocked are not carried out afterwards. Releasing a key always counts.
- **Click or drag it in Krans.** The row above the ring holds every open app. This links the app's windows rather than the one in front, and works for any workspace.

A linked window is always in view on the active workspace. One that is put away there is [unlinked](#minimizing-a-linked-window), and one that was put away elsewhere is brought out by the switch.

A window that comes forward is not linked automatically if:

- no click or key press has happened since Reprise last acted, or the latest one is more than 10 seconds old. Within 30 seconds of an app's launch, the limit is 30 seconds. Reprise reads only counts and times, never which key or where.
- it is a dialog, sheet or panel, blocks the rest of its app, is full screen or belongs to Reprise
- a drag, menu, dialog, dial or zone picker is in use. Reprise waits up to 30 seconds for it to end.
- it is pinned, belongs to a project's own Edge, or shows the saved document of another workspace
- its app does not answer. Reprise asks again for about two seconds, so a slow app or a window on its way out of the Dock is not missed.

macOS counts a press up to 430 ms after the window has come forward. Reprise waits half a second for it before deciding that nobody pressed anything.

Closing a Reprise dialog returns focus to the app behind it, and that does not link. Neither does a window that is already in front when Reprise starts or when a workspace becomes active, however much the user types or clicks in it. Focus changes during the first half second after a switch count as part of the switch, except for a window that comes out of the Dock. Click another window first, or use one of the other ways.

**Inställningar → Kopplingar → Automatisk koppling, utfall…** counts how many windows were linked since Reprise started, and why the others were not, per workspace position. The list holds times, reasons and positions in memory only, never names or titles.

## Switching

When the user switches workspace with the setting on, every ordinary window on the current Space that does not belong to the destination is hidden, linked or not. Pinned windows stay. Only linked and pinned windows are shown with a workspace. An unlinked window stays hidden until the user brings it forward, for example from the Dock, or until Reprise quits. A window that was merely in view in a workspace never becomes part of it.

Finder and other parts of macOS itself are never hidden as a whole app, since a hidden Finder shows all its windows again when the desktop is clicked. Their linked windows are minimized and brought back one by one. An unlinked window of theirs stays in view, because nothing would bring it back from the Dock.

A project's own Edge window follows its project, also when it is left over from an earlier Reprise run. See [Microsoft Edge](edge-profiles.md#the-projects-own-edge-window).

- Full screen windows, and windows that cannot be minimized, are left alone.
- Unlinked windows that the user minimized or hid stay that way. Linked ones are brought out where they are linked.
- A window that cannot be read or hidden never stops the switch, linked or not. An unlinked one is left alone until it is linked. A linked one keeps its links and is asked again at the next switch. A window in full screen is left without a notice. Only a request that was sent and not confirmed, or a failed save, rolls the whole switch back.
- Quitting Reprise brings back everything it hid. Turning the setting off brings back every unlinked window. After a crash, the next start offers to show every hidden app and minimized window. See [recovery](recovery.md).
- Reviewed and assistant switches hide only linked windows and unlinked ones that an earlier switch has already hidden.

After the switch, each linked window with a zone in the destination moves there, also to another display. A window within two points of its zone is not moved. If one window refuses its zone, the others are still placed.

## Zones

- Moving a window freely keeps its saved zone, which applies again at the next visit.
- After a display has come, gone or changed, and after the Mac or its screens have woken, the linked windows of the active workspace are put back in their zones. Reprise waits until the screens have been quiet for four seconds, the screen is unlocked, no dial, menu or dialog of its own is open and no mouse button is down. A window that is not back in view by then gets two more tries, two seconds apart.
- Choosing the workspace that is already active, in Krans, from the menu or with a shortcut, puts its windows back in their zones in the same way.
- In both of these cases a window stays where the user left it after moving or resizing it with the mouse, for as long as nothing else has moved it since. Only a move with the mouse is seen. A window that was moved with the keyboard, by another tool or by its own app is put back in its zone. A switch to another workspace and back places every window, as before.
- New widths or heights in the workspace's layout keep the zone number, as long as each column has as many zones as before. With any other structure, the window stays where it is until it is placed again.
- A zone from a quick layout that differs from the workspace's own keeps the proportions of that quick layout.
- The zone names a display. If that display is missing, the window is not moved.
- **Ångra placering** also restores the zone that was saved before. It does not unlink a window that the placement linked.

## What is saved

A saved link names an app, not a window. Any number of windows can therefore be saved. The result is the union of their workspaces, and the latest placement in a workspace decides the app's zone there.

- The app is in an application folder: `/Applications`, `/System/Applications` or `~/Applications`, or a subfolder of one of them. Three read-only places of the system count as well: Finder at `/System/Library/CoreServices/Finder.app`, an app directly in `/System/Library/CoreServices/Applications`, such as Keychain Access, and the folder `/System/Volumes/Preboot/Cryptexes/App/System/Applications`, where macOS keeps Safari. About a hundred helpers lie beside Finder, and none of them counts. Finder's place is accepted only for the identifier `com.apple.finder` with Apple's own signature. An app inside another app's bundle never counts.
- The path is compared as it is written, and nothing outside these places is read. If a part of the path is a link, it counts only when it leads into the folder where macOS keeps Safari, as `/Applications/Safari.app` does. Reprise then checks and opens the real place, and reads it without following any link. A link to any other place is refused, so a link to a place that the user can change is never followed.
- Its signature can be confirmed, as a strict or a local identity. See below.
- It is an ordinary app, not a background app.

Other windows can still be linked until Reprise quits, and the notice says so. The same policy (`LinkPolicy`) decides which apps Reprise opens.

Finder is the exception to opening. It runs in every session, and a request to open it makes a new window. Reprise therefore never opens Finder and never asks it for a window. A saved link for Finder only links its windows again.

### Strict and local identity

**Strict.** The app is signed by Apple, for the Mac App Store or with a Developer ID. Reprise saves the team and the designated requirement. The bundle and the running process must both satisfy that requirement, so a signed update passes and nothing else does. An identifier that begins with `com.apple.` is accepted with a strict identity only.

**Local.** The app has any other valid signature, ad hoc or made with a certificate of the user's own. Web apps that Edge installs under `~/Applications` are signed this way, and so are apps that the user builds. Reprise saves the bundle identifier and canonical installation location together with the requirement `identifier "<bundle identifier>"` without a team. All of these must hold:

- The signature is valid for the whole bundle on disk, for every architecture, without network access.
- The signing identifier and `CFBundleIdentifier` in the signed property list both equal the bundle identifier.
- The running process is valid, carries the same identifier and runs from the bundle that was checked.

An unsigned app, and one whose signature names another identifier, can only be linked until Reprise quits.

With an ad hoc signature, the designated requirement is the hash of one build, so a strict identity would be lost at every update. The weakest point of a local identity follows from that: **any validly signed build with the same bundle identifier at the same saved canonical installation location counts as the same app.** Its window is linked again after a restart, and Reprise opens that exact installation at a switch. Other copies in other folders do not match. Only the location and permission rules remain as protection at that path: the bundle must lie in a standard folder with no link in its path, and neither the bundle folder nor its executable may be writable by everyone. Somebody who can replace an app at that path can also replace the app that the user starts by hand.

An identity is never weakened:

- An app that passes the strict check always gets a strict identity.
- A saved strict identity is never satisfied by an ad hoc or locally signed build, and is never replaced by a local one. Linking a window of such a build leaves the saved link as it was, and the notice says that the signature could not be confirmed. To accept the build, remove every entry of the app under **Sparade fönsterkopplingar** with **Glöm…** and **Tillåt igen**, and link it again.
- When a properly signed build replaces a locally signed one, the saved local identity still passes, because the identifier is the same. The next time the user links one of its windows, the strict identity is saved in its place. Linking the app in Krans without a window, or through an assistant, keeps the identity that is saved.

Edge is saved like any other app, and names no profile. See [Microsoft Edge](edge-profiles.md).

Builds without support for Edge refuse a list that contains it. They leave the file unchanged, but link nothing from it. To go back to such a build, restore the list from a backup. The same holds for builds from before local identities, once the list holds one.

The file holds the bundle identifier, the canonical installation location (e.g. under `/Applications`, `~/Applications`, `/System/Applications`, Cryptex Safari or Finder), the signature identity, workspace IDs, the workspaces where the app was unlinked, and the zones with display ID and layout. The identity is a team and a requirement. For Apple's apps and for a local identity the team is empty. Titles, documents, arbitrary paths outside standard folders, and window frames are not stored. A restored window may show a different document. Pins are never saved.

An app can also be linked without a window, by dragging it in Krans to a workspace that is not active. Only the saved link is made then. A window comes when the user switches there, as for any app without one.

## Unlinking

Dragging an icon out of a workspace's fan in Krans unlinks it from that workspace, also when it is not the active one. A window that no workspace shows any more stays hidden until the user brings it forward or Reprise quits.

Hyper + W removes the window from the active workspace, also if it was first linked there. Other workspaces keep it. If no other window of the app is linked here, the app is saved as unlinked here. A restart does not link it here again, and a switch here no longer opens it. Bringing the window forward here is a new choice and links it again, since unlinking put it away.

If another window of the app is still linked here, the saved link stays and only this window is unlinked. Moving a window to another workspace also counts as unlinking it from the one it left.

The unlink is saved first, and then the window is minimized. If it cannot be minimized, it is still unlinked and the notice says so. Only that window is minimized, never the whole app. A window that is linked elsewhere is shown again there. One that is linked nowhere is the user's own, so quitting Reprise leaves it in the Dock.

Closing a window, quitting its app or quitting Reprise is not unlinking.

### Minimizing a linked window

With **Koppla loss fönster som minimeras** on, which is the default, minimizing a window that is linked here unlinks it from this workspace at once. A short notice says so. It works the same with the yellow button, Command + M, a double-click in the title bar or the app's own menu, because macOS reports which window was minimized. The app does not need to be in front.

Command + H counts as minimizing every linked window of the app. Bringing a window forward here links it again. After minimizing it then gets back the zone it had here, if Reprise has not been restarted and no other zone was chosen for the app here meanwhile.

If another window of the app is linked here, the saved link stays, as for Hyper + W.

The unlink happens at once if there has been a click or key press in the last 3 seconds, Reprise has not acted for 2 seconds, and no menu, dialog, dial or zone picker is open. Otherwise Reprise looks again as soon as that is over. A linked window that is still out of view then is unlinked, whatever the reason was.

These never unlink. The window is brought out again instead:

- sleep, a lock, a change of user, or a display that comes or goes. Reprise waits until the user is back. While the user is away it looks at most every 30 seconds, and at once when macOS says that the user is back. If macOS never says so, Reprise finds out by itself within about a minute.
- a hide that Reprise itself caused

Only windows that were in view before are brought out. With the setting off, a window that the user had minimized or hidden stays linked and stays where it is, also after sleep, a lock or a change of displays, until it is brought forward or the workspace is switched. Reprise knows this for windows it has seen out of view since the last switch.

An app that Reprise is opening is left alone until it is ready. Pinned windows and a project's own Edge are never unlinked this way. Closing a window, quitting an app and Mission Control are not minimizing, and keep the saved link. The window that macOS moves focus to afterwards is not linked until the next click or key press.

The setting needs **Koppla fönster automatiskt**. Without that, a minimized window could not be linked again by bringing it forward, so minimizing then never unlinks.

**Sparade fönsterkopplingar** under **Inställningar → Kopplingar** lists every saved app and workspace. **Glöm…** removes one after a confirmation and leaves live windows alone. **Tillåt igen** clears an earlier unlink. Links to removed workspaces are listed as **Borttagen arbetsyta** until the app's next change.

## After a restart

`restoreLinksIfNeeded()` runs after startup, after a completed switch, and when an app launches. It never opens an app, and skips those that Reprise [is opening](resume-apps.md). Links to the active workspace come first. With automatic linking on, apps that belong only to other workspaces are linked too, so that they are hidden from the first switch.

A window is linked only when all of these hold:

- Exactly one copy of the app is running from its saved installation location, and it is in one of the folders above. Both its bundle and process pass the saved signature check. Other installed copies sharing the same bundle identifier do not interfere with a location-bound link. When Reprise [opens an app](resume-apps.md) or asks a running one for a window, a bound link uses only its saved location; only a legacy link without a saved location must still resolve to a single installed copy.
- No window of the app is already linked.
- The app has exactly one open ordinary window, and it is visible. Panels, dialogs, overlays above the ordinary level and what macOS keeps of closed windows and background tabs do not count. A minimized window and one on another Space do. The window is stable for three looks and one final check. An app that has just launched gets up to 12 seconds. When the saved link names a single workspace, this condition is replaced by the one under [several windows](#several-windows).
- The window does not show a document reserved by a workspace.
- The visit, catalogue, displays, manual window actions and drag counter are unchanged, and Reprise shows no dialog or opening in progress. A change of displays starts the pass over. A change of Space does not: only the app that was being looked at just then is looked at again, and the others go on.

This does not raise, reveal, move or resize the window. Zones apply at the next switch. Each app is settled once per process, so a relaunched app gets a new attempt.

### Several windows

A saved link names an app, not a window. What it can say about several windows depends on how many workspaces it names.

- **One workspace.** Every ordinary window of the app that is in view belongs there, so no window has to be chosen. All of them are linked to that workspace once the same windows have been seen in three looks in a row. The one in front gets the saved zone, and the others get none, so that they are not laid on top of it. A window that is minimized, hidden, in full screen or on another Space is not linked this way. It is linked when it comes forward. This also covers an app that keeps surfaces which are no windows next to its one window, where the strict look for a single window never succeeds.
- **Several workspaces.** Which window belongs where is not known. Nothing is linked, and one notice asks the user to bring the right one forward. That window is linked to the active workspace with the zone saved there. Only when the app has exactly one window does that window get all of the app's saved workspaces and zones.

The weakest point of the first rule: a window that the user had left unlinked on purpose is linked too, if its app is saved on one workspace only and none of its windows is linked yet. That happens after a start of Reprise or of the app. It then shows on that workspace instead of nowhere.

### What a start puts away

At a start the active workspace is the one that was active when Reprise quit. Reprise then puts away the windows that it knows to belong only to other workspaces. A window is known that way when it has just been given links, none of them to the active workspace, in one of these ways:

1. By [the record of linked windows](#the-same-windows-after-a-restart), for a window in a process that has kept running.
2. By the app's saved link, for an app with exactly one window.
3. By the app's saved link with one workspace, for every window in view of that app, see [several windows](#several-windows).

Such a window is hidden the way a switch hides it, so a switch to one of its workspaces brings it back, and so does quitting Reprise. These are never put away:

- the window in front, or any window of the app in front when macOS does not say which one is focused. If the user has clicked or typed since the start, the window is left for good. Otherwise it is tried again while it is no longer in front, for the time given under [windows that quitting brought back](#windows-that-quitting-brought-back).
- every window of an app that the user has turned to since the start, with a click or a key press
- a window that is linked to the active workspace, or pinned
- a window that cannot be told from another window of its app, see [limits](#limits). It stays in view until the first switch.
- anything at all when **Koppla fönster automatiskt** is off, when the user has switched workspace, while Reprise shows its dial, a menu or a dialog, while a mouse button is down, or later than five minutes after the start
- a window that is linked after the start is over. The start is over when a pass has gone through every saved link without an attempt that was disturbed, and at the latest when the attempts under [windows that quitting brought back](#windows-that-quitting-brought-back) have run out.

One notice names the apps: "Lade undan Anteckningar och Kartor, som inte hör till Kod. Fönstren visas igen på sin arbetsyta eller när du tar fram dem från Dock." It is not shown for windows that Reprise had hidden when it quit less than five minutes earlier, since they were out of view then too.

The weakest point: a window of an app that is saved only on other workspaces, and that the user was reading before Reprise started without it being in front, is hidden at the start. The notice says so. Bringing it back from the Dock links it to the active workspace as well, like any window that comes forward.

Unlinked windows are never put away by a start, except those that Reprise itself had hidden when it quit less than five minutes earlier.

### A switch right after a start

A switch hides every unlinked window. Before the saved links have been looked at once, every window is unlinked, and an app that is hidden is passed over when links are restored. The dial opens at launch and restoring waits for it, so a workspace chosen there is the first thing that happens. Two steps keep that switch from hiding what belongs to the workspace:

- Just before the switch, the windows named in [the record](#the-same-windows-after-a-restart) get their links, so the switch shows and hides them as linked windows. This is one look at the apps that the record names.
- The apps whose saved link includes the chosen workspace keep their unlinked windows in view through that switch. The pass that follows links them. A window that cannot be linked then, for example one of several in an app that is saved on several workspaces, stays in view until the next switch.

Windows of other apps are hidden as unlinked, as before. Reprise knows the windows that it has hidden by their handles, so the pass after the switch links them while they are out of view: the app's only window gets all its saved workspaces, and with a saved link of one workspace every hidden window of the app gets that workspace. If the active workspace is among them, the window is shown again. An app's only window is taken to be the only one when Accessibility lists no other ordinary window and the window server shows none of the app's on any Space.

This holds until a pass has gone through every saved link without an attempt that was disturbed, for example by a drag or a locked screen. After that a switch treats an unlinked window as it always has. A reviewed or assistant switch is not changed by any of this.

Restoring waits while the dial, a menu or a dialog is open, and assistants are told that Reprise is busy. The dial that opens by itself at launch therefore closes after ten seconds if nobody uses it, as does the one that opening Reprise once more shows. No dial opens at a start at login or with `--quiet` ([recovery](recovery.md#a-start-that-nobody-asked-to-see)). Moving the pointer over it starts the ten seconds again. A key, a click or scrolling in it keeps it open until it is closed, as does opening it yourself. Restoring then starts within about half a second of closing.

### The same windows after a restart

Reprise keeps a record of which windows are linked, with their workspaces and zones, in `linked-windows.json`. When it starts, the same windows in the same processes get exactly their own links back, also when an app has several. This comes before the saved links of the apps, and the saved list is not changed by it. Pinned windows and the projects' own Edge are not recorded.

- **What names a window.** Its process number, the start time of that process and the window server's number of the window. An entry can therefore only fit the window it was written for, and it is of no use once the app has quit, the user has logged out or the Mac has restarted. This is why the record has no time limit. It holds workspaces by identifier and zones as the saved links do, which includes the name of a zone's layout. It holds no app, no app name and no window title.
- **When it is written.** Two seconds after a switch, two seconds after a window has been linked, unlinked or placed in a zone, and when Reprise quits. A zone that changes in another way, for example by undo, is written at the next of these. It is replaced in one step. If it cannot be written, or holds no links, the file is removed, so that an old record never gives a window links that it no longer has. Reading leaves the file in place.
- **Which windows it holds.** A linked window whose number is known. Reprise learns a number when the window is in view and no other window of its app in view has the same frame. The number then holds for as long as the window exists, also while it is hidden. When Reprise quits, windows that look alike are recorded too if they have the same links. A window that has never been seen alone in view since it was linked is not in the record, and is left to the saved link of its app.
- **At a start.** The record is merged with the note from the quit, see below. The note decides for the windows that it names. A window is looked for among the windows in view. One that is on another Space, minimized or hidden then, and not found within the attempts below, is left to the saved link of its app and leaves the record at the next write. The same holds for every window that has not got its links back when a reviewed or assistant switch ends the start.
- **After a run that did not end in order.** The record is at most a few seconds older than the last change. A workspace where the app has been unlinked since is left out of what a window gets from the record. What the note names is given back as it is.
- **After a run of an earlier build.** A build without the record does not keep it, so the record is then older than what that run did. A quit writes the note first and the record after it, so a note that is newer than the record shows this, and the record is removed unread. An earlier build writes no note when it quits with nothing linked and nothing hidden, or when it does not quit in order. The old record is then used. Remove `linked-windows.json` by hand when going back to a build without it.

When Reprise quits it also writes the same links into the note `hidden-windows.json`, which is used only within five minutes. An earlier build reads the note and ignores the record.

An app can be slow to answer when Reprise quits, and a window can still be on its way out of the Dock. An app with a missing window is therefore looked at up to three more times, for about a second at most. The note also counts the linked windows that were left out, by fixed reasons without names.

Nothing is linked while the screen is locked, since macOS then answers no questions about windows. The attempts wait until it is unlocked. If the screen locks, Reprise becomes busy, the displays change or the user links or moves something in the middle of a pass, the apps that remain get a new pass afterwards. Those that are done are not asked again.

**Automatisk koppling sedan start** counts how each saved app's latest attempt ended, and why the latest quit left linked windows out of the note, with fixed reasons and no names.

### Windows that quitting brought back

Quitting Reprise shows every window that it had hidden. If it starts again within five minutes, for example after an update, it puts the same windows away again, linked or not. After more than five minutes only the windows described under [what a start puts away](#what-a-start-puts-away) are put away, and unlinked windows stay in view. A window that could not be put away is tried again after 1, 2, 4, 8 and 15 seconds, counted from when the saved links have been restored. It is done only when the window is confirmed out of view. Time while Reprise's own dial, menu or dialog is open counts neither toward the five minutes nor as an attempt, and the pauses start over when it closes. Closing it with a click or a key counts as using the window in front, which then stays in view.

The windows are put away as soon as Reprise has started and has access, before the saved links are restored. Windows of an app that is linked to the active workspace wait until its link has been restored, so they are not hidden and then shown again. Such apps are restored first, and an app with several windows does not wait, since its link is not restored by itself. Links of windows that have been put away are restored without showing them.

The list comes from a small note, `hidden-windows.json`, that Reprise writes when it quits and deletes as soon as it starts. The note is used only if the active workspace is still the one from the start and **Koppla fönster automatiskt** is on. These windows are left in view:

- windows linked here or pinned, and the focused window
- all windows of an app that the user has turned to since the start, with a click or key press. macOS also moves focus by itself when Reprise quits, and that does not count.
- windows in a process that has been restarted
- windows that cannot be told apart, see [limits](#limits)
- unlinked windows of Finder and other apps that are never hidden as a whole, as in a [switch](#switching). They would go to the Dock one by one, and no workspace would bring them back.

**Inställningar → Kopplingar → Automatisk koppling, utfall…** also counts how many windows were put away and why others were not. It holds reasons only, never names.

Quitting again brings the rest back as usual. **Mer → Visa alla dolda fönster** writes no note. Without a valid note nothing is hidden.

## Storage

`Durable/links.sqlite` uses format version 3, keying saved apps by both bundle identifier and canonical installation location (`~/` for `~/Applications`, resolved Cryptex path for Safari). Version 1 had one owner per app and optional shares; version 2 stored apps and zones by bundle identifier alone without a location. Both older versions are read cleanly. Before committing a save that upgrades from version 1 or version 2, Reprise writes the unchanged original beside it as `links-v1.sqlite` or `links-v2.sqlite`; the migration write then runs in one transaction, and enforces the 2 MiB size limit before committing so a failed save leaves the previous list readable. Older builds refuse later schema versions; to go back, quit Reprise and restore the matching backup copy.

Legacy links loaded from version 1 or version 2 have an empty location. While no exact location-bound rule for the sole installed copy exists, an unambiguous sole installation continues to work and upgrades in place on the next link save (`AutoLink.commit`, while zone-only or single-workspace edits preserve the existing key). If multiple installations share that bundle identifier or none is found, or if an exact rule for the sole copy already exists, the legacy rule never auto-restores, reopens, suggests or steals a sibling copy, and **Sparade fönsterkopplingar** flags it as **Oklar äldre koppling · Glöm och koppla om appen** until the user forgets it.

### A list that cannot be read

Every read checks the folder, the file, the format version and each row, and a list that fails is refused as a whole. Nothing is then linked or opened from it, and a new link cannot be saved over it. The file is never changed, repaired or deleted.

**Sparade fönsterkopplingar** under **Inställningar → Kopplingar** says why. **Försök igen** reads again, and **Visa mappen** opens the `Durable` folder. **Börja om med tom lista…** is offered when the list itself is at fault: damaged or altered content, a journal that cannot be used, a `-wal` or `-shm` file beside it, or a file that is a link, too large or readable for others. After one more question it moves `links.sqlite` and what lies beside it into a new folder inside `Durable`, named `Undanlagda kopplingar` with date and time. The database is moved before its journal, so a move that is cut short never leaves the database alone. The copy `links-v1.sqlite` stays where it is. Reprise then continues with an empty list. Windows that are linked now stay linked while Reprise runs, and are saved again when they are linked or placed again.

Starting over is not offered when another program holds the folder or the database, when the folder is not private, or when the list has a later format version than this build knows. The text then says so. A list from a later version is recognised by its version number alone, so it is never offered for replacement here. Start the later version, or move the file by hand.

To take an old list back, quit Reprise and move the files out of the dated folder.

## Limits

- Two windows of one app share one saved zone per workspace. It changes only when a window is placed in a zone or its zone is chosen, undone or set by an assistant, never because a window is linked, restored or brought forward. Also, which window was which is not known after a restart. Titles, frames and window order can change or coincide, and window server numbers do not survive a restart. Any of them could attach the wrong window.
- An app can say that it is hidden although its window is in view, for example if it was slow to carry out a hide that Reprise had already taken back. The window server decides what is in view. Such windows go to the Dock one by one, and so do all windows of an app where hiding has failed once.
- macOS offers no public way to get a window's number from Accessibility. For the note at quit and for the record, Reprise matches process and frame within two points. If an app has several windows with the same frame, they are used at quit only when all of them were hidden, and otherwise stay in view. While Reprise runs, a window whose frame another window of its app shares gets no number and is not recorded. A window is matched only while it is in view, never while it is hidden or on another Space.
- The record of linked windows holds what Reprise has seen. A window that was linked while out of view, for example by its app's saved link after a switch, enters the record only after a switch to one of its workspaces.
- Minimizing by another tool, or by the app itself, counts as the user's if it happens within 3 seconds of a click or key press. Later than that, it is unlinked a moment later instead. An app that refuses to be observed is asked three times and then left alone.
- If window control is taken away in System Settings while Reprise runs, Reprise notices within two seconds and says so. When it is given back, the watches for windows that come forward and for windows that are minimized are made anew, and the saved links are restored as after a start. A loss and a grant within those two seconds pass unseen. The watches can then stay silent until an app is quit and opened again, or Reprise is restarted. Whether macOS really silences a watch at a loss has not been measured, since that needs the permission to be switched off by hand.
- **Hide Others** hides every other app, so all their windows linked here are unlinked at once. The notice gives the number.
- Hiding covers the Space or Spaces in view. Windows on other Spaces are not touched.
- An app that does not answer costs one read of at most 0.4 seconds when Reprise looks for unlinked windows, and its unlinked windows are left in view for that switch. That search starts no new read after one second in total, so many such apps can leave some windows in view. The notice after the switch says so. At a switch, linked windows of an app that does not answer are still read one by one. The look for linked windows out of view asks such an app once. After one missing answer its other windows are left as they are in that look. An app with more than 256 windows counts as not answering. The time with many real windows has not been measured. **Senaste byte** under **Fönsterlägen** shows it for each switch.
- Two kinds of hidden AppKit surface are not counted as windows. One is the backing surface of a menu bar, matched against the actual screen geometry. The other is the 500 × 500 surface that AppKit keeps at the lower left corner of the primary display after text input starts. It is accepted once per process, only with that exact geometry and only when macOS lists its window number on no Space. A minimized window with exactly that frame on another Space could be mistaken for it. This case has not been tested.
- Some apps keep other hidden surfaces. With a saved link of one workspace their windows in view are linked after a restart, see [several windows](#several-windows). With a saved link of several workspaces they are not, since Reprise cannot tell such a surface from a second window on another Space. Bringing the window forward still works. Which apps this concerns has not been measured.
- Web apps and other locally signed apps are bound to their bundle identifier and canonical installation location, see [strict and local identity](#strict-and-local-identity). Wait-less upgrades from version 1 or 2 without a saved location only apply to a single installed copy.
- A drag or window action during a restore check stops that attempt. A new one follows by itself.
- A signature check that does not end within 60 seconds is not an answer about the app. Nothing is linked or reported, and the next pass checks again. The same check is not started again while it is still running.

## Manual check

Use disposable signed apps in `/Applications` and two empty workspaces, Alfa and Beta.

1. Switch to Alfa. Every window is hidden. Bring one forward with a click in the Dock and wait two seconds. One short notice names the app and Alfa.
2. Drag it to zone 1. Switch to Beta, bring the same window forward and drag it to zone 2. Switch five times. The window must be in the right zone each time.
3. Click a third app and leave it within a second. It must not be linked.
4. Use Hyper + W in Alfa. The first press must only say that the window is linked already. Press again within three seconds. The window must be minimized at once and remain linked in Beta. Bring it forward in Alfa. It must be linked again. Repeat steps 1 and 4 on every workspace. The result must be the same.
5. Minimize a linked window with the yellow button, another with Command + M and a third by double-clicking its title bar. One notice each must say that it was unlinked here only. Bring one forward from the Dock. It must be linked again with its old zone. Hide an app with Command + H. It must be unlinked too. Close a window. The link must remain, and the window must come back at the next visit.
6. Quit Reprise in Beta. Every window that it hid must return. Start it again within five minutes. The same windows must be hidden again, but not one that you brought forward meanwhile. Wait more than five minutes instead. The windows that are linked only to Alfa must be hidden again, a notice must name their apps and Beta, and a switch to Alfa must show them. Unlinked windows and the window in front must stay in view. Then quit Reprise in Beta, quit and reopen one app that is saved only on Alfa and has one window, and start Reprise. That window must be put away with the same notice. Repeat with an app that is saved only on Alfa and shows two windows. Both must be put away, and a switch to Alfa must show both. Choose Alfa in the dial that opens at the next start instead: the windows that are saved on Alfa must stay in view through the switch and be linked a moment later.
7. Turn **Koppla fönster automatiskt** off. Unlinked windows must stay in view at a switch, and nothing may be linked by focus.
