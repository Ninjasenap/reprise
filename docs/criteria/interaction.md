# Workspace dial and window zones

Reprise must support these interactions offline, without an AI agent. Key assignments below are configurable proposals.

## Workspace dial

**Selected direction · Krans with a fan of apps.** Keep the active check and the highlighted candidate visually separate. Highlighting a workspace shows its linked windows in the same update, as app icons in a fan outside the sector. There is no delay and no separate preview panel. Hovering only shows and never changes ownership, focus or workspace. Keep document titles, addresses and chat content out of the dial. The 5-point pointer tolerance is an initial test value.

**DIAL-01** Show only workspaces authorised under AI-01, including in accessibility labels. Give sectors distinct symbols and readable names. Fill the entire current sector blue with a dark check in a white circular badge. Give the candidate a white outline and show its full name in the hub. Fill it warm peach, or if current keep it blue with its badge inside the outline. Preserve sector directions across usage changes.

Show one icon for every linked window of the highlighted workspace, pinned windows included. Never hide any behind a count. Show a linked app that is not running dimmed and with a power symbol. Put the zone number in a badge. Number several windows of one app in zone order, with the same numbers as the window list in the menu. Zones come first, so that a window keeps its place between openings.

The number of windows chooses one of three levels: large icons with app names, medium icons without names and small icons in several rows. Limits, sizes, spacing, arc and rows are in the single table `DialFanLevel.all`, which the tests also read. Shorten names by the same rules as workspace names. They must never overlap each other or change a target. An icon without a name shows its name in the hub.

**DIAL-02** Hold the dial shortcut to open the ring at the pointer. Point to a sector and release the trigger key to switch once. Go on out into the fan and release over an icon to switch and bring exactly that window forward. On the active workspace this only brings the window forward. Hovering alone never switches. Releasing without choosing, over the neutral hub, outside everything or pressing Escape cancels. Preserve focus, workspace and layout on cancellation.

Each icon owns the whole wedge between its neighbours, so aiming in its direction is enough. Only the narrow edge nearest the ring counts as the workspace itself. Outside the ring the fan stays with its sector, also where it covers the direction of another one. A pointer that crosses a neighbouring sector on a straight way out to the fan keeps the workspace. Following the ring, stopping or moving inwards selects the sector under the pointer. Leaving the fan sideways drops the choice after 14 points but keeps the fan open.

If the chosen window has closed, switch and say so. Never bring another window forward instead of it. If the app is closed, open it through the ordinary verified reopening, also when **Öppna kopplade appar vid byte** is off. Bring its window forward once it is linked, but only if the user is still in that visit to the workspace and has neither clicked nor typed since. macOS can count the click or Return that made the choice up to 430 ms late, so it must not be mistaken for new input. Test a late press, a later real press and an app that is ready at once. The focus change is Reprise's own: it must neither link a window nor count as minimizing one.

**DIAL-03** A separate keyboard command opens the dial centred on the active window's display and leaves it open. Left and right reach every workspace, including overflow. Up goes out into the fan, where left and right move between apps, and down returns to the workspace. Scrolling always steps between workspaces. Return or a click confirms. Escape cancels. VoiceOver announces names, current state and selection, and for an app its zone, whether it is open and its position. Icons can be chosen from the first frame. Reduce Motion or disabled window animations removes the short movement when the fan opens.

Opening Krans or moving the highlight must not query any app. Use the last known links and omit windows of terminated applications. Keep icons in memory. A named review and actual switch independently refresh the window list.

Opening the normal menu must check each linked handle for closure only once. Build the project counts and local window commands from the same observation. Include pins exactly once per project. During resource opening, give cancellation priority, skip all closure checks and expose no local window commands. Check membership again when a command executes.

The menu bar mark is a monochrome segmented ring and compass with an accessible name. Show only registered shortcuts next to menu actions and in the tooltip. Use a registered alias when the primary key fails. Keep actions reachable by menu and separate inactive keys in Help. Offer an explicit retry of missing registrations. Existing handles and pending deliveries must survive. Never register Alfred's Hyper + V. Test all combinations of failed shortcuts with a synthetic registry.

