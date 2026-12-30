# Workflow and settings

This page describes behaviour in the current source. It is not evidence of a tested or released build. The [proposed targets](criteria/workflow-settings.md) go further in several places.

## Settings panel

Open **Inställningar…** from the status menu. Lasting choices live here. The [status menu](#status-menu) only operates windows and workspaces. The panel has eight tabs.

| Tab | What it changes |
| --- | --- |
| **Arbetsytor** | Create, rename and remove workspaces. At least two must remain. With twelve, the row for creating one is turned off and says why. Unlink a workspace's windows before removing it. Files and browser profiles stay on the Mac. **Arbetsytans resurser…** edits the links and documents of the active workspace. |
| **Kopplingar** | Automatic linking, unlinking of minimized windows, opening of linked apps and workspace suggestions. Lists the saved window links, and reports outcomes under **Felsökning**. A list that cannot be read is explained here, see [a file that cannot be read](#a-file-that-cannot-be-read). |
| **Layout** | Default layout, layout for one display, saved layouts, drag modifier and layout suggestions for the active workspace. No windows move. |
| **AI** | Assistant control, and configuration through the clipboard. |
| **Kortkommandon** | Key and modifiers for each global shortcut. One line says that Hyper is Control, Option, Shift and Command held together, since fifteen of the sixteen defaults use it. An alternate shortcut is listed directly below the shortcut it repeats. The saved order is unchanged. **Samma modifierare för alla** with **Byt i alla rader** gives every row the same modifiers in the draft. A row that would become equal to another, or Hyper + V, keeps other modifiers, and a line says which. See [one set of modifiers](first-run.md#one-set-of-modifiers-for-every-shortcut). Changes apply after **Spara kortkommandon**. Duplicates and Hyper + V are rejected. If macOS refuses a new shortcut, Reprise tries to restore the previous set. macOS reports no error when another app already holds the same keys, so the tab says that this cannot be seen here and asks the user to try the shortcut after saving. A shortcut file that cannot be read is explained here, see [a file that cannot be read](#a-file-that-cannot-be-read). |
| **Utseende** | Theme for Krans, and high contrast for the active workspace. **Förhandsvisa hög kontrast** above the preview changes only that picture. |
| **Animationer** | One macOS window animation setting, plus links to System Settings. |
| **Allmänt** | **Starta Reprise vid inloggning**, with the status that macOS reports, **Visa guiden…**, which closes the settings and opens the [guide for a new user](first-run.md), and **Om Reprise** with name, version and build. See [start at login](#start-at-login) and [about](#about-reprise). |

Changes take effect at once, except shortcuts and custom themes, which are saved with their own buttons. If the active workspace or its settings change while the panel is open, a choice made for the earlier state is refused with a message. **Ångra inställningsändring…** appears at the bottom of the panel when the latest change to the project catalogue can be undone.

Keys follow physical positions on an ANSI keyboard, so the printed character can differ on other layouts.

### A file that cannot be read

The shortcuts and the saved window links each live in a file of their own, and each is checked strictly before it is used. A file that fails a check is never changed, repaired or deleted. The **Kortkommandon** tab and the **Kopplingar** tab then say why, in the same causes as the [start dialog](recovery.md#when-the-list-cannot-be-opened) uses for the list of workspaces, and offer up to three actions.

| Action | What it does |
| --- | --- |
| **Försök igen** | Reads the file again. For the shortcuts, Reprise also registers what the file holds. |
| **Visa mappen** | Opens the folder in Finder: `~/Library/Application Support/Reprise/` for the shortcuts and its `Durable` folder for the links. |
| **Börja om med förvalda kortkommandon…** or **Börja om med tom lista…** | Asks once more, then moves the file and what lies beside it into a new folder in the same folder. Nothing is deleted or overwritten. Reprise continues with the default shortcuts or an empty list, and the message names the new folder. |

The new folder is named `Undanlagda kortkommandon` or `Undanlagda kopplingar`, followed by date and time, for example `Undanlagda kortkommandon 2026-01-02 03.04.05`. A second one within the same second gets ` (2)` after the name. To take the old file back, quit Reprise and move it out of that folder by hand.

Starting over is offered only when the file itself or a file beside it is at fault: damaged or foreign content, a journal that cannot be used, a file beside it that Reprise did not make, or a file that is a link, too large or readable for others. It is not offered, and the text says why, when:

- another program holds the folder or the file. Close it and choose **Försök igen**.
- the file was saved by a later version of Reprise. Start that version to use it. An older build recognises this by the version number in the file, so every change to what is stored must raise that number.
- the folder is not private to the account. Correct the folder first.

The file is read once more under the same lock as a save, immediately before it is moved. A file that can be read by then, is held by another program or comes from a later version stays where it is.

While the shortcut file cannot be read, the shortcut rows are disabled and nothing can be saved over it. While the list of links cannot be read, no window is linked from it and no app is opened from it. Windows that are linked now stay linked for as long as Reprise runs.

### Start at login

**Starta Reprise vid inloggning** under **Allmänt** adds or removes the app itself as a login item, through `SMAppService.mainApp`. Nothing is installed besides the app, and macOS lists it under **Inloggningsobjekt** in System Settings, where it can also be turned off.

A start at login is quiet: Reprise appears in the menu bar and the dial does not open by itself. How the start is recognised is in [recovery](recovery.md#a-start-that-nobody-asked-to-see).

The switch and the row **Status i macOS** always show what macOS reports, never what was asked for. The status is read when the tab appears, after every change and when Reprise becomes active again.

| Status | Meaning |
| --- | --- |
| **På** | Reprise starts when the user logs in. |
| **Av** | Reprise starts only when the user opens it. |
| **Väntar på godkännande** | Reprise is registered, but macOS does not start it until the user allows it under **Inloggningsobjekt**. The switch is on, and the text says where to go. |
| **Okänd** | macOS knows no login item for this copy of Reprise. Turning the switch on may still add it. |

Each status has its own symbol as well as its own word. **Öppna Inloggningsobjekt…** opens that page of System Settings. If macOS refuses a change and the status does not explain it, the tab shows the system's own answer. macOS requires the app to be code signed. Whether a locally signed build is accepted has not been tested.

Only the user's own press on the switch registers or unregisters anything. Tests use a stand-in for the service and never ask macOS.

### About Reprise

**Om Reprise** under **Allmänt** shows the name, the version and the build of the running copy. All three are read from the app's own property list (`CFBundleName`, `CFBundleShortVersionString` and `CFBundleVersion`), so they always describe the copy that is running. A copy without a property list, such as a development build started outside an app bundle, shows **Okänd** rather than a made-up number.

`AppDelegate.showAbout()` shows the same three values in an ordinary dialog, for a menu item. No menu item calls it yet.

### Theme presets

The presets are Reprise, Forest, Darcula, macOS Dark, macOS Light, Nord, Dracula, Solarized Light, Solarized Dark, Gruvbox and Tokyo Night. **Skapa eget tema** starts from the selected theme. A custom theme can be saved only when it passes the contrast checks. Presets cannot be edited or deleted.

### macOS animations

**Animera fönster som öppnas** changes `NSAutomaticWindowAnimationsEnabled`, a global preference for the current macOS account. It affects some windows in other apps too, and running apps may need to be reopened.

Reprise asks before each change, saves the previous value and reads the result back. It refuses managed or unexpected values. Quitting Reprise does not restore the setting. Turn it back on in the same tab.

Reprise only reads **Minska rörelse** and does not change the Dock. The text under the status follows it: with the setting on, it says that macOS already reduces some animations, and it asks for the setting to be turned on only when it is off. The button opens **Hjälpmedel → Rörelse** on macOS 26 and later, and **Hjälpmedel → Bildskärm** on earlier versions. This setting does not remove Dock, Mission Control or Space animations.

## Status menu

The top level holds what is used every day: Krans, search, the way back, the workspaces, **Koppla eller lossa fönster**, the two submenus for windows, **Inställningar…**, **Kortkommandon och hjälp…** and **Avsluta Reprise**. Everything else is under **Mer**. With six workspaces that is 15 rows at the top level where there were 17.

| Submenu | Content |
| --- | --- |
| **Fönster här** | The linked windows, pinning, closing, sharing, moving and **Växla fönster på arbetsytan** |
| **Placera fönster** | Zones, arranging, **Fönsterlägen** and undo |
| **Mer** | **Granska arbetsyta i Krans…**, the workspace's own Edge window, the Word documents, **Planera fönster med AI** (a window plan exchanged with an assistant), **Visa alla dolda fönster** and **Om Reprise** |

The commands for Edge and Word stand directly in **Mer**, as deep as they were. **Planera fönster med AI** is one level further in than before. **Om Reprise** is also under **Allmänt** in the settings.

Rows for a repair, an ongoing opening, an assistant's question or a suggestion appear only when there is something to act on. A choice that only changes a lasting setting does not belong in this menu.

## Window shortcut cycle

Hyper + Tab is the default shortcut for **Växla mellan fönster**. Each press moves to the next available window on the active workspace. Linked windows come first, followed by eligible apps with unlinked windows. Focusing an unlinked window this way does not link it.

- For an unlinked app, only its own focused window is considered.
- Hidden apps and minimized windows are skipped. An app with a window linked only to other workspaces does not contribute unlinked windows.
- **Växla fönster på arbetsytan** under **Fönster här** lists the same choices by app name, without window titles.

This does not replace Command + Tab, which still shows every app.

## Windows and workspaces

Workspaces fill themselves as you work. **Koppla fönster automatiskt** under **Kopplingar** in the settings is on by default.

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
| Linked here | Nothing changes, and a notice says that it is linked. Press again within three seconds to unlink it here only and minimize it. Bring it forward to link it again. |
| Pinned | Refused. A pinned window is already on every workspace. |

A linked window is always in view. Minimizing it, or hiding its app with Command + H, also unlinks it from the active workspace. Bring it forward here to link it again, with the same zone. Turn this off with **Koppla loss fönster som minimeras** in the same tab. The [exact rules](restore-links.md#minimizing-a-linked-window) say when Reprise leaves the link alone.

**Fönster här** in the status menu lists the windows linked to the active workspace: app name, zone number, and whether the window is pinned or shared with other workspaces. Each kind has its own symbol. Several windows of one app are numbered. If the window in front is not linked here, the last row says so. Window titles are not shown.

**Dela mellan arbetsytor** shows and changes all workspaces and zones of the focused window. The project's dedicated Edge window and documents saved as a workspace resource cannot be on several workspaces.

With **Koppla fönster automatiskt** off, only Hyper + W and the menu link windows, minimizing never unlinks, and unlinked windows stay in view when you switch. Turning it off shows the unlinked windows that Reprise had hidden.

## Saved window links

Workspaces, zones and unlinks are saved per app as soon as they change. After a restart of Reprise, an app with exactly one ordinary window is linked again. If it has several, bring the right one forward. Starting Reprise never opens an app. A switch does, see [opening linked apps](resume-apps.md).

Background apps, pinned windows, a project's own Edge window and apps outside the application folders are not saved. The notice then says that the link lasts until Reprise quits. **Sparade fönsterkopplingar** in the settings lists what is saved and removes it per workspace. See [saved links](restore-links.md) for the exact rules, limits and a manual check.

## Shift during a drag

Shift can be pressed before or during a window drag. Reprise keeps the original press position and earliest observed frame, so a late press or a briefly delayed window read need not end the gesture. A preview alone never permits a drop. The key must be held at release, and the movement must be verified for the same focused window. Escape cancels.

Each workspace can use other keys or turn this off under **Zoner vid dragning** in the **Layout** tab.

## Independent column splits

In **Inställningar → Layout → Anpassa zoner…**, choose **Egna** under **Rader**. Enter heights from top to bottom, with `/` between zones and `;` between columns. For widths `26/37/37`, the heights `100;60/40;100` split only the middle column.

Each column must total 100. A zone needs at least 10%, with up to 6 zones per column and 12 in total. Assistant proposals can use the same splits through [`heights`](configuration-splits.md).

## Extensions pending

These areas are still being extended. Do not rely on their details as a stable contract.

- **Agent review.** **Mer → Planera fönster med AI** exchanges a window plan with an assistant by copy and paste, or through **Dela med lokal MCP-klient…** with a helper started in [`--context` mode](context-mcp.md). The user selects what to share and approves the plan locally in both cases. **Hämta förslag** opens a queued plan for review and does not apply it by itself. Reprise does not contact an AI service. See the [handoff notes](agent-handoff.md).

## Local storage

Settings are stored in separate files under `~/Library/Application Support/Reprise/`. [Security and privacy](../SECURITY.md#what-stays-on-disk) lists their contents. The undo action for configuration changes covers the project catalogue only, not shortcuts, themes, saved window links or the macOS animation setting.
