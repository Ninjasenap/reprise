# Workflow and settings

**Status: proposed targets.** Nothing here reports completed work. An item is met only when its checks pass on a recorded revision. Platform-dependent items also need a live test on the target Mac. Numeric limits are initial proposals.

All fixtures use invented projects `Alfa` and `Beta`, disposable windows and temporary databases. Automated tests never touch the real desktop, network, accounts or profiles.

## Changes to earlier criteria

If accepted, these targets amend the criteria below. Until then, the earlier rule applies.

| Earlier rule | Proposed change |
| --- | --- |
| WS-01, one owning workspace per window | SHARE-02 allows one window in a selected subset of projects. |
| WS-02, switchers show only current and pinned items | SWITCH-01 adds unassigned windows. |
| WS-02a, no system animation setting may change | ANIM-02 allows a change the user explicitly makes. |
| AI-09, CFG-03, approval of each exact agent change | AGENT-02 allows a bounded grant for named actions. Everything else still needs approval. |

## Shift activation

**SHIFT-01 Late press.** Pressing Shift at any point during an eligible window drag shows the zones, with no need to restart the drag. Releasing Shift hides them. Pressing it again in the same drag shows them again.

- Test Shift before mouse-down, on the first drag event, and 50, 500 and 2000 ms into the drag.
- Target: zones visible within 100 ms of the press when window reads respond normally.

**SHIFT-02 Brief read lag.** A slow or missing frame read delays the preview but does not end an otherwise valid drag. Retry on the same window while the button is down.

- Test delays of 50, 150 and 300 ms, one missing frame, and Shift pressed during a blocked read.
- A changed window, owner or press, or lost permission, still cancels.

**SHIFT-03 Safe drop.** Recovery from lag never weakens drop checks. Place once, only after verified motion of the same focused window, with Shift held at mouse-up.

- Text selection, file drags, resizing, Escape and an unverified release place nothing. Undo restores the first observed frame.

## Settings panel

**SET-01 Native panel.** One keyboard-accessible macOS settings window covers workspaces, layouts, shortcuts, appearance, animation and agent access. It works offline, uses Swedish labels and shows the scope of each setting.

**SET-02 Rebindable shortcuts.** Every Reprise shortcut can be recorded, cleared or reset. A new binding works without relaunch, and menus and help show it.

- Register the new key before releasing the old one. If registration or saving fails, keep the old binding working.
- Reject duplicates by naming the conflicting action. Never assign Hyper + V.
- Test reload, reset one, reset all, a taken key and a failed save with a synthetic registry.
- Registration was measured to report no error for a key that another app holds. No text may therefore claim that such a key is detected, or that every shortcut works because none was refused.

**SET-03 Accessible themes.** Offer built-in light, dark and high-contrast themes, plus custom themes that can be created, duplicated, renamed and deleted.

- Require contrast of at least 4.5:1 for text and 3:1 for selection outlines. Explain a failing colour and block saving it.
- Selection stays distinguishable without colour. Honour Increase Contrast and Reduce Transparency.
- Deleting the theme in use returns to a built-in theme. Built-in themes cannot be deleted.

**SET-04 Local storage and rollback.** Store shortcuts, themes and other persistent settings in the private local SQLite database, using versioned, revision-checked transactions.

- Migrate a synthetic older database without losing fields. Interrupt migration at each stage and verify the original remains readable.
- A stale edit, invalid value or failed write leaves both the stored and the active settings unchanged. One undo restores the previous batch.

**SET-05 A file that cannot be read.** A settings file that fails a strict check turns its feature off without changing the file, and the settings pane for that feature offers a way back.

- The pane names the cause. Test damaged content, a file beside it, a link, a file readable for others, a folder in use, a folder that is not private and a later format version, each with a synthetic file in a temporary folder.
- One action moves the file and what lies beside it into a new dated folder in the same private folder, after a confirmation, and continues with defaults or an empty list. The result names the folder. Nothing is deleted or overwritten, also when the action is repeated within one second.
- The action is absent for a file that is only in use, for a folder that is not private and for a file from a later version, and the text says which. A file that can be read by the time of the move stays where it is.
- Cancel the confirmation. Nothing may move.

