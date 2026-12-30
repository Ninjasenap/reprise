# Native development build

This guide covers the source changes after `f1912f4`. The installed diagnostics below cover earlier builds. The current changes still need an installed test.

## Choose a workspace

`Reprise` is a SwiftPM menu bar app for up to twelve workspaces. A new catalogue starts with six empty workspaces. The very first start opens [a guide](../first-run.md) in place of Krans: what Reprise does, why it needs window control before macOS asks, names for the first workspaces, one choice of modifiers for all shortcuts, and three things to try. Open it again with **Visa guiden…** under **Inställningar → Allmänt**. Krans shows up to eight projects on one page. Larger catalogues use two pages with up to six each. The active workspace stays blue, even when highlighted. The highlighted sector gets a white outline, its name in the hub and, unless active, a peach fill. Each workspace has an icon that follows its name, for example a chat bubble for "Kommunikation". Click the icon in **Inställningar → Arbetsytor** to choose another. Use **Tillbaka till…** in the status menu to revisit the previous workspace.

Look for the segmented ring with a compass needle in the menu bar. Hover for the current workspace and registered shortcuts. If a key is unavailable, the menu lists a working alias when available. Choose **Kortkommandon och hjälp…** for details or **Försök aktivera…** to retry only missing shortcuts after resolving a conflict. No relaunch is needed.

Open Krans with Control + Command + K or choose **Visa Krans**. Highlight a workspace. Return switches immediately. Press **R** without modifiers to review its resources and layout before switching. Alternatively choose **Mer → Granska arbetsyta i Krans…** in the status menu and select a sector to review it, including the active project. Escape cancels. The dial selects the exact project even when its name resembles a command. R is local to the keyboard switch dial and requires an idle Reprise. On a small screen the ring is smaller and so are the texts in its middle. When they cannot all be there, the hint for R goes first and then the number of links. R works without the hint.

Reprise tries to focus the most recently used linked window that is still available and unminimized. A new left click interrupts that attempt. The click that chose the workspace in the dial, a menu or a dialog belongs to the switch: its button may be let go once, and macOS may count its press once, up to half a second late. Any click after that interrupts. macOS only passes the activation on, and the app acts on it a moment later. The app therefore has up to a fifth of a second to confirm the exact foreground window. That wait is on the main thread and is the most that a switch gets slower when an app never confirms. A switch that is confirmed at once waits for nothing. If the app does not confirm, the switch stays in effect and the notice says **Kontrollera fönsterfokus**. Check **Fönster här** to choose a window. Reprise asks again but never repeats the activation, neither then nor in the background.

The linked windows are put in their zones whether or not focus was confirmed. A new left click still stops the placement. A window that is minimized or hidden with its app is left as it is. Once it is shown, choose the workspace again to put it in its zone. Up to and including revision de9e7f9, an unconfirmed focus left every window of the workspace where it was, also a window shared with the workspace that the user came from.

Highlighting a workspace opens a fan outside its sector with one icon for each linked window. Point at an icon and release, or click it, to switch and bring that window forward in one step. A badge shows the zone. Several windows of one app are numbered. A dimmed icon with a power symbol is a linked app that is not running. Choosing it opens the app, also when **Öppna kopplade appar vid byte** is off. Up to six windows are shown with names. With more, the hub names the highlighted app. In the keyboard dial, press Up to go out into the fan, Left and Right to move and Down to return. Krans never shows document titles or web addresses.

Above the ring is a row with every open app. While the row is there, a workspace without links or saved resources says **Dra en app till arbetsytan** in the middle of the ring. A check mark shows which of them are linked to the highlighted workspace, and a dimmed icon is an app without a window. Click an icon to bring the app's latest window forward here and link it. Drag it to a workspace to link it there. The dial stays open, so several can be placed one after another. Drag an icon out of a workspace's fan to unlink it. Dragged to another workspace instead, it is linked there as well. The label at the pointer says what letting go would do, with the workspace's whole name on a second line when it is long, and Escape cancels the drag. If an app without a window is linked here, Reprise asks it for one and links it once it is in view. In the keyboard dial, press Up again from the fan to reach the row, Left and Right to move, **L** to link to the highlighted workspace, **Delete** to unlink and Return to open. Delete also unlinks the highlighted app in the fan. A pinned app and a project's own Edge cannot be dragged. A very low screen with many apps has no room for the row.

