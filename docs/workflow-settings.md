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

Reprise only reads **Minska rörelse** and does not change the Dock. The button opens **Hjälpmedel → Rörelse** on macOS 26 and later, and **Hjälpmedel → Bildskärm** on earlier versions. This setting does not remove Dock, Mission Control or Space animations.

## Window shortcut cycle

Hyper + Tab is the default shortcut for **Växla mellan fönster**. Each press moves to the next available window on the active workspace. Linked windows come first, followed by eligible apps with unlinked windows. Focusing an unlinked window this way does not link it.

- For an unlinked app, only its own focused window is considered.
- Hidden apps and minimized windows are skipped. An app with a window linked only to other workspaces does not contribute unlinked windows.
- **Växla fönster på arbetsytan** in the status menu lists the same choices by app name, without window titles.

This does not replace Command + Tab, which still shows every app.

## Windows and workspaces

Workspaces fill themselves as you work. **Koppla fönster automatiskt** in the status menu is on by default.

1. Switch to an empty workspace. All windows are hidden.
2. Bring a window forward and use it for a moment. It is linked here, and a short notice says so.
3. Drag it to a zone. It gets that zone on this workspace only.
4. Switch to another workspace and repeat, with the same windows or others.
5. Switch back. The windows return to their zones, and nothing else is in view.
6. Quit an app and switch to a workspace where it is linked. It opens and its window moves to the zone. Turn this off with **Öppna kopplade appar vid byte**.

The same window can be on several workspaces with a zone on each. It is one window, with the same content, account and unsaved changes. It is not a separate session.

| Hyper + W on a window that is | Result |
| --- | --- |
| Not linked here | Linked here too. Other workspaces keep it. |
| Linked here | Unlinked here only and minimized. It is not linked here again until you use Hyper + W or place it in a zone here. |
| Pinned | Refused. A pinned window is already on every workspace. |

Minimizing a linked window also unlinks it from the active workspace. Bring it forward here to link it again, with the same zone. Turn this off with **Koppla loss fönster som minimeras** in the status menu. The [exact rules](restore-links.md#minimizing-a-linked-window) say when Reprise leaves the link alone.

**Fönster här** in the status menu lists the windows linked to the active workspace: app name, zone number, and whether the window is pinned or shared with other workspaces. Each kind has its own symbol. Several windows of one app are numbered. If the window in front is not linked here, the last row says so. Window titles are not shown.

**Dela mellan arbetsytor** shows and changes all workspaces and zones of the focused window. The project's dedicated Edge window and documents saved as a workspace resource cannot be on several workspaces.

With **Koppla fönster automatiskt** off, only Hyper + W and the menu link windows, minimizing never unlinks, and unlinked windows stay in view when you switch. Turning it off shows the unlinked windows that Reprise had hidden.

## Saved window links

Workspaces, zones and unlinks are saved per app as soon as they change. After a restart of Reprise, an app with exactly one ordinary window is linked again. If it has several, bring the right one forward. Starting Reprise never opens an app. A switch does, see [opening linked apps](resume-apps.md).

Background apps, pinned windows, a project's own Edge window and apps outside the application folders are not saved. The notice then says that the link lasts until Reprise quits. **Sparade fönsterkopplingar** lists what is saved and removes it per workspace. See [saved links](restore-links.md) for the exact rules, limits and a manual check.

## Shift during a drag

Shift can be pressed before or during a window drag. Reprise keeps the original press position and earliest observed frame, so a late press or a briefly delayed window read need not end the gesture. A preview alone never permits a drop. The key must be held at release, and the movement must be verified for the same focused window. Escape cancels.

Each workspace can use other keys or turn this off under **Zoner vid dragning** in the layout menu.

## Independent column splits

In **Anpassa zoner…**, choose **Egna** under **Rader**. Enter heights from top to bottom, with `/` between zones and `;` between columns. For widths `26/37/37`, the heights `100;60/40;100` split only the middle column.

Each column must total 100. A zone needs at least 10%, with up to 6 zones per column and 12 in total. Assistant proposals can use the same splits through [`heights`](configuration-splits.md).

## Existing Edge profiles

**Befintlig Edge-profil** links a workspace to an ordinary Edge profile by its directory name. Several workspaces can use the same profile, but they then share logins, cookies, history and extensions.

**Öppna nytt Edge-fönster** requests a window in that profile. **Öppna vid byte hit om Edge är stängt** is off by default. **Öppna vid byte hit även om Edge är igång** is a separate choice for when another profile is open. It can open a duplicate window. The new window is not linked when it opens. Bring it forward later or use Hyper + W. Edge windows are linked and saved per workspace [like other apps](edge-profiles.md#saved-links), also without a chosen profile. The dedicated project profile under **Öppna projektets Edge-fönster** is separate and unchanged. See [profile limits and storage](edge-profiles.md).

## Extensions pending

These areas are still being extended. Do not rely on their details as a stable contract.

- **Agent review.** **Planera fönster med AI** exchanges a window plan with an assistant by copy and paste, or through **Dela med lokal MCP-klient…** with a helper started in [`--context` mode](context-mcp.md). The user selects what to share and approves the plan locally in both cases. **Hämta förslag** opens a queued plan for review and does not apply it by itself. Reprise does not contact an AI service. See the [handoff notes](agent-handoff.md).

## Local storage

Settings are stored in separate files under `~/Library/Application Support/Reprise/`. [Security and privacy](../SECURITY.md#what-stays-on-disk) lists their contents. The undo action for configuration changes covers the project catalogue only, not shortcuts, themes, profile links, saved window links or the macOS animation setting.