**DIAL-04** Keep every target inside the usable screen, including the fans of every workspace on every page. Near an edge move the whole dial inwards, and on a small screen shrink the ring to no less than 300 points. Never mirror or squeeze a fan. A fan is only as wide as its icons need: at most 120 degrees with names and 100 without. Add rows outwards instead. Targets are at least 36 points. Repositioning never preselects a sector or an icon under a stationary pointer. Test 0, 1, 5, 9, 20 and 40 windows with 2 to 12 workspaces, corners, straight paths to every icon and aiming between two icons. Long names with identical prefixes remain distinguishable. Offer an opaque, high-contrast setting. Dial, fan and zone overlays must communicate selection without colour, with an outline and size, including over busy backgrounds.

For long project names with the same beginning and ending, keep the distinguishing word or characters visible on the sector. Use the same excerpts across pages and highlights. Keep the full name in the hub and accessibility label. Test Swedish combining marks, numbered groups, collisions across groups and a middle difference at 300 and 392 points. A visual abbreviation must never act as a project identifier.

**DIAL-05** The first dial switches workspaces. The hub names the current action and its target, and on an icon the app and zone. Reuse the same control for a future shortcut dial. Test Switch, Move and a sample layout in a model. Cancelling any of the three issues zero actions. Moving a window does not implicitly switch projects. The move and review dials show the fan as information, and an icon there stands for its workspace.

For the keyboard switch dial, select a sector and press plain R, as the hub suggests, to review that exact project through the same resource and layout review as search. Return keeps its direct switch meaning. Also offer a clearly labelled review dial in the menu, including for the current project. Test active and overflow choices, nested Return, a workspace name that looks like a layout request, changed visit, stale revision, display change and cancellation. Held, busy and move dials must never route R to a review. No switch, launch or placement is allowed before explicit approval.

## Window zones

**ZONE-01** During a window drag, an exact modifier match reveals numbered zones on the pointer's display. Outline exactly one destination and preview its frame, even on a shared boundary. Crossing displays replaces the preview. Dropping on a valid target with the modifier held places only the dragged window, once.

Choose Shift (default), Option, Shift + Option, Control + Option or off per workspace. The menu must show the current choice with text and a check mark. Ignore Caps Lock and numeric pad flags. Reject other extra modifiers. Test direct drags with all choices and repeat with a latched layout shortcut, including when direct activation is off.

Take the topmost ordinary window under the press from public window list metadata: owner, number and bounds, never a title. This must work for a background app and for a background window of the frontmost app. Follow only that window number for the rest of the press. Never select a window behind one of Reprise's own.

Show nothing until the window has followed the pointer for at least 10 points at an unchanged size. Compare it with the recent pointer path, because the window server moves it slightly later. Any two samples at least 50 ms apart may prove the motion. A curve, a late modifier, one size change when a tiled window is released, the menu bar and another window that holds it back must not prevent proof. macOS can leave the window at a permanently changed distance from the pointer after such an edge. A still window, text selection, a file drag, movement against the pointer and every edge resize must never prove motion.

Proof lasts for the press. Zones appear within 100 ms after the modifier once the window has moved, stay visible without interruption while the exact modifier is held, hide on release and return when it is pressed again. No time limit ends them. An app that answers slowly may delay the first appearance, never cause flicker.

Confirm the exact Accessibility window when its app is frontmost. Require one unambiguous frame match and the ordinary workspace policy. Two windows of the same app at the same place remain unconfirmed until they separate. A refused window cancels the drag.

Never use the system press counter to decide whether a drag is still the same press. On macOS 27.4 it reports a real press 70 to 430 ms late, which once ended every drag within half a second. Pair mouse-down and mouse-up by event number and time. A new press cancels a drag and a pending drop. Before a drop, let queued input arrive, and after a quick drag wait until the counter includes the drag's own press. From then on any further change of the counter also refuses the drop. Test a full click right after release and during a slow confirmation, a click in another app, an app switch during the drag, a lost mouse-up and a second mouse button.

Run the same trace with a layout shortcut just before and just after the first drag event. A pending request shows zones only after proven motion and a confirmed window, and a newer request supersedes a lookup in progress. Test cancellation and release without proven motion.

Allow a fresh second or third press to start a drag within 100 ms of that press. Never learn from a repeated click. Jitter up to one point is not a drag. Test a late modifier, a stale event, cancellation and a shortcut arriving before the first drag event.

A drop needs the same press, the exact modifier at mouse-up or a latched layout, no Escape, live permission and the exact window freshly focused. The window must be at rest, at the size it was dragged with, and still agree with the pointer path. Place it once. Undo restores the frame from the press, also after a tiled window changed size.

Run `--check-drag` in a debug build on fixture windows for this matrix. It posts input, so it waits until the mouse and keyboard are idle. Release builds must not contain it.