**SET-06 Start at login.** A switch in the settings adds or removes the app itself as a login item, and shows the status that macOS reports: on, off, waiting for approval or unknown, each in words and with its own symbol.

- The switch never shows what was asked for. Test a refusal, a registration that waits for approval, and a change made in System Settings while the panel is open, with a stand-in for the service.
- Automated tests never register or unregister anything. Verify registration, approval and the next login by hand on the target Mac, with the installed build.

**SET-07 About.** The settings show the name, the version and the build of the running copy, read from the app's own property list. A value that cannot be read is shown as unknown, never guessed.

## Workspaces and layouts

**SPACE-01 Two to twelve.** Users can add, name, reorder and remove workspaces, keeping between 2 and 12. IDs, assignments and dial positions survive renaming and restart.

- Test 2, 3, 8 and 12. Block removal at 2 and creation at 12, with an explanation.
- Before removal, preview the affected windows and settings. Never close windows or delete files, conversations or profiles.
- A database already outside the range opens without data loss and asks the user to resolve it.

**GRID-01 Splits per column.** Each column has its own vertical split. Allow 1–4 rows per column, at least 10% per row, and up to 12 zones in total.

- Fixture: columns 26/37/37 on 5120 × 1400 usable points, with only the middle column split 60/40. Expect four zones, with middle heights of 840 and 560.
- Changing one column's split leaves the others unchanged. Test rounding for gaps and overlaps.

**GRID-02 One geometry everywhere.** The editor, drag overlay, keyboard picker, previews and agent proposals show identical zones. Number them by top edge, then left edge.

- Existing one- and two-row layouts migrate with the same frames and numbers.
- Pointer, keyboard and VoiceOver users can edit every split. Cancel changes nothing.

## Animation

**ANIM-01 Reprise animation.** Users can turn off Reprise's own animations. Reduce Motion always takes precedence. This setting changes nothing in macOS.

**ANIM-02 macOS animation.** List each supported macOS setting separately with its current value, its effect outside Reprise and any restart it needs. Change it only on an explicit user action.

- Save the original value, including "not set", before writing. Verify afterwards and offer restore.
- If the value has since changed elsewhere, ask before restoring. Test a failed write, a crash between save and write, and an unsupported macOS version.
- Never restart the Dock or another process without separate consent. Agents cannot change these settings.

**ANIM-03 Switching without animation.** Use an animation-free path wherever macOS permits and ownership checks pass. Otherwise complete the switch safely and name the reason for any remaining animation.

- Verify with a screen recording on the target Mac. Internal timing alone is not evidence. Never disable system protections or hide unrelated windows to avoid animation.

## Workspace switcher

**SWITCH-01 Contents.** The switcher shows windows from the active workspace, pinned or shared windows that include it, and all unassigned apps. Windows belonging only to other workspaces are absent, including from accessibility labels.

- For an app with windows in Alfa, Beta and unassigned, Alfa's switcher shows only the Alfa and unassigned windows.
- Choosing an unassigned window in the switcher focuses it without assigning it.

**SWITCH-02 Cmd+Tab behaviour.** The desired binding is Cmd+Tab: hold to browse, Tab forward, Shift+Tab back, release to select, Escape to cancel. Order by recent use.

- Enable replacement only by explicit choice, after a live test shows it is reliable. Otherwise offer another shortcut and state the limitation.
- Turning it off, quitting, crashing or losing permission must leave the standard macOS switcher working.
- Handle a window that closes, or a workspace that changes, while the switcher is open.

## Independent sessions and shared windows

**SHARE-01 Independent first.** When opening an app in a project, first try a verified separate window, and a separate session where required. Report window, content and account separation individually.

**SHARE-02 Selected sharing.** If independence is unavailable, offer to share one exact window among projects the user selects. Never default to all projects.

