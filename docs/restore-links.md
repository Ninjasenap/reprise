# Saved window links

Linking an eligible window with Hyper + W or **Koppla eller lossa fönster** saves a rule for its app without a further prompt. After Reprise restarts, a matching window can be linked again. Saving a rule never authorizes Reprise to open the app. That requires a separate approval under [workspace apps](resume-apps.md).

## What is saved automatically

Only an explicit link by the user is saved, and only when all of these hold:

- The app is an ordinary signed app directly in `/Applications`, running as a single copy. Its signature is verified before saving. Edge, Apple apps and background apps are excluded.
- The linked window is the app's only window and can be identified without ambiguity.
- No other workspace has a rule for the app. Another owner's rule is never replaced, including one left by a removed workspace.

Otherwise the link lasts for the current session only. The dedicated project Edge window is always session only. Links created by a saved rule, workspace apps or an assistant plan do not create rules.

**Spara arbetsytans kopplingar…** and **Sparade fönsterkopplingar** remain as a manual fallback for windows that are already linked but not saved, and for rules that could not be updated. Both ask for confirmation and apply the same eligibility rules.

Pins are never saved. [Edge profile links](edge-profiles.md) and a workspace's saved document reference are separate settings. Linking or unlinking a window does not change them.

A rule identifies an app, not a window. It contains the owner workspace ID, the bundle identifier, the signature identity, the IDs of shared workspaces and the chosen zones, including display ID and layout. Titles, documents, paths and window frames are not stored. The restored window may therefore show a different document.

## When a rule is tried

`restoreLinksIfNeeded()` runs after startup, after a completed workspace change and after the resume feature opens an app. It never opens an app. A new call replaces the pass in progress. Only rules that the active workspace owns, or that share with it, are considered. The window always gets the owner in the rule. A share does not make another workspace an owner.

A window is linked only when all of these hold:

- Exactly one copy of the app is running, from the only installed copy directly in `/Applications`. It is a regular app and both its bundle and process pass the saved signature check. Edge, Apple apps and background apps are excluded.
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
- Hyper + W or the menu on a window owned by another workspace shares it with the active workspace instead of creating a rule. An existing rule of the owner gets the new share. Without one, the share lasts for the session only, and the notice says so. The same command again ends only that share and updates the rule. An approval under **Arbetsytans appar** is kept.
- An explicit unlink with Hyper + W or the menu in the owner's workspace deletes the app's saved rule for that workspace. It also deletes that workspace's approval to open and link the app under **Arbetsytans appar**, if there is one. Rules and approvals owned by other workspaces are kept.
- Closing the window or app, removing stale links and quitting Reprise are not unlinks. They keep the rule.
- Changing sharing or a zone in the menu updates an existing rule without a prompt. Moving the window to another workspace moves the rule there, but not an approval under **Arbetsytans appar**. Without a saved rule, these changes last for the session only.
- The rule is not updated if the app has several linked windows or saving fails. The live change still applies, a message explains this and the earlier rule remains. After a move or an ended share, that rule is not used again until Reprise restarts or the user approves it again.
- Linking a reopened window by hand keeps the sharing and zones already in its rule, but does not apply them to the window. **Använd sparad delning** does.
- Each rule is settled once per app process. Closing the linked window does not make Reprise adopt another window of that process. A relaunched app gets a new attempt.
- **Glöm** under **Sparade fönsterkopplingar** removes only the link rule and leaves live links alone. Rules of deleted workspaces remain listed as **Borttagen arbetsyta** so they can be removed.

## Limits

- Apps with several windows need **Koppla valt fönster** after each restart of Reprise or the app. Splash windows and unexplained surfaces, such as windows on another Space, are not linked automatically and give no notice, but the command can still be used.
- Two kinds of hidden AppKit surface are not counted as windows. One is the backing surface of a menu bar, matched against the actual screen geometry. The other is the 500 × 500 surface that AppKit keeps at the lower left corner of the primary display after text input starts. It is accepted once per process, only with that exact geometry and only when macOS lists its window number on no Space. A minimized window with exactly that frame on another Space could be mistaken for it. This case has not been tested.
- Some apps keep other hidden surfaces. They are still refused, so linking them lasts for the session only.
- Rules cannot safely cover several windows of one app. Reprise's window handles and role IDs last only for the current process. Titles, frames and window order can change or coincide, and window server numbers do not survive an app restart. Storing any of them could attach the wrong window with the wrong sharing. Expanding the store requires a stable identity, such as a verified local document reference, with its own consent and checks. The store therefore keeps one rule per app.
- A drag or window action during the check stops that attempt. The next trigger tries again.
- Accessibility access granted after startup has no effect on rules until the next trigger.

## Manual check

Use a disposable signed app in `/Applications`.

1. Link its only window with Hyper + W. Confirm that no prompt appears and one rule is listed. Restart Reprise and confirm the link.
2. Add a share and a zone. Confirm that no prompt appears, then restart and confirm the link, share and zone.
3. Close the window, quit the app and quit Reprise in turn. The rule must remain each time.
4. Approve the app under **Arbetsytans appar**, then unlink its window. Both entries for this workspace must be gone, and entries for other workspaces unchanged. Restart and confirm that the app is neither opened nor linked.
5. Link an app with two windows, and an app with a rule in another workspace. Neither may create or replace a rule.
6. With a saved rule, restart with two windows, a second workspace active, a changed display and revoked access. A window may be linked only when every condition above holds, for example on a later visit to a workspace in the rule. Type in another app throughout. Focus must never move.
7. With a saved rule with a share and zones, open two windows and restart Reprise. Confirm the notice, focus the second window and use **Koppla valt fönster**. Only that window may be linked, with the saved share and zones. Repeat and switch window while the dialog is open or just after consent. Nothing may be linked. The command must be missing on workspaces outside the rule and once a window of the app is linked.
8. Share a saved app from Alfa with Beta, then quit Reprise with Beta active and start it again. The window must be linked in Beta with Alfa as owner, and Hyper + W in Beta must only end Beta's share.
