# The guide for a new user

This page describes behaviour in the current source. The decisions and the layout are covered by synthetic tests. The installed guide in `c8bf92f` opened from General and appeared above ordinary windows while another app was active. The automatic first launch and permission flow still need a clean account. See [what a person should try](#what-a-person-should-try).

## When it opens

**Kom igång med Reprise** opens by itself at one start only: the first one. A start is the first one when the data folder, `~/Library/Application Support/Reprise`, is absent or holds nothing when the start begins. Reprise looks before it creates the list of workspaces. A `.DS_Store` file, which Finder leaves in a folder that was only looked at, counts as nothing.

Everything else is an existing user, and every doubt gives that answer:

- any file or folder in the data folder, whatever it holds: a list of workspaces in the current or the older format, shortcuts, links, themes, a browser profile
- a file that cannot be read, since only names are looked at
- a folder of files that a [repair](workflow-settings.md#a-file-that-cannot-be-read) set aside, which stays in the data folder
- a data folder that cannot be listed, that is a link, or that is a file
- an upgrade, since the earlier version left its list in the same folder

Even at a first start the guide stays closed when the start has put a question, for example after a run that did not end in order or about a list that cannot be opened, when Reprise was started with `--quiet`, and in every diagnostic mode. Such a start behaves exactly as before.

There is no saved mark for "the guide has been shown". The first start creates the list, and that makes every later start an ordinary one. A user who quits during the guide therefore does not get it by itself again, and opens it from the settings.

## What changes at a first start

At an ordinary start Reprise lets macOS ask for window control at once and then shows Krans. At a first start with the guide it does neither. macOS is asked when the user presses the button in step 2, after the explanation. The request is the same one, and macOS is still asked at most once for each start.

## The window

The guide is an ordinary window and not a dialog. The menu, Krans and every shortcut work while it is open, which the last step needs. It can be closed at every step with **Stäng**, Esc or the close button, and what has been saved by then stays. Reprise leaves its own windows out of every workspace, so the guide is never linked, moved or put away.

- **Open it again:** **Visa guiden…** under **Inställningar → Allmänt** closes the settings and opens the guide. In the run that began with the guide, and while the guide is open, the status menu also has **Kom igång med Reprise…** below **Kortkommandon och hjälp…**. Otherwise the row is absent, so that the menu stays short. The guide comes in front of other windows when it is asked for, also if macOS refuses to activate Reprise.
- **Size:** 660 by 612 points plus the title bar. It fits the visible area of a 1280 by 800 display with the Dock in view. Every step fits without scrolling at the ordinary text size, also with the longest names. The step still scrolls if something makes it taller.
- **Keyboard:** Return is **Nästa** or **Klar**, Esc is **Stäng**, and Command + Return presses the one action of the step. Tab moves between the name fields. The other buttons and the choice of modifiers follow macOS: they take the keyboard with **Tangentbordsnavigering** turned on in System Settings, and VoiceOver reaches them always.
- **VoiceOver:** each step is announced when it comes, as is every result of an action and the moment window control is given. The row of dots in the header is hidden from VoiceOver, since "Steg 2 av 5" says the same.
- **State without colour:** a filled circle with a check is done or active, a dashed circle is not yet, an hourglass is waiting, a triangle is a warning and an octagon with a cross is a refusal. Each has its words beside it.

## The steps

| Step | What it shows | What it changes |
| --- | --- | --- |
| 1 **Välkommen till Reprise** | What Reprise does, where it is found in the menu bar, and the four steps to come. | Nothing. |
| 2 **Fönsterstyrning** | Why the permission is needed, that it is broad, what Reprise uses it for and what it does not save, and where the switch is. A row shows the state as macOS reports it, read again every second. | Nothing in Reprise. **Be macOS om åtkomst** lets macOS show its own request. After that the button is **Öppna Systeminställningar** and opens the page with the switch. The user alone flips it. When it is on, the row changes and the guide comes back into view without taking the keyboard. |
| 3 **Namnge dina arbetsytor** | The first three workspaces with the names they have. | **Spara namn** and **Nästa** rename the workspaces whose field differs, one at a time, through the code that **Inställningar → Arbetsytor** uses. A name that is refused is said in words, the step stays, and the names before it are saved. An emptied field keeps the name. No workspace is created, removed or reordered, and the icon follows the name as it always does. |
| 4 **Välj tangenter för kortkommandon** | One choice of modifiers for every shortcut, how many shortcuts use which modifiers now, what Hyper is, and that macOS does not report a key that another app holds. | Only **Använd för alla kortkommandon** changes anything. It registers and saves the whole set the way the settings do and says what became of it. **Nästa** saves nothing. A shortcut file that cannot be read is never saved over. |
| 5 **Prova** | Three things to try with the shortcuts as they are saved now: link a window, switch workspace, and drag a window to a zone with the active workspace's own drag key. Under each, a row shows what Reprise sees: links here, the active workspace, windows with a zone here. | Nothing by itself. In this step only, the window stays above other windows, so that it is in view while the user works in other apps. It moves to the right edge of the screen when the step opens, unless the user has moved it, and the text says that it can be moved out of the way. |

Notes on step 5:

- A shortcut that macOS did not take is replaced by the name of the menu command, so the text never names a key that does not work.
- The guide is Reprise's own window. While it has the keyboard there is no window to link, so the text says to click a window of another app first.
- The zones of a drag are drawn above the guide, but the window that is dragged is below it. On a small display the guide covers part of the zones' area until it is moved.
- With **Koppla fönster automatiskt** on, which the guide does not change, a window may be linked before the key is pressed, and a switch also puts away windows that are linked nowhere. The text says both.
- The rows are read from the links that Reprise holds in memory, once a second, and only while this step is shown.

## One set of modifiers for every shortcut

The same change is in **Inställningar → Kortkommandon** as **Samma modifierare för alla** with **Byt i alla rader**. There it changes the draft only, like every other choice in that tab, and applies with **Spara kortkommandon**. The defaults are unchanged: fifteen of sixteen use Hyper. Nobody's shortcuts change unless that person asks.

The rule, in the order of the rows:

- Every shortcut gets the chosen modifiers and keeps its key.
- Two shortcuts with the same key cannot be equal. The lower row keeps its own modifiers. If those are the chosen ones already, it takes the modifiers that the upper row gave up. With the defaults and Control + Option, **Öppna eller stäng Krans** becomes Control + Option + K and its alternate stays Control + Command + K.
- A shortcut on V keeps its modifiers when the choice is Hyper, since Hyper + V is reserved.

A set that was valid is valid afterwards, so the change is never refused. The summary says how many shortcuts have the modifiers and names each one that has others, with the reason.

macOS registers a shortcut that another app already holds without an error. Neither the guide nor the settings can see such a clash, and both say so.

## Empty lists

A new user meets three lists with nothing in them, and each already says so: Krans says in its middle that the workspace has nothing linked and, with window control, how to drag an app to it. Search shows the same count on each row. **Fönster här** in the menu shows **Inga kopplade fönster**. Nothing was added there. Without window control Krans has no row of apps to drag from, and step 2 of the guide is what explains why.

## Where it is in the source

| File | Holds |
| --- | --- |
| `Sources/RepriseApp/FirstRun.swift` | When the guide opens, the steps and what the last step reads. |
| `Sources/RepriseApp/FirstRunModel.swift` | The state of the guide and the only places where it changes anything. |
| `Sources/RepriseApp/FirstRunView.swift` | The steps on screen. |
| `Sources/RepriseApp/FirstRunWindow.swift` | The window, and the two functions that the start and the menu call. |
| `Sources/RepriseApp/SettingsPanelShortcuts.swift` | `settingModifiers`, its summary and the draft change for the settings. |

The start calls `FirstRun.isNew` before the session begins and `FirstRun.opens` where it used to ask for access. The menu calls `addFirstRun(to:)`.

## Tests

`FirstRunTests` covers when the guide opens, what each step changes and does not change, the texts of the last step, the menu row and the layout. `ShortcutModifierTests` covers the rule for modifiers, with three hundred generated sets. The tests use a list in a temporary folder and stand-ins for macOS and for the shortcuts. They show no window, ask macOS for nothing and register no shortcut.

The layout tests build the real window without showing it and draw it in light and dark. To keep the pictures, name a folder:

```sh
REPRISE_FIRST_RUN_RENDERS=/path/to/folder swift test --filter FirstRunTests
```

## What a person should try

None of this can be shown by a test, since it needs macOS, a display and other apps.

1. With an empty data folder in a test account: start Reprise from Finder. The guide opens, Krans does not, and macOS asks for nothing until the button in step 2 is pressed.
2. In step 2: the request from macOS and System Settings come in front of the guide. Flip the switch. The row changes within a second or two and the guide comes back into view.
3. Quit and start again: no guide, and the names and shortcuts from the guide are in use.
4. With existing data: start, and start after an upgrade. No guide. Open it from **Inställningar → Allmänt**.
5. In step 5: the guide moves to the right edge and stays above other apps, Hyper + W or the chosen shortcut links the window that was clicked last, and the rows follow. A switch leaves the guide in view. Drag a window with Shift held: the zones show above the guide.
6. Esc with the keyboard in a name field, Return in a name field, and the whole guide with VoiceOver and with keyboard navigation turned on.
7. A start at login and a start after a crash with an empty data folder cannot happen in ordinary use. With `--quiet` and an empty folder: no guide, and the request from macOS as before.
