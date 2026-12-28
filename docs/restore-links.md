# Saved window links

Every explicit link is saved at once. Linking with Hyper + W or **Koppla eller lossa fönster**, sharing, moving or choosing a zone saves a rule for the window's app without a further prompt. The message says where it was saved, or why it was not. After Reprise restarts, a matching window can be linked again. Saving a rule never authorizes Reprise to open the app. That requires a separate approval under [workspace apps](resume-apps.md).

## What is saved

A rule names an app, not a window. Saving therefore needs only a verified app. How many windows the app has, and whether they are visible, matters when a rule is [tried](#when-a-rule-is-tried), not when it is saved.

- The app is in `/Applications`, `/System/Applications` or `~/Applications`, or a subfolder of one of them.
- It is signed by Apple, for the Mac App Store or with a Developer ID, and both the bundle and the running process satisfy its designated requirement. Ad hoc and locally signed apps are refused, since their identity changes with every build.
- It is an ordinary app, not a background app.

This policy (`LinkPolicy`) is separate from the stricter one for opening apps (`ResumePolicy`). The two identities are different types, so a saved link can never be used as an approval to open an app.

Edge is never saved this way. A rule cannot tell profiles apart, and Reprise cannot see which profile a window uses. Linking an ordinary Edge window lasts until Reprise quits, and the message points to **Befintlig Edge-profil**. A saved [profile assignment](edge-profiles.md) can open the right profile, but the new window must still be linked by hand. The dedicated project Edge window has its own recovery command.

Links created by a saved rule, workspace apps or an assistant plan do not create rules. Ending a share or clearing a zone updates a rule but never creates one.

## One rule per app

- **First link.** The active workspace becomes the owner.
- **The app has a rule and none of its windows is linked.** The window joins the rule. It gets the saved owner, shares and zones, and the active workspace is added as a share if it is not already included. Memory and disk then agree.
- **The rule's owner no longer exists.** The new link replaces the rule.
- **The app has another linked window.** Windows with the same owner, shares and zones fit one rule. If they differ, the first rule is kept, the new link lasts until Reprise quits, and the message says so.
- **The window shows a workspace's saved document.** It is linked to the active workspace only and does not join a shared rule.

**Spara arbetsytans kopplingar…** and **Sparade fönsterkopplingar** remain as a manual fallback for windows that are already linked but not saved, and for rules that could not be updated. Both ask for confirmation. The first applies the rules above. The second also requires a single running copy of the app.

Pins are never saved. [Edge profile links](edge-profiles.md) and a workspace's saved document reference are separate settings. Linking or unlinking a window does not change them.

A rule contains the owner workspace ID, the bundle identifier, the signature identity, the IDs of shared workspaces and the chosen zones, including display ID and layout. Titles, documents, paths and window frames are not stored. The restored window may therefore show a different document.

## When a rule is tried

`restoreLinksIfNeeded()` runs after startup, after a completed workspace change and after the resume feature opens an app. It never opens an app. A new call replaces the pass in progress. Only rules that the active workspace owns, or that share with it, are considered. The window always gets the owner in the rule. A share does not make another workspace an owner.

A window is linked only when all of these hold:

- Exactly one copy of the app is running, from the only installed copy in the folders above. An app directly in `/Applications` is compared only with other copies there. It is a regular app and both its bundle and process pass the saved signature check. Edge and background apps are excluded.
- No other existing workspace has a rule for the same app, and no window of the app is already linked.
- The app exposes exactly one standard, visible window, stable for three looks and one final check. The checks and limits are the same as for [workspace apps](resume-apps.md).
- The window does not show a document reserved by a workspace.
- The visit, catalogue, displays, manual window actions and drag counter are unchanged, and Reprise shows no dialog or opening in progress.

Linking does not raise, activate, reveal, move or resize the window. Zones apply at the next switch, and only if the display and layout still match. Shares with removed workspaces are ignored. If anything is unclear, nothing is linked and the rule remains.

## Choosing between several windows

If the app shows several windows, the pass links nothing. Once per rule and process, a notice points to **Koppla valt fönster** under **Sparade fönsterkopplingar**. The rule remains.

1. Go to the workspace that owns the rule, or one it is shared with, and focus the intended window.
2. Choose **Koppla valt fönster i …** in the Reprise menu and confirm.

The command acts only on the window that was focused when the menu opened. The process and bundle signature, exact focus and workspace state are checked before the dialog and again after consent. Focus gets about two seconds to return from the dialog. Reprise then links the window with the saved shares and zones, without raising, activating or moving it. The rule on disk is not changed.

The command is not offered without a rule that the active workspace owns or shares, for excluded apps including Edge, or if any window of the app is already linked or pinned. A window showing a document reserved by a workspace is refused after consent. Any change during the checks cancels the link. Titles are never read.

## Existing links and removals

- If the window is already linked, for example by the resume feature, its sharing is left alone. In the owner's workspace, a notice points to **Använd sparad delning**, which requires confirmation and replaces the current sharing and zones.
- Hyper + W or the menu on a window owned by another workspace shares it with the active workspace. The rule gets the new share, or is created with the real owner and all shares. The same command again ends only that share and updates the rule. An approval under **Arbetsytans appar** is kept.
- An explicit unlink with Hyper + W or the menu in the owner's workspace deletes the app's saved rule for that workspace. It also deletes that workspace's approval to open and link the app under **Arbetsytans appar**, if there is one. Rules and approvals owned by other workspaces are kept.
- Closing the window or app, removing stale links and quitting Reprise are not unlinks. They keep the rule.
- Changing sharing or a zone in the menu updates the rule without a prompt. Moving the window to another workspace moves the rule there, but not an approval under **Arbetsytans appar**.
- The rule is not updated if the app has other linked windows with different sharing, or if saving fails. The live change still applies, a message explains this and the earlier rule remains. After a move or an ended share, that rule is not used again until Reprise restarts or the user approves it again.
- Each rule is settled once per app process. Closing the linked window does not make Reprise adopt another window of that process. A relaunched app gets a new attempt.
- **Glöm** under **Sparade fönsterkopplingar** removes only the link rule and leaves live links alone. Rules of deleted workspaces remain listed as **Borttagen arbetsyta** until they are removed or replaced by a new link. A rule forgotten while a save is being checked is not recreated by that save.

## Limits

- Apps with several windows need **Koppla valt fönster** after each restart of Reprise or the app. Splash windows and unexplained surfaces, such as windows on another Space, are not linked automatically and give no notice, but the command can still be used.
- Two kinds of hidden AppKit surface are not counted as windows. One is the backing surface of a menu bar, matched against the actual screen geometry. The other is the 500 × 500 surface that AppKit keeps at the lower left corner of the primary display after text input starts. It is accepted once per process, only with that exact geometry and only when macOS lists its window number on no Space. A minimized window with exactly that frame on another Space could be mistaken for it. This case has not been tested.
- Some apps keep other hidden surfaces. They are saved, but not linked automatically after a restart. **Koppla valt fönster** still works.
- Rules cannot safely cover several windows of one app. Reprise's window handles and role IDs last only for the current process. Titles, frames and window order can change or coincide, and window server numbers do not survive an app restart. Storing any of them could attach the wrong window with the wrong sharing. Expanding the store requires a stable identity, such as a verified local document reference, with its own consent and checks. The store therefore keeps one rule per app.
- Finder is not in an application folder and is not saved. Safari has not been tested.
- The database format is unchanged and existing rules load as before. Apple apps are stored with an empty team identifier. Reprise builds before this change refuse the whole list if it contains one, so restore a backup of `links.sqlite` when going back to such a build.
- A drag or window action during the check stops that attempt. The next trigger tries again.
- Accessibility access granted after startup has no effect on rules until the next trigger.

## Manual check

Use a disposable signed app in `/Applications`.

1. Link a window with Hyper + W. Confirm that no prompt appears, that the message names the workspace and that one rule is listed. Restart Reprise and confirm the link.
2. Add a share and a zone. Confirm that no prompt appears, then restart and confirm the link, share and zone.
3. Close the window, quit the app and quit Reprise in turn. The rule must remain each time.
4. Approve the app under **Arbetsytans appar**, then unlink its window. Both entries for this workspace must be gone, and entries for other workspaces unchanged. Restart and confirm that the app is neither opened nor linked.
5. Link one window of an app with two windows. The rule must be saved. Link the second window in another workspace. The first rule must remain, and the message must say so. Close both windows, reopen one and link it in a third workspace. That workspace must be added to the rule and to the window.
6. With a saved rule, restart with two windows, a second workspace active, a changed display and revoked access. A window may be linked only when every condition above holds, for example on a later visit to a workspace in the rule. Type in another app throughout. Focus must never move.
7. With a saved rule with a share and zones, open two windows and restart Reprise. Confirm the notice, focus the second window and use **Koppla valt fönster**. Only that window may be linked, with the saved share and zones. Repeat and switch window while the dialog is open or just after consent. Nothing may be linked. The command must be missing on workspaces outside the rule and once a window of the app is linked.
8. Share a saved app from Alfa with Beta, then quit Reprise with Beta active and start it again. The window must be linked in Beta with Alfa as owner, and Hyper + W in Beta must only end Beta's share.