| Shortcut | Action |
| --- | --- |
| Hold Hyper + D | Point and release D to switch. The hub, an unchanged pointer or Escape cancels. |
| Control + Command + K (⌃⌘K) or Hyper + K | Open Krans, then use arrows and Return or click. |
| Hyper + B | Return to the previous workspace. Press again to switch back. |
| Hyper + E or Hyper + F | Search workspaces. Return switches, or previews when there are resources or a layout to choose. |
| Hyper + W | Link the focused standard window to this workspace, or, with a second press within three seconds, unlink it from this workspace only and minimize it. See [windows and workspaces](../workflow-settings.md#windows-and-workspaces). Eligible links are [saved automatically](../restore-links.md). |
| Hyper + P | Pin a linked window across workspaces or unpin it from its owning workspace. |
| Hyper + G | Preview the numbered zones, then move one focused window with Return. |
| Hyper + 1 | Place the front window in the second zone of a three-column layout, otherwise the first. |
| Hyper + 2 or Hyper + 3 | Arrange in halves or 30/40/30. |
| Hyper + 4 or Hyper + 6 | Use four equal columns or two rows of 33/34/33. |
| Hyper + Z | Undo the last placement in this workspace. Skip windows moved since. |
| Shift while dragging (default) | Drop in a numbered zone. Release the modifier first to cancel. |

For precise placement without dragging, press **Hyper + G**, release the keys and type a zone number or move with the arrows. The layout belongs to the focused window’s display. Numbering starts at the top left. For zone 12 type 1 then 2. Delete clears, Escape cancels and Return places only the original window. **Hyper + Z** undoes a confirmed placement. You can also use **Placera aktivt fönster** and **Välj zon…**, or select a specific zone from that menu. If the window has changed, select it again before retrying.

In **Inställningar → Layout**, open **Zoner vid dragning** for the current workspace. Select **Skift**, **Alternativ**, **Skift + Alternativ**, **Kontroll + Alternativ** or **Av**. Hold just the selected keys while dragging. **Av** disables direct activation. Placement via the menu and the layout shortcuts below still works.

Hyper means Control, Option, Shift and Command together. Keys follow physical ANSI positions. Hyper + V stays free for Alfred. During a verified drag, Hyper + 2, 3, 4 or 6 keeps that layout active until mouse-up, even after key release. Escape cancels. The help menu lists shortcuts that could not be registered.

To investigate a slow switch, choose **Inställningar → Kopplingar** and **Senaste byte…**. For a completed switch you can see how many entire apps were hidden or shown, how many had pinned or shared windows and how many could not be hidden as a group. Dock requests have a separate count. These figures describe the work Reprise performed. macOS animation can outlast the measurement. The report stays in memory and contains no window or app names.

Krans lists the most recently linked windows without checking every app as it opens. The count can include a recently closed window until the next review or switch. The zone numbers are the same as in the keyboard picker.

**Fönster här** lists accessible linked windows by app, with zone number and pinned or shared state. Choose a window to focus it. For a transfer, focus an unpinned linked window, then choose **Flytta kopplat fönster till…** and **Välj i Krans…** or pick a destination directly. The dial identifies the move action and disables the source sector. Escape cancels. A transfer keeps the source workspace active. Reprise excludes known dedicated Edge sessions from pinning and transfers.

## Search and open resources

To arrange the current workspace once, press **Hyper + E**, type `26/37/37` and press Return. Check the screen, layout and zone order, then choose **Ordna en gång**. Only eligible linked windows on this display move. **Ångra placering** restores the last placement. Escape cancels. No resources are opened or preferences saved. Use **Layout** and **Ordna en gång** to try a saved template the same way. To open a workspace with a matching numeric name, select its row explicitly.

The editor, search and human layout commands also accept `26 % / 37 % / 37 %` or `26%, 37%, 37% i två rader` where row choices are supported. Include percent signs on all columns or none. Use plain percentages without signs in configuration JSON. In the active configuration editor a bare grid still proposes a saved default. Search uses it once.

The local search palette accepts workspace names and a limited set of phrases such as “Ta fram fönster för att jag ska kunna jobba med projekt Studio”. Use arrows and Return, or click a row. The footer says what Return does. For a workspace without saved resources it reads **Retur byter arbetsyta**, and Reprise switches at once, exactly as Return in Krans. For a workspace with saved resources, for a request with a layout and for the workspace you are in, it reads **Retur förhandsvisar arbetsytan**, and you get the review described below, where Return confirms nothing. To arrange the windows of another workspace that has no resources, type its name with a layout, or select it in Krans and press **R**. For a one-time arrangement, type “Studio 26/37/37”, “Studio halvor” or “Studio tredjedelar” and press Return before choosing a result row. For a saved layout, try “Studio layout Skrivbord”. Names match only within that project. Return submits the complete command, even when it also starts a longer workspace name. If a project is named “Studio halvor” and another is named “Studio”, the same command can mean the literal workspace or a one-time arrangement. Select an interpretation before previewing. No option is preselected and cancellation leaves both workspaces alone.

For two rows this time only, type **Studio 26/37/37 i två rader**. The search footer confirms six zones and the preview shows the top row first. You can also write **i 2 rader**. With no row count, **i en rad** or **i 1 rad**, the widths specify a single row. These commands do not change saved layouts.

Use **Inställningar → Arbetsytor → Arbetsytans resurser…** to save up to eight HTTPS links, one ChatGPT conversation link and one local Word document. Links containing credentials, queries, fragments or known authentication path segments are rejected. Saving does not open anything.

To save the document you are working on, focus an ordinary Word window already linked to this workspace. The window must be visible and unpinned. Choose **Kom ihåg öppet Word-dokument…** under **Mer**. **Läs adresser** allows Reprise to check Word’s document addresses locally for conflicting windows. Review the paths and choose **Spara sökväg** or **Ersätt sökväg**. The next project preview uses that local reference. Saving leaves the files, Word window and browser settings alone. A hidden or uncertain window, missing address, unsigned process or changed file stops capture. For an unsaved draft, save it in Word as a local `.docx` first. You can also choose a file manually in **Arbetsytans resurser…**.

If another workspace already lists the same Word document, **Fortsätt redigera** returns to the complete draft. **Byt arbetsyta** discards the draft and switches to the workspace with the saved reference. Choosing that path for a new Word document also offers a switch or cancellation before file creation. Switching resumes linked windows without opening files or links. This comparison uses the exact saved file URL. It cannot identify aliases, a renamed file or a live unsaved document.

With window-control permission, review the document path and any links that could be sent. Choose Word and Edge independently for this run. Tabs and the optional web chat form one ordered batch. **Byt med mina val** switches workspace, opens the selected resources and then applies any requested arrangement. **Byt utan att öppna** skips both resource groups. Neither choice edits the saved list. Switching can still bring back linked windows, including windows of apps you unchecked.

When you select a saved Word document, Reprise checks its local availability after approval and before switching. If the file is missing or cannot be verified, review the path and the remaining choices. **Fortsätt utan dokumentet** skips Word for this request. Cancel to stay in the current workspace. The saved reference remains until you change it in **Arbetsytans resurser…**. Skipping Word from the start skips this file check.

The Edge checkbox says whether Reprise would launch a new process, send links to an existing one or just show its current window. An uncertain handoff disables the Edge choice. If the reviewed session ends or changes, start a new review. A failed Edge step leaves a document already opened in Word in place.

The final review shows the target display, numbered zones and the order in which eligible windows would fill them. For three zones, the most recently used window goes to zone 2, followed by zones 1 and 3. Other grids fill in rows from the top left. The diagram and checkboxes stay visible as you scroll through resources. Many linked apps do not fit in the text of the review. It then says **Kopplade appar visas överst i listan nedan**, and the apps are the first paragraph of that list, before the description of the resources. Return cannot confirm the final step by default. Choose a button to proceed or press Escape to cancel. A successful placement reports the number of assigned windows and any surplus eligible windows left in place.

With or without resources, you can arrange the linked windows. The checkbox **Ordna kopplade fönster på den här skärmen** starts selected only for an explicit layout request. With a name alone, check it to use the display layout, workspace layout or base preset shown in the preview. A click, drag or manual placement after approval can skip the arrangement even if you have already released the button. The resource choices still apply. A change of display configuration or Space interrupts a pending resource recall. Check any resources already opened. A normal switch in Krans leaves saved resources unopened and does not arrange windows.

- **Word.** Recall focuses a matching linked document or requests the saved `.docx` from Word. It requires a unique match before linking a newly opened window. **Nytt Word-dokument…** creates a blank file under a new name in a local folder only you can write to. It never replaces a file. The document remains if opening or linking fails. Reprise refuses to link a new file to an existing window, even if the old window reports the same path. If Word reuses a window, check the document manually. Select **Kom ihåg dokumentet i arbetsytan** to include the new document in later project reviews. This is off by default. If a document is already listed, check both paths and choose **Skapa och byt dokument** before creation. Cancel to leave both files and references untouched. Reprise updates the local path only after linking the new Word window. It keeps existing files, open windows, tabs and conversation links. If saving is uncertain, check **Arbetsytans resurser…** before trying again.

  A linked window reporting the Word file path must still belong to the verified Word instance. If another editor matches, Word is hidden, or another Word window has an unidentifiable document, the resource step can stop. Check the open documents manually. Reprise never treats an uncertain existing link as permission to open another copy.
- **Edge.** **Öppna arbetsytans eget Edge-fönster** asks before opening or reusing a verified dedicated session. The persistent directory `~/Library/Application Support/Reprise/Browser/<UUID>/` can contain logins and browsing history. Removing a workspace leaves that data in place. Reprise checks the running Microsoft process, profile lock and window identity. It refuses to adopt an unknown running profile after restart.
- **ChatGPT.** A link of the form `https://chatgpt.com/c/<UUID>` opens on the web in Edge. Reprise cannot select a conversation in the native ChatGPT app.

Edge link delivery requires existing macOS Automation permission and never prompts for it. Reprise sends the link list at most once per retained Edge session. An uncertain send stops retries. Acceptance by Edge does not verify page loads or sign-in. Use **Avbryt öppningen** in the status menu to stop pending work. Reprise checks the active request before opening Edge and again before adopting the window or sending links. LaunchServices or another app may already have accepted a request. Cancellation leaves created documents and open windows intact. Reprise waits for the current operation to end before accepting a new opening. If the operation is interrupted, check the workspace and any windows already opened.

### Reconnect a running Edge window

1. After restarting Reprise, switch to the workspace that originally launched Edge. Bring its one unlinked browser window to the front.
2. In the status menu under **Mer**, choose **Återkoppla Edge-fönstret…**. Approve a local check. Reprise checks the signed process, private profile directory, lock and visible window without reading tab contents.
3. Confirm the selected window separately. Reprise links it without moving, raising or pinning it. The saved URL list is never sent to that recovered session. The next fresh session can receive the list after the normal approval.

Reprise records a 32-byte continuity mark in an extended attribute on the private profile directory after verifying the first window at launch. This binds the project, directory identity, process lifetime and lock metadata. The mark is a local consistency check. It cannot authenticate an account, identify earlier tabs or prove that the window survived unchanged. Software running as the same user may be able to modify local evidence. No recovery mark is included in AI settings. Removing a project leaves the profile and its metadata in place.

Only sessions started by a build that records a matching mark can be recovered. An unsupported filesystem, an unusual lock name or timestamp, another visible or off-screen window, a changed lock, a hidden app or another instance holding the directory can prevent recovery. Reprise never removes an Edge lock. Ordinary Edge windows are linked like those of any other app. A window whose process holds a workspace's profile lock is refused on that path. This check cannot identify profiles of projects already deleted from the catalogue.

## Adjust layouts and settings

Use **Inställningar → Layout → Anpassa zoner…** to type `26/37/37`, drag dividers or adjust percentages with the keyboard. On a display with 5120 usable points, this gives widths of 1331, 1895 and 1894 points. Named layouts take two to six columns of at least 10% each, totalling 100%, with one or two equal rows. Each workspace supports twelve saved layouts and eight display overrides. Reprise uses the display override first, then the workspace custom layout, then its base preset.

To keep a layout for later, choose **Spara bara i listan** in **Anpassa zoner…** and give it a name such as **Skrivrum**. Review any replacement. This keeps the workspace default and each display override in place. To use the saved layout once, search for `Studio layout Skrivrum` with your own workspace name. **Ta bort sparad layout** removes only the saved copy. Use **Ångra inställningsändring…** at the bottom of the settings before another edit, switch or quit to undo a list change.

**Spara och använd** changes future placement. **Ordna kopplade fönster** and the quick layout shortcuts arrange visible, unpinned linked windows on the current display without changing the saved layout. A three-zone arrangement uses the centre first. Surplus windows stay put. **Placera aktivt fönster** uses the window, display and template captured when the menu opened. A change of focus, screen or configuration cancels the command.

High contrast under **Utseende** changes Krans for the current workspace.

Reprise checks the window after a placement, including when a position or size is temporarily missing. A match returns immediately. Waiting between reads is limited to 155 ms, with one more such allowance after a correction. The application can take additional time to answer. A new click interrupts further writes in a placement or undo. The click that started the command is not a new click.

If a placement fails partway through, Reprise attempts to reverse the changes. After an incomplete rollback, check the windows and use **Ångra placering** if it is available. It retries only the outstanding changes it can still identify. A new manual adjustment can prevent undo. After a drag, undo returns to the position and size the window had when you pressed the mouse button.

### Create a layout from search

Open search with Hyper + E or Hyper + F and type `Spara layout 26/37/37 som Fördelning`. Alternatively, choose **Skriv en layout…** under **Inställningar → Layout**. Use `Skapa layout 26, 37, 37 i två rader som Planering` for six zones. One and two rows are supported. Omit the name to use the ratio. Everything after `som` is part of the name. This is a fixed local grammar, with no model or network call.

You can also write `Skapa en ny layout med 26/37/37` or `Skapa en ny layout här med 26/37/37 som Fördelning`. The same wording works in the active workspace editor and offline previews. For a different workspace, switch there first. Appending a project name does not select a workspace.

Return opens a numbered preview. Confirm to save the template and set the active workspace's default. Replacing a named layout needs its own explicit choice. Existing display overrides remain in effect. Use **Följ arbetsytans standard** for the display to use the default on a particular screen. Saving moves no windows. Use **Ångra inställningsändring…** at the bottom of the settings before another edit, switch or quit to undo the setting.

For a reusable template only, type `Spara mall 26/37/37 som Skrivrum` or `Skapa en ny mall med 26/37/37 i två rader som Planering`. Check for **Bara listan med sparade layouter** in search. The review shows the numbered grid and any saved entry it replaces. The current screen and workspace keep their layouts. Do not combine `mall` with `här`. The same commands work in active workspace review and through the CLI or MCP preview. Each generates one `saveTemplate` proposal.

For a single display, type `Spara layout här 26/37/37 som Fördelning`. Search opened by a shortcut targets the display under the pointer when search opened. Check the name in the preview. The change affects that display and the workspace's saved list. Other display overrides and the workspace default stay as they were.

An invalid layout stays in the editor. If a workspace name also matches the command, use the arrows to select the workspace explicitly. Typing `Studio 26/37/37` still asks for one-time placement.

### Save and restore window positions

Choose **Placera fönster → Fönsterlägen → Spara…** to remember one arrangement for the current workspace until Reprise quits. Review the counts before saving. Only linked, visible, unpinned windows take part. Each window must fit entirely inside one usable display. Hidden or minimized windows are skipped. Full-screen windows and ambiguous matches can block the whole operation.

After reconnecting a display, choose **Återställ…** to preview how many windows would move. The same eligible windows and original displays must be available with the same usable sizes. A display can move to the other side of the laptop. Each window keeps its offset on that display. Reprise checks the arrangement again after approval. Use **Ångra placering** to undo a move or **Glöm…** to remove only the active workspace's saved positions without moving any windows.

Positions stay in memory. Reprise does not open missing windows, move them automatically when displays change or switch workspaces independently per display. The menu restores geometry only. Stacking order and focus are outside this action.

### Optional local learning

Enable **Lär av mina justeringar** under **Inställningar → Layout → Layoutförslag** separately for each workspace. The default is off. Only a confirmed manual move or resize that leaves two to six unpinned linked windows in contiguous, full-height columns covering one usable display can count. Snaps, automatic arrangements and undo do not count.

The latest adjustment in each visit counts once. After three distinct visits with the same display and ordered window handles, widths within two percentage points of the latest pattern can produce a suggestion. **Granska förslag** shows the visits, screen, current layout and proposed zones. Accepting changes that display's preference for the whole workspace, including other window groups. The workspace default, named layouts and current window positions stay intact. **Avvisa förslaget** hides the pattern until a different one is established. Cancelling the review leaves it available.

Use **Granska…** in the same place to see visits oldest first within a group or to erase just that group. History holds opaque identifiers and percentages for up to eight groups per workspace. Window identifiers last only as long as their live handles, so relinking after restart starts a new pattern. **Radera all historik** or disabling learning clears the workspace's observations. Approved display layouts remain. To remove an override, choose the display under **Inställningar → Layout** and then **Följ arbetsytans standard**.

## Configure with an assistant

1. Open **Inställningar → AI** and choose **Kopiera underlag…** on the row of the active workspace. Review the current project's name, ID, base preset, preferences, flags and counts. The snapshot omits display IDs, custom template names, URLs, paths and learning history. Clipboard contents may sync or be saved by other tools.
2. Paste the material into an assistant you trust and describe the change. You can also prepare the JSON offline. Reprise makes no direct model request.
3. Choose **Granska förslag…** on the same row and paste the JSON. Every operation must target that workspace. Creation and removal are unavailable. Review the local changes, including any private values, before selecting **Tillämpa** to save one batch. An invalid proposal within the size limit stays available for correction in the local editor. Closing without approval leaves the database unchanged.
4. **Ångra inställningsändring…** previews a reversal before another saved edit, workspace switch or quit. It cannot re-enable learning or recover erased history. Placement undo is separate.

For a layout alone, skip the copy and assistant steps. In **Granska förslag…** for the active workspace, type `26/37/37` for the workspace default or `Spara layout här 26/37/37 i två rader som Planering` for the named display. Select **Förhandsvisa** and check the numbered zones before saving. These shortcuts require an identified display and use the same local approval as search. They never move windows.

Use the separate **Alla arbetsytor** row for creation, removal or a batch spanning several projects. Only use that path when sharing all project summaries is appropriate. Review and copy are separate local decisions. The JSON cannot choose a broader scope in the active-project review. The catalogue revision applies to both modes, so an unrelated edit can make a proposal stale.

To propose a saved layout for later, use `{"op":"saveTemplate","id":"<id>","name":"Skrivrum","widths":"26/37/37","rows":"2"}` in the changes array. Supply the name explicitly. The exported snapshot includes the count only. Saving replaces a name that matches after lowercasing. Removing it with `{"op":"forgetTemplate","id":"<id>","name":"Skrivrum"}` requires the exact original spelling and case. Neither operation changes the workspace default, screen overrides or windows. Review and approve the change locally.

To apply a layout on just one screen, ask for **26/37/37 bara på den här skärmen**. A `zones` operation can use `"display":"current"` instead of a display UUID. For example, use `{"op":"zones","id":"<id>","name":"Fördelning","widths":"26/37/37","rows":"1","display":"current"}`. The app captures the focused window's screen when the settings open, falling back to the main or first available screen. Check the screen name in the editor and again in the local preview. Moving the pointer during review cannot redirect the proposal.

Omitting `display` changes the workspace default. If a display override still takes priority, the preview explains why the default will have no effect there. The diagram shows the effective result for one affected existing workspace. Use `{"op":"clearZones","id":"<id>","display":"current"}` to follow the default on that screen. Review can fail if the display cannot be identified uniquely or its usable area changes. Open the settings again to start a new review.

Run `swift run Reprise --configuration-schema` for the public schema without local values or write access. Proposal format 1 accepts up to 24 operations in 16 KiB against the current revision. It covers creation, renaming, removal, preset and percentage layouts, custom and display-specific zones, contrast, preview delay, zone drag modifiers, disabling learning, and replacing web links. A resources operation replaces the entire tab list and can set or clear the chat link. It preserves the document reference.

For example, use `{"op":"preferences","id":"<id>","dragModifier":"shiftOption"}` in the changes list for Shift + Option. Allowed values are `shift`, `option`, `shiftOption`, `controlOption` and `disabled`. The current value appears in the project snapshot.

Proposals cannot remove the active workspace or a workspace with linked windows. They cannot enable learning, grant permissions, switch workspaces, open resources, execute commands or run SQL.

### Offline layout planning

For a ready-to-use request, open **Inställningar → AI** and choose **Kopiera…** on the row **Layoutunderlag**. Check the workspace and display locally, then review the six JSON fields. **Kopiera** copies only the workspace ID, revision, usable width and height in points, format version and an example command for 26/37/37 on the current display. Clipboard tools may retain these values. The app makes no automatic handoff. You can change the command before passing the object to the CLI or the local MCP tool. Recheck the target display when importing the proposal. The request contains no display ID.

The CLI can turn a local layout command into proposed configuration JSON and numbered zone geometry. It reads a single UTF-8 JSON object from standard input until EOF. This preview uses only the supplied fields. It neither looks up a project nor checks the revision against an installed catalogue.

```sh
printf '%s\n' '{"version":1,"project":"ABCDEF01-2345-4678-9ABC-DEF012345678","revision":7,"command":"Spara layout 26/37/37 som Fördelning","width":5120,"height":1415}' \
  | swift run Reprise --preview-layout
```

The example UUID is synthetic. For a real proposal, use only a project ID and revision shared for that purpose. Keep private data out of shell history. Use the actual usable width and height in points. The response has status `preview`, requires approval and numbers zones from the top left. The middle zone in the example starts at x = 1331 and is 1895 points wide. In **Granska förslag…** for the active workspace, paste either the nested `proposal` object or the full, unchanged CLI result. For the full result, Reprise rebuilds the preview for this workspace, revision and usable size. Reformatting or changing the output invalidates the match. Outer spaces and line endings are fine. If an assistant reformatted the result, ask for a fresh preview or review the proposal object separately. The app validates it again, including revision, scope and template capacity, before local approval. A preview grants no access to the app.

With the same six request fields, `Spara layout här 26/37/37 som Fördelning` adds `"display":"current"` to the proposed change. The offline preview never resolves this alias. The display is selected and verified locally when reviewing the proposal.

Input is limited to 4096 bytes including any trailing whitespace. Commands are limited to 512 UTF-8 bytes. Both dimensions are integers from 1 to 65536. Extra or duplicate fields, invalid ratios, invisible controls and cells smaller than one point fail. Invalid input returns `invalid` and exit 65 without echoing input. Extra arguments exit 64. I/O errors exit 74. No connected agent, automatic approval or remote apply endpoint is involved.

### Local MCP helper

Build the separate read-only executable and obtain its absolute path from the repository root.

```sh
swift build -c release --product reprise-mcp
printf '%s\n' "$(swift build -c release --show-bin-path)/reprise-mcp"
```

This section describes the default offline mode, without arguments. The separate opt-in `--context` mode adds three tools for a [paired exchange with Reprise](../context-mcp.md). See the [delivery plan](context-plan.md) for its status.

A trusted client can launch that exact path without arguments over [MCP stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports). Use [initialization](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) for protocol `2025-11-25` and send `notifications/initialized` before `tools/list` or `tools/call`. The app does not register a client, start the helper or connect to a model.

| Tool | Arguments | JSON in `content[0].text` on success |
| --- | --- | --- |
| `reprise_configuration_schema` | `{}` | The single-project settings schema and permitted operations |
| `reprise_preview_layout` | The six fields in the [CLI example](#offline-layout-planning) | Identical geometry and an unapproved proposal |

For example, pass the following synthetic arguments to `reprise_preview_layout` to preview six zones.

```json
{"version":1,"project":"ABCDEF01-2345-4678-9ABC-DEF012345678","revision":7,"command":"Spara layout här 26/37/37 i två rader som Planering","width":5120,"height":1415}
```

Use only information approved for the client and any model it uses. They can see all supplied arguments and responses. In this mode the helper receives no project data from Reprise. Neither mode has an apply, status or undo operation. To use a result, check `isError` first. Review the nested `proposal` or the full unmodified preview text from `content[0].text` in Reprise. Do not paste the JSON-RPC wrapper. The local review resolves the display and validates the current revision.

Each UTF-8 input line must contain one object of at most 32768 bytes, excluding LF or CRLF. Use unique keys, at most 16 levels of nesting and no NUL characters. Invalid framing closes the process with exit 65. Unparseable or ambiguous objects receive a generic error without a request ID. Use distinct IDs of up to 128 UTF-8 bytes without control characters or safe integers. Both integer IDs and positive revisions have a maximum absolute value of 9007199254740991. Start a new process after 1024 distinct request IDs. The helper exits after sending the last reply or when the client closes its input.

## Local build

Use full Xcode with Swift 6.2 or newer and the macOS SDK. Run these commands from the repository root. The standalone Command Line Tools can lack the SwiftUI macro plug-in required by the layout editor. If the compiler reports a missing `SwiftUIMacros.StateMacro`, select your full Xcode installation for the build. For example, run `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer Scripts/check-source.sh`. Adjust the path to your copy of Xcode. This leaves the system selection unchanged.

```sh
Scripts/check-source.sh
swift run -c debug Reprise --check-dial
swift run -c debug Reprise --check-shortcuts
swift run -c debug Reprise --check-drag
open artifacts/Reprise.app
```

The build script verifies an ad hoc local signature. The app is neither notarized nor distributed by a signing service. Put a single copy at a stable path before authorizing it. A rebuild may require fresh authorization. Close other copies before running the shortcut check. The drag check moves the pointer over its own test windows and waits until the mouse and keyboard are idle. Debug-only checks are excluded from the local release bundle. The dial check uses invented data, writes a new temporary PNG and prints its path. Regenerate the icon with `swift Scripts/make-icon.swift`.

## Permissions, switching and recovery

**Trust the exact build.** The dial and catalogue work without window-control permission. At an ordinary start macOS is asked to show its request at once. At the first start the [guide](../first-run.md) explains the permission, and macOS is asked when the user presses the button there. Controlling other apps requires the Accessibility API. On the tested Swedish macOS 27.4 build, ordinary apps appear under **Integritet och säkerhet > Förbigå skydd för system och appar**. The separate **Hjälpmedel** pane is for assistive apps. A full grant can expose all apps and data. Review [Apple's updated permission model](https://developer.apple.com/news/?id=oqng0zjk) and grant only access you intend. On earlier versions the page for ordinary apps is itself called **Hjälpmedel**. The broad name does not mean that Reprise needs another permission: it is the same Accessibility permission, and Reprise does not need **Full skivtillgång**.

At an ordinary launch without access, Reprise lets macOS show its own request, at most once per launch. The dial is not shown at that launch. Diagnostic and offline modes never ask. Reprise then reads the granted state every two seconds until it changes, and activates window control without a restart. **Aktivera fönsterstyrning…** in the menu opens the exact page. Reprise never changes system permissions.

**Notices.** A short notice beneath the menu bar item, or at the window it concerns, can begin with a symbol: a check when what you asked for is done, a triangle with an exclamation mark when it is done but something is left to check, and an octagon with a cross when it did not happen. The symbols differ in outline and not in colour. A notice without a symbol makes no claim of its own. That is the case for a note about what is going on, such as **Öppnar Safari.**, and for a text put together where the outcome is not known: the result of linking, sharing or moving a window, which can end with a note that the link was not saved, and the count after **Ordna kopplade fönster**. Those say in words what happened. With the settings open the same text and symbol stand at the foot of the settings window, and a refusal or a warning there is also read by VoiceOver.

A floating failure keeps its reading time even when another notice arrives. One message can wait. The latest distinct failure takes precedence over ordinary feedback. A menu label refresh clears ordinary feedback, including a waiting confirmation. Opening the dial or picker clears both notices. This does not change messages inside settings or the dial.

**Refusals and dialogs.** A command that could not do what you asked says why in a notice with the octagon, and you go on working. This replaces the dialog **Reprise kunde inte slutföra åtgärden** for an ordinary refusal, such as no window chosen, a name already in use or a window that belongs to another workspace. A dialog with one button remains in three cases. The first is a text that takes longer to read than a notice stays, which is more than 116 characters. The second is a state you have to check: windows that could not be shown or put back, a placement that stopped halfway, a list of workspaces that changed underneath Reprise or could not be confirmed as saved, and the checks after resources or Edge were opened (**Kontrollera arbetsytans resurser**, **Kontrollera fönstrens placering**, **Kontrollera Edge**). The third is something you asked to read: the help, **Om Reprise**, the last switch, the log of automatic links and the explanations in the settings. Every question with a choice is a dialog as before.

**Drag monitoring.** Reprise observes left mouse events and samples modifiers and Escape without recording input history. Caps Lock and numeric pad flags are ignored. Shift and each key of the selected combination exclude a drag from local learning when observed. If a mouse monitor cannot start, the menu shows a warning. Reopening the menu retries registration. During an observed drag a layout shortcut can wait for the first verified move. Keep the mouse button down until the numbered preview appears. A pending shortcut alone cannot place a window.

When you press the mouse button, Reprise looks up the topmost ordinary window at that point in the public window list. It reads the owner, window number and bounds, never a title. This works for background windows and does not wait for the app. While you drag, it follows only that window and compares it with the recent path of the pointer. Zones appear when the window has followed the pointer for 10 points and the selected modifier is held. They stay until you release the modifier or the mouse button.

macOS can hold a window at the edge of another window or the menu bar, and the window can then stay at a changed distance from the pointer. This does not affect the zones. Selecting text, dragging a file or resizing a window never shows them.

Before the first preview, Reprise asks the frontmost app for its focused window and requires that its frame matches the dragged one and no other window of the app. An app that answers slowly can delay the first preview. A window that Reprise cannot confirm shows no zones. Neither does one that belongs only to another workspace, if automatic linking is off.

A fresh second or third click can start a zone drag. These clicks never train a layout preference. Up to one point of pointer jitter is ignored.

A drop requires that the window has come to rest at the end of the drag, which is checked for up to 120 ms. The app then has up to one second to confirm the same focused window. A new press or Escape cancels. After a drag shorter than half a second, placement waits until the system has counted that press. If a slow app cannot confirm the drop, try **Hyper + G** and choose the same zone by number. A very short Escape press between samples can be missed.

A terminal takes whole rows and columns only, so it can end up slightly smaller or larger than its zone. Reprise accepts a window at rest with its top left corner in place and a size within 24 points in width and 48 in height, which covers one character at about 36 points. Confirming such a window takes about 0.2 seconds. Reprise remembers the size it reached until it quits, so a later switch does not move the window again unless the zone or the window has changed.

A window with a larger minimum size than the zone is not placed there. If automatic linking is on, it is still linked to the workspace and a notice gives both sizes. It can stay at the corner of the zone with its own size, and no zone is saved.

Every tab in a native tabbed window, as in Terminal, is a window of its own to macOS. A tab that comes forward is linked like any other window. Several linked tabs are minimized together at a switch instead of being hidden with their app.

**Workspace visibility.** Reprise hides a whole app only when none of its windows belongs to the destination and none is pinned or minimized. It checks the exact AX window set and window state on both sides of one WindowServer scan. Each pass reads four state attributes together per window. A window with missing or invalid values is left as it is. Frame and ownership checks are separate. A stable mismatch such as another unlinked window uses individual Dock operations. An app that the user has hidden is left alone. After a late change or an inconclusive check the app is left as it is and the switch goes on. A new window can still appear after the final check. Reprise attempts to roll back failed visibility changes. A focus failure after saving does not undo the switch. A switch hides every visible linked window that is not a member of the destination, including one from a third workspace that was brought forward by hand. With automatic linking on, it also hides [unlinked windows](../restore-links.md#switching). An app can stop answering while it animates one window into the Dock. If a check on another of its windows times out meanwhile, Reprise lets the requested changes finish and asks once more. It never repeats a write.

**What a switch leaves behind.** A switch degrades window by window and app by app. A window or app that Reprise could not read, or whose change was refused before any request was sent, is left exactly as it is, linked or not. It keeps its links, and the switch is saved. Examples are an app that does not answer, a window that cannot be minimized and an app that the user hid a moment before. The notice **Arbetsytan byttes. Ett fönster kunde inte döljas eller visas.** reports it. A linked window in native full screen has a Space of its own and is left there without a notice. A linked window that was left is asked again at the next switch. On the way back it is where it was, and Reprise asks nothing of it. If Reprise cannot find out whether an app that it has hidden is still hidden, it assumes that it is, sends nothing and tries again at a later switch or when it quits. A hide in doubt keeps its claim until a reveal has been confirmed. A window that Reprise has put in the Dock and cannot bring back now stays owed in the same way. A switch still stops and rolls back when a request was sent and its outcome is unknown, or when the new state cannot be saved.

**Switch timing.** Open **Inställningar → Kopplingar** and choose **Senaste byte…** after a workspace change. The most recent attempt stays in memory only. The total starts before the first focus lookup and runs through destination focus or failure, including recovery attempts. **Förberedelser** measures remembering the current focus, finding unlinked windows and checking links for closed windows. They exclude opening the dial, preparing a selection, launching resources and animation after confirmation. The Dock count covers forward requests that returned a confirmation ticket. The time also includes status reads, waiting for confirmation and any Dock rollback. A failed setter can leave an uncertain state without returning a ticket. Requests can overlap, but macOS may still animate them serially.

**Session boundaries.** Live window links, pins, recent focus and placement undo are held in memory. [Saved rules](../restore-links.md) can relink eligible app windows after a restart. Reprise attempts to release its own hides on quit. After a failure try **Mer → Visa alla dolda fönster**. After a crash the next start offers **Visa alla fönster** ([recovery](../recovery.md)). Relink manually any window that was not restored. If the project already has a saved local Word document, switch to its workspace and choose **Återkoppla öppet Word-dokument…**. This command looks for an existing visible window after a separate local confirmation. It refuses to open files or reveal hidden windows. Confirm the document again and optionally pin it across all workspaces. Reprise rechecks the signed app, process lifetime, local file identity, window handle and visibility. Missing document attributes, conflicting paths or duplicate geometry can prevent recovery. No prior window identity or pin is inferred. Reprise never identifies a window by title. Workspaces do not isolate accounts, intercept Dock launches, take over Spaces or guarantee independent app sessions.

**Storage.** The private catalogue is `~/Library/Application Support/Reprise/reprise.sqlite`. Directory and file modes are 0700 and 0600. It stores ordered projects, stable IDs, icons, layouts, active selection and options including private paths, links and opted-in history. Treat the database as sensitive. Names are limited to 40 characters and 256 UTF-8 bytes.

Shift uses the existing schema 2 default encoding. Older builds cannot read non-default drag modifier settings. Before reverting to a build without this setting, choose **Skift** in every workspace using the newer build.

A schema 1 database opens with default options. The first successful save upgrades it to schema 2 with a per-project options table in the same transaction. Each write checks the expected revision and advances it. An edit conflict may require a restart when live windows are linked. The database is limited to 1 MiB. Only when it is absent can a valid legacy `projects.json` be imported, retaining IDs, order and active selection. The old file remains untouched. An unreadable database blocks startup. Preserve the entire directory, including journals, for recovery.

## Build record · 2026-12-28

The first 0.1.0 clean build passed 69 tests with optional installation checks. On macOS 27.4, launching that installed app through LaunchServices reported access while running the binary from a shell did not. The separate window check returned an unavailable result even after launch with access. A passive placement fixture timed out without an observed move.

In 0.1.1, the developer build passed the native dial check and registered and released all eight shortcuts. Neither result proves global keyboard routing. This revision adds stage-level fixture diagnostics, catalogue protections, stricter identity checks, reduced event monitoring and a separate [release review](release-review.md).

In 0.1.1 the authorised child test confirmed placement and restoration twice. Both runs reported a failed minimization even though the window subsequently appeared minimized. The exact AX failure was not observed. Version 0.1.2 issues a single Dock request and checks the same window for two matching reads within a bounded interval, including after an inconclusive AX timeout.

The 0.1.2 source at `552c865` passed 143 tests with optional installation checks on an arm64 Mac with macOS 27.4 and Swift 6.4. The clean build rejected 18 malformed distribution fixtures. The same test suites passed separately with Address Sanitizer and Thread Sanitizer. The developer build passed the native dial check and registered and released all eight shortcuts.

The configuration smoke test gave Claude a synthetic catalogue and a request to rename a workspace, change its default layout and create another workspace. The returned JSON was checked against the expected result before calling the approval path in a disposable harness. Reopening the database confirmed the change. Undo and a second reopen restored every original ID and value. This exercised the data path. It did not automate the menu, clipboard or a remote connection from Reprise.

One interrupted SQLite child process left flushed, uncommitted changes. Startup restored the previous rows and revision. A journal that SQLite never synced is settled at startup. Torn, unexpected or insecure journals still block startup, and the start dialog names the journal as the cause ([recovery](../recovery.md)). Preserve the entire directory for recovery. Never discard a journal or use the legacy file as a silent replacement.

The installed diagnostic at `552c865` confirmed placement, restoration and minimization. Unminimizing was rejected as unsupported. The corresponding child switch check failed. A local AppKit fixture observed the same AX element transition from AXStandardWindow to AXDialog while minimized, then back to AXStandardWindow when restored. The revised adapter allows that narrow restore on the retained handle after its own successful or inconclusive hide request. Placement and initial selection still require an ordinary window. That finding called for a separate cross-process retest.

With the schema registry and revised Dock adapter, the clean archive passed 154 tests, the 18 distribution refusal checks, dial check, shortcut registration and read-only schema check. All 154 tests also passed with Address Sanitizer and Thread Sanitizer separately. An isolated app harness used the same proposal entry and review code with a temporary catalogue. Pasting, previewing, confirming and reversing a synthetic workspace addition produced the expected database state after each reopen. The harness emitted an AppKit window movement warning. Accessibility exposed the expected labels and controls. The captured image was blank, so visual quality and VoiceOver remain unverified.

## Installed diagnostic at `f1912f4`

The installed diagnostic at `f1912f4` passed `--check-windows` and completed five cross-process A to B to A fixture round trips with `--check-switch`. These results predate the current worktree changes. They establish behaviour for the test children on that build only. They do not measure switch speed or verify the new app-hiding path, third-party resource workflows or global shortcut routing.

## Development workflow

Keep the bundle version and build number fixed during development. Identify test builds by Git revision and executable digest. Use the same-process `swift run reprise-probe dock` check for ordinary iterations. Reserve the installed high-privilege app for consolidated tests. The local signature changes with the executable even when both version fields stay fixed. macOS can require the owner to authenticate a new binary.

## Reproduction checks

See [phase 0](phase-zero.md) for the disposable Edge and AppKit experiments. The optional debug-only `--check-windows` mode uses only a child process running this same executable. It refuses to run without Accessibility permission. It never falls back to the user's front window. The debug-only `--check-switch` mode uses two child processes, identical window titles and separate drafts. It checks five A to B to A cycles and a final release through both AX reads and child reports. It does not test independent accounts, real document recovery or focus restoration in third-party apps.

Run the separate debug-only `--check-fast-switch` with a trusted, isolated candidate and a free desktop. It expects two child apps, verifies hidden state in the children and via AX, rejects individual minimization and measures ten visibility transactions. The mean and worst time exclude launch, initial setup, external verification, catalogue persistence, focus and final release. Record failures as failures, including fallback to individual windows. A successful result does not measure end-to-end interactive latency.
