# Saved window links

Reprise remembers which workspaces an app belongs to, and one zone per workspace. It saves this at once when a window is linked, moved or placed in a zone, without a prompt. After a restart, a matching window is linked again. If the app is not running, Reprise [opens it](resume-apps.md) when the user switches to one of its workspaces.

## How a window is linked

A window can belong to several workspaces. All of them are equal. There are three ways to link it to the active one:

- **Bring it forward.** With **Koppla fönster automatiskt** on, which is the default, a window is linked once it has been in front for about 1.5 seconds after a click or key press.
- **Place it in a zone** by dragging, with the keyboard, from the menu or by arranging the workspace. This links it if needed and saves the zone for this workspace only. With the setting off, only windows already linked here keep a zone.
- **Hyper + W** or **Koppla eller lossa fönster**. The same command again unlinks it from this workspace only.

A window that comes forward is not linked automatically if:

- no click or key press has happened since Reprise last acted, or the latest one is more than 10 seconds old. Within 30 seconds of an app's launch, the limit is 30 seconds. Reprise reads only counts and times, never which key or where.
- it is a dialog, sheet or panel, blocks the rest of its app, is full screen or belongs to Reprise
- a drag, menu, dialog, dial or zone picker is in use. Reprise waits up to 10 seconds for it to end.
- it is pinned, belongs to a project's own Edge, or shows the saved document of another workspace
- the user has unlinked its app here

Closing a Reprise dialog returns focus to the app behind it, and that does not link. Neither does a window that is already in front when Reprise starts or when a workspace becomes active, however much the user types or clicks in it. Focus changes during the first half second after a switch count as part of the switch. Click another window first, or use one of the other two ways.

## Switching

When the user switches workspace with the setting on, every ordinary window on the current Space that does not belong to the destination is hidden, linked or not. Pinned windows stay. Only linked and pinned windows are shown with a workspace. An unlinked window stays hidden until the user brings it forward, for example from the Dock, or until Reprise quits. A window that was merely in view in a workspace never becomes part of it.

A project's own Edge window follows its project. One left over from an earlier Reprise run cannot be linked this way. Until Reprise quits, it belongs to the workspace where the user last brought it forward.

- Full screen windows, and windows that cannot be minimized, are left alone.
- Windows that the user minimized stay minimized, and apps that the user hid stay hidden.
- An unlinked window that cannot be hidden never stops the switch. It is left alone until it is linked. A linked window that fails still rolls the whole switch back.
- Quitting Reprise brings back everything it hid. Turning the setting off brings back every unlinked window. After a crash, look in the Dock.
- Reviewed and assistant switches hide only linked windows and unlinked ones that an earlier switch has already hidden.

After the switch, each linked window with a zone in the destination moves there, also to another display. A window within two points of its zone is not moved. If one window refuses its zone, the others are still placed.

## Zones

- Moving a window freely keeps its saved zone, which applies again at the next visit.
- New widths or heights in the workspace's layout keep the zone number, as long as each column has as many zones as before. With any other structure, the window stays where it is until it is placed again.
- A zone from a quick layout that differs from the workspace's own keeps the proportions of that quick layout.
- The zone names a display. If that display is missing, the window is not moved.
- **Ångra placering** also restores the zone that was saved before. It does not unlink a window that the placement linked.

## What is saved

A saved link names an app, not a window. Any number of windows can therefore be saved. The result is the union of their workspaces, and the latest placement in a workspace decides the app's zone there.

- The app is in `/Applications`, `/System/Applications` or `~/Applications`, or a subfolder of one of them.
- It is signed by Apple, for the Mac App Store or with a Developer ID, and both the bundle and the running process satisfy its designated requirement. Ad hoc and locally signed apps are refused, since their identity changes with every build.
- It is an ordinary app, not a background app.

Other windows can still be linked until Reprise quits, and the notice says so. The same policy (`LinkPolicy`) decides which apps Reprise opens.