- Share one window between Alfa and Beta, but not a third project, `Gamma`. It must be absent from Gamma's switcher and layout.
- Linking the window with the shortcut or menu in Beta shares it with Beta, without an error or an extra dialog, and names both projects. Repeating it in either project unlinks the window there only.
- Repeat after Alfa's window was minimized by a switch and brought back from the Dock in Beta. A hidden or uncertain window must be refused.
- A pinned window, a dedicated Edge window and a project's saved document are refused with a reason. An ordinary Edge window is never refused.
- State that content, account and unsaved edits are shared. Never offer sharing where the project requires isolation.

**SHARE-03 Zone per project.** A shared window remembers a separate zone for each project and display. Move it only after rechecking its identity.

- Use zone 1 in Alfa and zone 3 in Beta, then switch five times. No duplicate window or cross-project layout change may appear.
- If a move fails, restore the previous frame where safe and report the result. Unlinking in Beta leaves Alfa's assignment and the open window intact.
- A window on one project has a zone too. Change the layout's widths, and the zone number must remain. Change the number of zones in a column, and the window must stay where it is.

## Automatic workspaces

**AUTO-01 Switch to a clean workspace.** A switch the user starts hides every ordinary window that does not belong to the destination, linked or not.

- With linked, unlinked and pinned windows open in Alfa, switch to an empty Beta. Only the pinned one stays. Switch back. The linked windows return. The unlinked one stays hidden until it is brought forward or Reprise quits.
- With linked windows in Alfa, bring another app forward in Beta. It must be hidden on return to Alfa, also after several switches and with an unlinked window from before in view.
- An unlinked window the user minimized, an unlinked app the user hid and a full screen window are never changed. A linked window is brought out where it is linked.
- A window that cannot be read or hidden must not stop the switch, linked or not. Only a request whose outcome is unknown, or a failed save, rolls it back.
- Quitting Reprise brings back everything it hid. A start within five minutes hides the same windows again within about 2 seconds, and at most 5, except those linked here, pinned, focused, turned to since the start or impossible to tell apart. A later start, a missing or damaged note and a changed workspace hide nothing.

**AUTO-02 Link what the user brings forward.** A standard window that stays in front for 0.6 to 0.8 seconds after a click or key press is linked and saved, with a notice at the window and no dialog. The same sequence gives the same result on every workspace.

- Test a second window of the same app, a glance under half a second, an app that shows itself, a dialog, a drag in progress and the focus change after a switch. Only the first is linked.
- Type and click in a window that was already in front when the workspace became active. It must not be linked there.
- A click in the Dock right after a switch, a press that macOS counts late, a window still on its way out of the Dock, a slow app, a dial opened meanwhile, a launcher and a window that was unlinked here before must all end in a link.
- Every refusal has a reason code. The diagnostic list shows counts per reason and workspace position, and no names.
- An ordinary Edge window is linked like any other. A project's own Edge window never is.
- Turning **Koppla fönster automatiskt** off restores manual linking, shows hidden unlinked windows and leaves them alone from then on.

**AUTO-03 Open what is linked.** A switch the user starts opens the linked apps that are not running, once per visit, and puts each main window in its saved zone.

- Test a cold start with one window, one with two windows, an Apple app, an app that is already running, a switch away during launch and an app whose signature no longer matches.
- For an app with a saved location, verify that the running process runs from that exact canonical location (no fallback to a sibling sharing the bundle identifier). Reopen only that bundle and launch a new instance when a sibling is already running.
- Before showing and linking a single running window via switch restore or Krans, verify the saved signature against that process and bundle.
- Switch away while an app is starting, with typing on the next workspace. The app is linked only where it was opened for, and hidden elsewhere. Quitting Reprise brings it back.
- A linked app that runs without a window is asked for one. Its only window elsewhere is brought here. Several windows are left alone.
- Starting Reprise, a reviewed switch and passing through a workspace open nothing.
- Keep typing in another app throughout. Reprise must not move focus.