Simulate an unavailable mouse monitor despite current permission. Show a readable status and retry at the next permission check. Never add duplicate monitors. Revoking permission stops monitoring and cancels work.

**ZONE-02** For a modifier-only drag, releasing that modifier cancels the preview. In either mode, Escape cancels the drop, and dropping outside all targets has no snap effect. Ordinary dragging, text selection and file dragging remain unaffected. Changing the setting or workspace mid-drag cancels any pending placement. Escape, a layout shortcut, Shift or any observed part of the selected combination disqualifies a drag from learning. Removing a display during a drag dismisses the overlay and keeps the window reachable.

**ZONE-03** Users can resize boundaries visually, name layouts and set per-display defaults. During a drag, a layout shortcut takes precedence and keeps the selected zones visible after key release until mouse-up or Escape. Outside a drag it arranges recently focused eligible windows on the active display in the active workspace. Leave surplus windows untouched and unused zones empty. Follow AI-03 for temporary overrides.

Press a layout shortcut after the first drag event but before the window reports motion. Keep the latest request for this press only. Show it as soon as motion and the window are verified while the button is down, even if the shortcut keys have been released. An unverified request at mouse-up must produce no placement or learning, including when Shift is held.

**ZONE-04** Respect the usable screen frame, including Dock and menu bar exclusions. With zero gaps and 5120 usable points, a 30/40/30 layout gives widths of 1536, 2048 and 1536. Place the active window centrally, the previous one left and the third right. Rounding on scaled displays must leave no unintended overlap or gap.

A user can type `26/37/37` or `26, 37, 37` into the layout editor or request the same split through assisted configuration. On 5120 usable points the shared boundaries are 1331 and 3226. Test an invalid total and verify that no saved setting changes. Test one-time placement by typing `Studio 26/37/37` into search. It must leave the saved layout unchanged. Also test a named layout via `Studio layout Skrivbord`, including a longer workspace name with the command as a prefix and an exact ambiguity. Never infer a saved layout from a different project.

Type just `26/37/37` in search for a one-time arrangement. Also test `26 %, 37 %, 37 % i två rader`. Show the active workspace, original display, zone order and numbered preview. Offer the same review for a built-in or saved template from **Layout** and **Ordna en gång**. Never approve on Return. Place only eligible linked windows on this display, leave all settings untouched and support placement undo. Never invoke resource recall, launch or save. An invalid total stays editable, even when it matches a workspace name. Explicit row selection retains its usual meaning. Test workspace, visit, edit, drag, permission and display changes during review.

In human input, accept a percent sign on every width or none. Include Swedish typographic spacing before percent signs. Check the manual editor, saved commands, named project recalls, active configuration review and offline preview. Reject partial signs, mixed separators, broken numbers and out-of-range values. The machine proposal format stays unchanged. Generated proposals use plain widths.

For a saved default, enter `Spara layout 26/37/37 som Fördelning`. Check the numbered diagram, replacement warning and any display override. Try `Skapa layout 26, 37, 37 i två rader som Planering` and confirm six zones. Escape and an invalid total must leave the database and all windows untouched. A conflicting workspace name must require explicit row selection. Verify the saved template after restart and observe undo in a separate run before quitting.

Try `Skapa en ny layout med 26/37/37` in search, the active project editor and the offline layout preview. The optional words `en`, `ny` and `med` must not change the scope or the review. Only `här` directly after `layout` selects a display. Reject an unrecognized project suffix instead of applying the command to the active project. Treat all text after `som` as name data.

For a display override, type `Spara layout här 26/37/37 i två rader som Planering`. Show the scope while typing, then the named display and six numbered zones. Require the same unambiguous display at approval. Save to that display and the workspace's named list only. Preserve the workspace default and other displays. A name after `som` cannot change scope. Test stale or missing screens, replacement, reload, undo and the same command through the six-field offline preview. Only the explicit display command emits the alias `current`.

For a one-time grid, try `Studio 26/37/37 i två rader`. Show the zone and row counts while typing the complete request and number all six zones in the final preview. Accept `i 2 rader`, `i en rad` and `i 1 rad` as alternatives. Never invoke a save or treat an incomplete row specification or trailing name as a valid grid. Check ambiguity with a literal workspace name and preserve named templates within their own workspace.