Edge is saved like any other app, with [some extra rules](edge-profiles.md#saved-links), since Reprise cannot see which profile a window uses. Preview versions of Edge and its web apps are not saved.

Builds without support for Edge refuse a list that contains it. They leave the file unchanged, but link nothing from it. To go back to such a build, restore the list from a backup.

The file holds the bundle identifier, the signature identity, workspace IDs, the workspaces where the app was unlinked, and the zones with display ID and layout. Titles, documents, paths and window frames are not stored. A restored window may show a different document. Pins are never saved.

## Unlinking

Hyper + W removes the window from the active workspace, also if it was first linked there. Other workspaces keep it. If no other window of the app is linked here, the app is saved as unlinked here. Neither focus nor a restart links it here again, and a switch here no longer opens it, until the user links it with Hyper + W or places it in a zone here.

If another window of the app is still linked here, the saved link stays and only this window is kept out, until Reprise quits. Moving a window to another workspace also counts as unlinking it from the one it left.

Closing a window, quitting its app or quitting Reprise is not unlinking.

**Sparade fönsterkopplingar** lists every saved app and workspace. **Glöm** removes one and leaves live windows alone. **Tillåt … igen** clears an earlier unlink. Links to removed workspaces are listed as **Borttagen arbetsyta** until the app's next change.

## After a restart

`restoreLinksIfNeeded()` runs after startup, after a completed switch, and when an app launches. It never opens an app, and skips those that Reprise [is opening](resume-apps.md). Links to the active workspace come first. With automatic linking on, apps that belong only to other workspaces are linked too, so that they are hidden from the first switch.

A window is linked only when all of these hold:

- Exactly one copy of the app is running, from the only installed copy in the folders above. An app directly in `/Applications` is compared only with other copies there. Both its bundle and process pass the saved signature check.
- No window of the app is already linked.
- The app exposes exactly one standard, visible window, stable for three looks and one final check. An app that has just launched gets up to 12 seconds.
- The window does not show a document reserved by a workspace.
- The visit, catalogue, displays, manual window actions and drag counter are unchanged, and Reprise shows no dialog or opening in progress.

This does not raise, reveal, move or resize the window. Zones apply at the next switch. Each app is settled once per process, so a relaunched app gets a new attempt.

If the app shows several windows, nothing is linked and one notice asks the user to bring the right one forward. That window is linked to the active workspace with the zone saved there. When a linked window is the app's only one, it gets all of the app's saved workspaces and zones.

## Storage

`Durable/links.sqlite` uses format version 2. Version 1 had one owner per app and optional shares. It is read as it is, with the owner and shares as equal workspaces. The first save converts it in one transaction and leaves the original beside it as `links-v1.sqlite`. Older builds refuse version 2. To go back, quit Reprise and restore that copy.

## Limits

- Two windows of one app share one saved zone per workspace, and which window was which is not known after a restart. Titles, frames and window order can change or coincide, and window server numbers do not survive a restart. Any of them could attach the wrong window.
- Hiding covers the Space or Spaces in view. Windows on other Spaces are not touched.
- An app that does not answer costs one read of at most 0.4 seconds when Reprise looks for unlinked windows, and its unlinked windows are left in view for that switch. That search starts no new read after one second in total, so many such apps can leave some windows in view. The notice after the switch says so. Linked windows of an app that does not answer are still read one by one. The time with many real windows has not been measured. **Senaste byte** under **Fönsterlägen** shows it for each switch.
- Two kinds of hidden AppKit surface are not counted as windows. One is the backing surface of a menu bar, matched against the actual screen geometry. The other is the 500 × 500 surface that AppKit keeps at the lower left corner of the primary display after text input starts. It is accepted once per process, only with that exact geometry and only when macOS lists its window number on no Space. A minimized window with exactly that frame on another Space could be mistaken for it. This case has not been tested.
- Some apps keep other hidden surfaces. They are saved, but not linked automatically after a restart. Bringing the window forward still works.
- Finder is not in an application folder and is not saved.
- A drag or window action during a restore check stops that attempt. The next trigger tries again.

## Manual check

Use disposable signed apps in `/Applications` and two empty workspaces, Alfa and Beta.

1. Switch to Alfa. Every window is hidden. Bring one forward with a click in the Dock and wait two seconds. One short notice names the app and Alfa.
2. Drag it to zone 1. Switch to Beta, bring the same window forward and drag it to zone 2. Switch five times. The window must be in the right zone each time.
3. Click a third app and leave it within a second. It must not be linked.
4. Use Hyper + W in Alfa. The window must remain in Beta. Bring it forward in Alfa, restart Reprise and bring it forward again. It must not be linked in Alfa until it is placed in a zone there.
5. Minimize one window and hide one app yourself. Switch back and forth. Both must stay as they were.
6. Quit Reprise in Beta. Every window that it hid must return.
7. Turn the setting off. Unlinked windows must stay in view at a switch, and nothing may be linked by focus.
