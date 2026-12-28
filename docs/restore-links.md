# Saved window links

**Sparade fönsterkopplingar** in the status menu lets the user save the front window's link as a rule for its app. After Reprise restarts, a matching window can be linked again with the saved sharing and per-workspace zones. Nothing is saved without confirmation, and pins are never saved.

A rule identifies an app, not a window. It contains the owner workspace ID, the bundle identifier, the signature identity, the IDs of shared workspaces and the chosen zones, including display ID and layout. Titles, documents, paths and window frames are not stored. The restored window may therefore show a different document.

## When a rule is tried

`restoreLinksIfNeeded()` runs after startup, after a completed workspace change and after the resume feature opens an app. It never opens an app. A new call replaces the pass in progress. Only rules owned by the active workspace are considered. A share does not make another workspace an owner.

A window is linked only when all of these hold:

- Exactly one copy of the app is running, from the only installed copy directly in `/Applications`. It is a regular app and both its bundle and process pass the saved signature check. Edge, Apple apps and background apps are excluded.
- No other existing workspace has a rule for the same app, and no window of the app is already linked.
- The app exposes exactly one standard, visible window, stable for three looks and one final check. The checks and limits are the same as for [workspace apps](resume-apps.md).
- The window does not show a document reserved by a workspace.
- The visit, catalogue, displays, manual window actions and drag counter are unchanged, and Reprise shows no dialog or opening in progress.

Linking does not raise, activate, reveal, move or resize the window. Zones apply at the next switch, and only if the display and layout still match. Shares with removed workspaces are ignored. If anything is unclear, nothing is linked and the rule remains.

## Existing links and removals

- If the window is already linked, for example by the resume feature, its sharing is left alone. A notice points to **Använd sparad delning**, which requires confirmation and replaces the current sharing and zones.
- After an explicit unlink, a move or an ended share, the rule is not used again until Reprise restarts or the user approves it again.
- Each rule is settled once per app process. Closing the linked window does not make Reprise adopt another window of that process. A relaunched app gets a new attempt.
- Later changes to sharing or zones are not saved automatically. The menu offers an update.
- **Glöm** removes a rule and leaves live links alone. Rules of deleted workspaces remain listed as **Borttagen arbetsyta** so they can be removed.

## Limits

- Apps with several windows, splash windows or unexplained surfaces need manual linking.
- A drag or window action during the check stops that attempt. The next trigger tries again.
- Accessibility access granted after startup has no effect on rules until the next trigger.

## Manual check

Use a disposable signed app in `/Applications`. Save it with one share and a zone, restart Reprise and confirm the link, share and zone. Repeat with two windows, a second workspace active, a changed display, revoked access, an explicit unlink followed by switches, and typing in another app throughout. Only the first case and a later visit to the owner workspace may link, and focus must never move.
