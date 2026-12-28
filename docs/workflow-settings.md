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

Focus a linked window and choose workspaces under **Dela mellan arbetsytor**. This shows the same window in each of them, including its content, account and unsaved changes. It does not create a separate session.

Each workspace can have its own zone for the window under **Zon på** followed by the workspace name. Reprise uses it at the next switch if the display and layout still match. Otherwise the window keeps its position. Sharing lasts until Reprise quits.

Pinned windows, the project's dedicated Edge window and documents saved as a workspace resource cannot be shared.

## Shift during a drag

Shift can be pressed before or during a window drag. Reprise keeps the original press position and earliest observed frame, so a late press or a briefly delayed window read need not end the gesture. A preview alone never permits a drop. The key must be held at release, and the movement must be verified for the same focused window. Escape cancels.

Each workspace can use other keys or turn this off under **Zoner vid dragning** in the layout menu.

## Independent column splits

In **Anpassa zoner…**, choose **Egna** under **Rader**. Enter heights from top to bottom, with `/` between zones and `;` between columns. For widths `26/37/37`, the heights `100;60/40;100` split only the middle column.

Each column must total 100. A zone needs at least 10%, with up to 6 zones per column and 12 in total. Assistant proposals can use the same splits through [`heights`](configuration-splits.md).

## Existing Edge profiles

**Befintlig Edge-profil** links a workspace to an ordinary Edge profile by its directory name. Several workspaces can use the same profile, but they then share logins, cookies, history and extensions.

**Öppna nytt Edge-fönster** requests a window in that profile. **Öppna vid byte hit om Edge är stängt** is off by default. Link the new window yourself. The dedicated project profile under **Öppna projektets Edge-fönster** is separate and unchanged. See [profile limits and storage](edge-profiles.md).

## Extensions pending

These areas are still being extended. Do not rely on their details as a stable contract.

- **Agent review.** **Planera fönster med AI** exchanges a window plan with an assistant by copy and paste. The user selects what to share and approves the plan locally. Reprise does not connect to the assistant. See the [handoff notes](agent-handoff.md).
- **Optional resume.** Selected apps can be opened when the user switches to a workspace. This is opt-in. When Reprise can verify a fresh launch with exactly one eligible window, it attempts to link it. It does not restore documents or positions. See [resume rules](resume-apps.md).

## Local storage

Settings are stored in separate files under `~/Library/Application Support/Reprise/`. [Security and privacy](../SECURITY.md#what-stays-on-disk) lists their contents. The undo action for configuration changes covers the project catalogue only, not shortcuts, themes, profile links, resume choices or the macOS animation setting.
