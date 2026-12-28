# Workflow and settings

This page describes behaviour in the current source. It is not evidence of a tested or released build. The [proposed targets](criteria/workflow-settings.md) go further in several places.

## Settings panel

Open **Inställningar…** from the status menu. The panel has five tabs.

| Tab | What it changes |
| --- | --- |
| **Kortkommandon** | Key and modifiers for each global shortcut. Changes apply after **Spara kortkommandon**. Duplicates and Hyper + V are rejected. If a new shortcut cannot be registered, Reprise tries to restore the previous set. |
| **Zoner** | Change the drag modifier for the active workspace. The selection takes effect immediately. |
| **Arbetsytor** | Create, rename and remove workspaces. At least two must remain. Unlink a workspace's windows before removing it. Files and browser profiles stay on the Mac. |
| **Utseende** | Theme for Krans and Kompass. |
| **Animationer** | One macOS window animation setting, plus links to System Settings. |

Keys follow physical positions on an ANSI keyboard, so the printed character can differ on other layouts.

### Theme presets

The presets are Reprise, Forest, Darcula, macOS Dark, macOS Light, Nord, Dracula, Solarized Light, Solarized Dark, Gruvbox and Tokyo Night. **Skapa eget tema** starts from the selected theme. A custom theme can be saved only when it passes the contrast checks. Presets cannot be edited or deleted.

### macOS animations

**Animera fönster som öppnas** changes `NSAutomaticWindowAnimationsEnabled`, a global preference for the current macOS account. It affects some windows in other apps too, and running apps may need to be reopened.

Reprise asks before each change, saves the previous value and reads the result back. It refuses managed or unexpected values. Quitting Reprise does not restore the setting. Turn it back on in the same tab.

Reprise only reads **Minska rörelse** and does not change the Dock. This setting does not remove Dock, Mission Control or Space animations.

## Window shortcut cycle

Hyper + Tab is the default shortcut for **Växla mellan fönster**. Each press moves to the next available window on the active workspace. Linked windows come first, followed by eligible apps with unlinked windows. Focusing an unlinked window does not link it.

- For an unlinked app, only its own focused window is considered.
- Hidden apps and minimized windows are skipped. An app with a window owned by another workspace does not contribute unlinked windows.
- **Växla fönster på arbetsytan** in the status menu lists the same choices by app name, without window titles.

This does not replace Command + Tab, which still shows every app.

## Sharing a window

Focus a window that belongs to another workspace and use Hyper + W or **Koppla eller lossa fönster**. The active workspace then shows it too. You can also focus a linked window in the workspace that owns it and choose workspaces under **Dela mellan arbetsytor**. Both show the same window in each workspace, including its content, account and unsaved changes. They do not create a separate session.

What the link command does depends on where the window belongs:

| Window | Result |
| --- | --- |
| Not linked | Linked to the active workspace, which becomes its owner. |
| Owned by another workspace | Also shown here. The owner stays the same and no extra dialog appears, except for Edge. |
| Already shown here by another owner | No longer linked here. The owner, other workspaces and the open window stay. |
| Owned by the active workspace | Unlinked. A shared window then leaves every workspace, and the notice names them. |

An ordinary Edge window asks for consent and a profile lock check before it appears in a further workspace. If Reprise minimized the window and you brought it back from the Dock, Reprise first confirms that it is visible. A hidden window, or one whose state is unclear, is refused.

In a workspace that shows the window without owning it, **Dela mellan arbetsytor** only offers to stop sharing there. Other workspaces and zones are changed in the owner's workspace.