**ZONE-05** One undo per drop or arrangement restores affected frames and displays subject to AI-05. Skip incompatible or unavailable windows and report them. Never substitute another project's window. A rounded placement uses the confirmed frame for undo. If a batch fails and rollback is incomplete, replace the previous undo action with only the safely retryable changes from that batch. A complete rollback preserves an earlier undo. Test a transient failure on the first window during rollback of a failed second move, then a later manual adjustment before retry.

The press-time frame comes from the window list before the app answers, so a slow app cannot shift the undo position.

After two identical displaced frames on a resize, the application may settle during the last writability check. If it has just reached the requested frame within the existing tolerance, skip the corrective write. Accept only the same valid frame on one fresh, independently guarded read with unchanged focus. Keep that actual frame for undo. Test exact and one-point rounded results, new input, lost owner, focus change, missing geometry and drift. Do not restart the delay budget.

A missing position or size during a drop may be retried on the same focused handle within the existing time and attempt limits. A gap breaks consecutive-frame evidence. A malformed frame, size change, focus loss or new press aborts. A complete intervening click also invalidates a delayed manual learning observation.

A focused resize may request the same accessibility top-left yet leave the window at its old bottom-left. Only two exact initial observations of the old bottom-left with the requested new size permit one position correction. Require a height change. Recheck writability, focus, exact frame, owner, display and input before writing. A gap, different frame or lost focus must disarm the correction. Never repeat the size write or return an unconfirmed placement.

Use one fresh AX request for the role, position and size during each drag frame sample. Recheck permission, process and window owner after the request. Validate both geometry slots before treating a missing coordinate as retryable. Never mix samples or treat a failed operation as a valid frame. Only an unimplemented batch call without returned data permits a fresh set of individual reads with the same checks. Exercise missing and malformed combinations, late owner loss, coordinate overflow and failure at release.

For each drag focus check, read role, subrole, full-screen state and minimization in a single fresh batch. Keep a separate exact focus lookup and check process ownership before and after each request. Require actual Boolean slots. Allow individual fallback only on a bufferless unimplemented response. Refuse a changed owner, activation, subrole or focus. Test slow responses with a late first frame and keep the original deadline, click checks and release proof.

After writing a frame, a missing position or size may consume the existing placement confirmation budget. Retry on the original verified handle only. A gap breaks the two consecutive readings required for one origin correction. Stop on malformed data or lost ownership. Abort later writes, including rollback, when a new click occurs during a blocking call, even if the button is already up. Test both sides of a correction, last-attempt success, an intervening click between windows and explicit undo.

**ZONE-06** A keyboard-only route can place the focused window in a single zone. VoiceOver announces the zone name or number, display and outcome. Verify a drop in zone 2 and undo with no changes to any other window. Change focus while the menu is open or move the target to a different display. The original command must not redirect to that window or display.

Press Hyper + G or choose **Välj zon…**. Show the numbered layout on the original window’s display without moving anything. Preview with the number row, keypad or arrows. On a twelve-zone grid type 1 then 2 and expect zone 12. An invalid pair clears the choice. Delete clears, Escape cancels and Return confirms a valid choice once. Repeat on a display left of the primary. Check announcements, labels, the dashed inactive Return key and the outlined chosen zone.

Cancel on key window loss, a new left click or a screen or Space change. Invalidate outdated frames, workspace visits, catalogue revisions and display generations before placement. Confirm the original handle and focus again after reading its starting frame. If the shortcut is taken, keep the menu route and list the unavailable key in help.

## Proposed defaults and manual checks

Try Hyper + D for hold and point, Hyper + K or Control + Command + K for keyboard mode. Hyper + E and Hyper + F should focus search immediately, filter as the user types, preview on Return and close on Escape without applying anything. Reject duplicate assignments. Preserve Alfred's Hyper + V. Try Shift alone for dragging and Hyper plus 1, 2, 3, 4 or 6 for centred focus, halves, 30/40/30, four columns or a three-column grid with two rows.

Hyper combines Control, Option, Shift and Command. On an external keyboard and the built-in keyboard, drag with Hyper + 3. Release all keys before mouse-up. Expect one overlay, one drop and one undo. Test cancellation, Alfred and manual priority over AI-05 placement. Record focus and frames on the 5120 × 1440 ultrawide and laptop alone.

Review 3, 8 and 12 workspaces at screen centre and all four corners over a busy document in light, dark and greyscale views. Check balanced spacing, clear hub hierarchy, no clipped labels and distinct current and candidate states. Repeat with VoiceOver and identical project names in separate contexts.