**AUTO-04 Bounded wait.** Apps that do not answer must not delay a switch without limit. Looking for unlinked windows ends within one second plus one read, whatever the number of apps and windows.

**AUTO-05 A linked window is in view.** Unlinking a window minimizes it at once, and minimizing a linked window or hiding its app unlinks it. Both concern the active workspace only and are saved at once.

- A window that cannot be minimized is still unlinked, and the notice says so.
- Minimize with the yellow button, Command + M and a double-click in the title bar, also for a window that is not in front. Each is unlinked here with one notice and no dialog.
- Bring it forward again. It is linked here with its earlier zone.
- The first Hyper + W on a linked window changes nothing and says so. The second within three seconds unlinks. Another window or workspace in between starts over.
- A minimize that could not be handled at once is looked at again. No linked window may stay out of view.
- Closing, quitting, Mission Control, sleep, lock, a display change, a workspace switch, an app that Reprise opens and Reprise quitting never unlink anything. Linked windows that go out of view for such a reason are brought out again.
- Pinned windows and a project's own Edge are never unlinked this way.
- With two windows of one app linked here, minimizing one keeps the saved link.

**AUTO-06 Show what is linked.** The status menu lists every window linked to the active workspace with app, zone number, and pinned or shared state in words and symbols. It says when the window in front is not linked.

## Persistent window links

**LINK-01 Save at once.** Linking, moving or choosing a zone saves the window's app (keyed by bundle identifier and canonical installation location) without a prompt. A saved link names an app installation and its workspaces, so the number of windows never prevents saving.

- Test an app with two windows, a hidden surface, a subfolder of Applications and an Apple app. Each is saved with its canonical location (`~/` for `~/Applications`, resolved Cryptex target for Safari).
- Test two distinct signed installations in standard folders that share the same `CFBundleIdentifier` and team. Each keeps independent workspace links, zones, exclusions, dial state, settings rows and undo history.
- Test Safari, and an ad hoc signed app in an application folder, such as a web app from Edge. Each is saved, the second by its bundle identifier and canonical location.
- Test an unsigned app, an app whose signature names another identifier, and an app outside the application folders. Each says that nothing was saved.
- Link an ad hoc build of an app that is saved with its signer. The saved link is unchanged, and the notice says that the signature could not be confirmed.
- Link two windows of one app in Alfa and Beta. Both projects are saved, each with its own zone.
- Version 1 and version 2 databases load with legacy empty locations. Legacy rules resolve only when one installation exists and no exact rule shadows them, upgrade in place on the next link save (`commit`), keep unchanged copies (`links-v1.sqlite` / `links-v2.sqlite`), and flag ambiguous entries in Settings. Saves enforce the 2 MiB size limit before `COMMIT` so the previous database stays readable on refusal.
- Pins are not saved. Document references stay unchanged.

**LINK-02 Unlink one project.** Unlinking with the shortcut or menu affects the active project only, also where the window was first linked. A switch there no longer opens the app.

- Unlink in Alfa. Beta's link and zone must remain, and a switch to Beta still opens the app.
- Restart. The app must not be linked in Alfa by itself. Bring its window forward there. It is linked again.
- Closing the window, quitting the app and quitting Reprise must keep the link.

**LINK-03 Restore from any project.** After a restart, the app's only window gets every saved project and zone, wherever Reprise starts.

- With several windows, nothing is linked until the user brings one forward.

**LINK-04 Edge as an ordinary app.** Edge follows the same rules as every other app. Reprise never reads Edge's own folder, and Edge chooses which profile to open.

- Link one Edge window in Alfa and share it with Beta, with a different zone in each. Restart Reprise, then quit Edge and switch to each project. Zones and links must hold.
- Have two Edge windows open. Each is linked only where it is brought forward.
- Repeat both with a project's own Edge running, also one from before a restart of Reprise. The ordinary Edge must still be linked and opened, and the project's window must stay with its project.
- Unlink or place a project's own Edge window. The ordinary Edge's link and zone must not change.
- A damaged or stale lock in a project's profile must never cause an ordinary Edge window to be refused.