Each workspace can have its own zone for the window under **Zon på** followed by the workspace name. Reprise uses it at the next switch if the display and layout still match. Otherwise the window keeps its position. Sharing lasts until Reprise quits, unless it is part of a [saved link](#saved-window-links).

A pinned window already appears on every workspace. Pinned windows, the project's dedicated Edge window and documents saved as a workspace resource cannot be shared.

## Saved window links

Linking a window with Hyper + W or **Koppla eller lossa fönster**, sharing it, moving it or choosing its zone saves the link at once. There is no extra prompt, and the message says where it was saved. The number of windows does not matter. Saving a link does not allow Reprise to open the app. If something cannot be saved, the message says why and the link lasts until Reprise quits.

Unlinking the same way in the workspace that owns the window deletes the app's saved link for that workspace. It also withdraws that workspace's choice to open the app under **Arbetsytans appar**. Other workspaces keep theirs. Closing the window or app, or quitting Reprise, keeps the saved link.

If the app already has a saved link and none of its windows is linked, linking it in another workspace adds that workspace. The window gets the saved sharing and zones, and the owner stays the same.

Use the manual commands for windows that are already linked but not saved, or when Reprise reports that a saved link could not be updated.

- **Spara arbetsytans kopplingar…** reviews every window linked to the active workspace in one step. The dialog lists what will be saved and why any window is skipped. Choose **Spara** to confirm.
- **Sparade fönsterkopplingar** handles one app at a time. **Kom ihåg [app] på [arbetsyta]…** saves the front app, **Uppdatera regeln för [app]…** replaces its rule and **Använd sparad delning för [app]…** applies the saved sharing now. **Glöm [app-ID] · [arbetsyta]…** removes a rule.

After a restart, Reprise tries the rules that the active workspace owns or shares. This happens at startup, after an ordinary workspace switch and when an app launches. The window keeps its original owner, shares and zones, whichever of its workspaces you start in. Other rules wait until you switch to a workspace they include. Until then their windows are unlinked and can stay visible. Linking such a window by hand adds the workspace to the rule. Reviewed and assistant-planned switches do not trigger saved links.

- The app must already be running as a single copy with exactly one ordinary, visible window. Hidden, minimized or multiple windows are not linked.
- A rule stores the app, not the document, so the window can show different content than when it was saved.
- Linking does not move or focus the window. Saved zones apply at a later switch, with the same display and layout checks as above.
- Each app can have one rule, owned by one workspace. Signed apps in `/Applications`, `/System/Applications` and `~/Applications`, including subfolders, qualify, Apple apps too. Edge, background apps and pinned windows are excluded, since Reprise cannot see which profile an Edge window uses. Saved [Edge profiles](#existing-edge-profiles) and document references are separate settings.
- If two windows of one app are linked with different sharing, the first rule is kept. The other link then lasts for the session only, and Reprise says so.
- A rule is not updated if other linked windows of the app have different sharing, or if saving fails. Reprise says so and keeps the earlier rule. After a move or an ended share, that rule is paused until Reprise restarts. To use it again sooner, save the linked window again with **Spara arbetsytans kopplingar…** or under **Sparade fönsterkopplingar**.
- A rule left by a removed workspace is replaced the next time you link the app.
- If **Arbetsytans appar** opens and links the app first, saved sharing is not applied automatically. Use **Använd sparad delning för [app]…**.

## Shift during a drag

Shift can be pressed before or during a window drag. Reprise keeps the original press position and earliest observed frame, so a late press or a briefly delayed window read need not end the gesture. A preview alone never permits a drop. The key must be held at release, and the movement must be verified for the same focused window. Escape cancels.

Each workspace can use other keys or turn this off under **Zoner vid dragning** in the layout menu.

## Independent column splits

In **Anpassa zoner…**, choose **Egna** under **Rader**. Enter heights from top to bottom, with `/` between zones and `;` between columns. For widths `26/37/37`, the heights `100;60/40;100` split only the middle column.

Each column must total 100. A zone needs at least 10%, with up to 6 zones per column and 12 in total. Assistant proposals can use the same splits through [`heights`](configuration-splits.md).

## Existing Edge profiles

**Befintlig Edge-profil** links a workspace to an ordinary Edge profile by its directory name. Several workspaces can use the same profile, but they then share logins, cookies, history and extensions.

**Öppna nytt Edge-fönster** requests a window in that profile. **Öppna vid byte hit om Edge är stängt** is off by default. **Öppna vid byte hit även om Edge är igång** is a separate choice for when another profile is open. It can open a duplicate window. Link the new window yourself. The dedicated project profile under **Öppna projektets Edge-fönster** is separate and unchanged. See [profile limits and storage](edge-profiles.md).

## Extensions pending

These areas are still being extended. Do not rely on their details as a stable contract.

- **Agent review.** **Planera fönster med AI** exchanges a window plan with an assistant by copy and paste, or through **Dela med lokal MCP-klient…** with a helper started in [`--context` mode](context-mcp.md). The user selects what to share and approves the plan locally in both cases. **Hämta förslag** opens a queued plan for review and does not apply it by itself. Reprise does not contact an AI service. See the [handoff notes](agent-handoff.md).
- **Optional resume.** Under **Arbetsytans appar**, selected apps can be opened when the user switches to a workspace. This is opt-in. When Reprise can verify a fresh launch with exactly one eligible window, it attempts to link it. It does not restore documents or positions. A saved window link alone never opens an app. See [resume rules](resume-apps.md).

## Local storage

Settings are stored in separate files under `~/Library/Application Support/Reprise/`. [Security and privacy](../SECURITY.md#what-stays-on-disk) lists their contents. The undo action for configuration changes covers the project catalogue only, not shortcuts, themes, profile links, resume choices, saved window links or the macOS animation setting.