## Exact project reopening

**OPEN-01 After closing or restart.** An explicit project request can reopen its saved resources when their apps are closed, including after a Mac restart. Restore the exact saved document, ordered links, conversation, profile and zones where supported.

- Fixture: one document, three ordered links, a conversation reference and a four-zone layout. Repeat with apps running, apps closed and after restart.
- Repeating the request creates no duplicates. A delayed window never takes focus from another project.

**OPEN-02 Honest result.** Preview what will open. Then report each item as reused, opened, needing action or failed.

- Never substitute a similar title, file, conversation or profile. Never claim to restore unsaved content the app did not retain.
- Interrupt after the first window opens. On retry, reconcile what exists before opening anything else. Cancelling keeps documents and open windows.

## Conversational control

**AGENT-01 Useful actions.** From a conversation, an authorised agent can create a layout, switch workspace, and assign a verified window to a project and zone. Manual controls stay fully usable without an agent.

- Fixture request: "Create 26/37/37 with the middle column split in two, switch to Beta and put the selected document in zone 2."
- Refer to windows by short-lived opaque references. Ask when a window or project is ambiguous. Never act on title alone.

**AGENT-02 Scoped authority.** Access is off by default. A local grant names the client, projects, allowed actions and expiry. The user can view and revoke it at any time.

- An agent cannot extend its own grant, grant macOS permissions or act outside the listed projects and actions.
- Test expiry, revocation before and between steps, a replayed request and a stale window reference. Revocation stops the next effect and reports completed steps.
- Text inside documents, pages and window titles never grants authority.

**AGENT-03 Verify and undo.** Recheck authority, window identity, revision and display before every effect. Report the observed outcome for each step.

- If the second of three steps fails, stop, roll back where safe and list anything not reversed. Undo never overwrites a later manual change.
- An uncertain effect is never repeated automatically.

**AGENT-04 Integrations.** ChatGPT, Claude and Gemini are eventual clients of the same local, versioned contract. Claim support per client only after a live test of connection, action, revocation and disconnection.

- Contract tests use a fake client with no network. Removing one integration affects neither the others nor manual use.

## Privacy checks

**PRIV-01 Minimal disclosure.** Send nothing to an agent or service without a grant that covers it. By default, omit titles, paths, URLs, account names, document content and out-of-scope projects.

- Put the marker `SYNTHETIC-PRIVATE` in every private Beta field. Exercise previews, errors, logs, exports and agent responses under an Alfa-only grant. The marker must never appear.
- Before the user shares more, show the exact data and recipient. Cancelling sends nothing.

**PRIV-02 Local removal.** Users can delete custom themes, grants and saved resource references. Undo and database recovery never reactivate a revoked grant.

## System access

**ACCESS-01 Ask at launch.** Without window control, an ordinary launch lets macOS show its own request, at most once. A grant takes effect without a restart or opening the menu.

- Launch without access. One system dialog appears and Krans does not cover it. Grant access and confirm that a notice appears and drag zones work.
- Launch with access, and run each diagnostic mode without it. No dialog appears.
- Decline. Krans still works, and the menu opens the exact settings page.

**ACCESS-02 No reading of other apps' data.** Reprise never opens the data folder of Edge or any other app, so macOS never asks about it. Never recommend Full Disk Access.

## Combined acceptance run

1. Create Alfa and Beta with different themes, uneven column splits and one shared synthetic window. Relaunch and verify every setting.
2. Start a drag, press Shift late during a 150 ms read delay, then drop once. Undo and verify the original frame.
3. Switch five times. Check the shared window's zone, the switcher contents and that unassigned apps remain available.
4. Grant an agent access to Beta only. Complete the fixture request, then revoke access between two steps of a second request. Verify that no later step runs.
5. Close the fixture apps, restart the Mac and reopen Beta. Compare each resource and zone with the saved state.
6. Restore the original macOS animation values and shortcuts. Record the revision, macOS version, app versions, and each result as passed, failed or untested.
