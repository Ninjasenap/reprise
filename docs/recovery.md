# Recovery | start, quit and a run that did not end in order

Reprise hides other apps and minimizes their windows. This page says what happens to those windows when Reprise starts, quits or ends some other way, and what the user is asked. The code is in `Launch.swift`, `AppDelegate.swift`, `QuitNote.swift`, `StartQuestion.swift` and `Dialogs.swift` in `Sources/RepriseApp`, and in `ProjectStore.swift` and `SQLiteCatalog.swift` in `Sources/RepriseMac`.

## Files in the data folder

The data folder is `Reprise` in the user's Application Support folder.

| File | Written | Removed | Holds |
| --- | --- | --- | --- |
| `session.json` | when a run has opened its list | when the run has shown every window again, or by a start in a later login | process number, kernel start time, one word, and the identifiers of the start of the Mac and of the login |
| `hidden-windows.json` | at quit, see [saved links](restore-links.md) | by the next start, once the list is open | process numbers, window numbers, workspace and zone identifiers |
| `linked-windows.json` | two seconds after a switch or a changed link, and at quit, see [the record of linked windows](restore-links.md#the-same-windows-after-a-restart) | when no window is linked, when it cannot be written, or at a start that finds a newer `hidden-windows.json` | process numbers, start times, window numbers, workspace identifiers and zones with the name of their layout |
| `Undanlagd lista <date> <time>` | when the user starts over with a new list | never by Reprise | the old list and what belongs to it |

No file here holds an app name or a window title.

## Only one copy works at a time

The normal start asks the kernel for the user's other processes with the same program name, before it creates the delegate. Nothing of the last run has been read at that point and no window has been touched.

- The copy that started first keeps running. A tie goes to the lower process number. The decision is `SingleInstance.decide`, a pure function, so two copies reach the same answer whichever of them looks first.
- The kernel lists a process from the moment it starts, but under the program that started it until the new program is loaded, and with the start time it had from the beginning. This was measured with a shell that replaced itself: same process number and start time, another program name. A copy that looks during that interval does not see the other one, and the other one, which has the earlier start time, then keeps running too. Two starts within the same moment can therefore both pass this look.
- The start therefore looks again later, when a copy that was being loaded has long been listed under its own name (`mustGiveWay` in `AppDelegate.swift`): before it puts the question about the last run, when the list cannot be opened and before the user is asked why, and when the list is open, before the quit note is taken and the marker written. A copy that then sees one that started first gives way, in the same way as at the first look. The copy that started first never gets that answer from `SingleInstance.decide`, so one of them always keeps running.
- The last of these looks is where giving way is still safe. Until then the start has read the marker and opened the list, which changes nothing that the other copy needs. Taking the quit note deletes it, so a copy that gave way after that would leave the other one without the only record of the windows that the last run hid. The marker is written right after the note is taken.
- What remains: both copies run if the one that started first stays unlisted under its own name for the whole start of the other one, up to that last look. No such case has been produced.
- The offline commands `--preview-layout` and `--configuration-schema` and the diagnostic modes of a development build return before the guard. A running copy that was started with such an argument is not counted either.
- The copy that gives way writes one line to standard error and exits with status 0. Unless it was started with `--quiet` it posts the local notification `Reprise.second-start`, and the running copy answers as when it is opened a second time: a question or a dialog that waits for an answer comes forward, and otherwise the dial is shown. That dial closes after ten seconds if nobody uses it, like the one at launch.
- A second line of defence: a session marker whose process is still running also stops the start. The same holds when the question about the last run is answered: if another copy has begun to work while the question was open, the answer shows no window and removes no marker, and this start gives way.

Limits. A copy is recognised by the name of its program file, so a renamed program file is only caught by the marker. A release build ignores the diagnostic arguments and runs normally, but is still not counted when started with one. An older copy that hangs keeps every new copy from starting until it is ended in Activity Monitor.

## A start that nobody asked to see

At a start the dial opens by itself, for at most ten seconds when nobody uses it ([a switch right after a start](restore-links.md#a-switch-right-after-a-start)). An open dial holds up saved links and assistants, so it does not open at a start that nobody is looking at:

- a start with `--quiet`,
- a start as a login item,
- a start where macOS shows its request for window control, or where Reprise has put a question of its own.

A login start is recognised by the event that opens the app. macOS notes there that it opens the app as a login item: the parameter `keyAEPropData` of the `kAEOpenApplication` event holds `keyAELaunchedAsLogInItem`, which `AERegistry.h` in the macOS SDK describes as "application was launched as a login item and probably shouldn't open up untitled documents". The event is at hand only while `applicationDidFinishLaunching` runs, so it is read there, once (`StartKind` in `Launch.swift`). The library LaunchAtLogin-Modern, which registers with `SMAppService.mainApp` as Reprise does, reads the same parameter in the same place. No page from Apple was found that says the note is made for an app registered with `SMAppService`, and it has not been seen in a real login here, since a test may not log out. If macOS does not set it, a login start behaves as before and the dial closes by itself after ten seconds.

Opening Reprise once more, or starting a second copy, shows the dial also after a quiet start. Since nobody pressed a key for it, and macOS can send the same event by itself, that dial has the same ten seconds. When a question or a dialog of Reprise's own waits for an answer, it comes forward instead ([finding a question again](#finding-a-question-of-the-start-again)).

## Quitting

Every quit shows the windows once with `Desktop.releaseForQuit`, writes the quit note and lets go.

AppKit's own handler for the quit event refuses the event while a modal session runs, and does not ask the delegate. Reprise therefore installs its own handler for the quit event. The handler reads the reason that macOS puts in the event and calls `NSApp.terminate`.

| Request | A dialog of Reprise's own is open | Windows could not all be shown |
| --- | --- | --- |
| Menu row Avsluta Reprise | cannot be chosen then | asks "Alla fönster kunde inte visas" |
| Quit event from another program | the dialog is abandoned, Reprise quits | asks, unless a dialog was abandoned |
| Logout, restart, shutdown | the dialog is abandoned, Reprise quits | no question |
| SIGTERM, SIGINT, SIGHUP | the dialog is abandoned, Reprise quits | no question |

An abandoned dialog counts as cancelled. Reprise quits from inside the modal session, so no code after the dialog runs and nothing in it is approved. Its windows are taken off the screen before the other apps' windows come back.

Logout, restart and shutdown are recognised by the reason in the quit event, and for five minutes after macOS has announced that the session is ending. A logout that arrives while the question about remaining windows is open ends the question, and the quit that asked finishes.

The signals are received on a background queue and handed to the main run loop in its common modes. The main dispatch queue is not served while a dialog that a menu command opened is up, so a handler on that queue would not run then. SIGKILL cannot be handled. The session marker covers it.

## The session marker and the offer at the next start

A run writes `session.json` when it has opened its list, and removes it when it quits with every window shown, or when the user chose "Avsluta ändå". A quit that leaves windows hidden with nobody to ask rewrites the marker with the word `unfinished`.

At the next start a marker from a process that is gone means that the last run did not end in order. If the marker was written in the same login, the start then asks, before it opens the list and also when started with `--quiet`:

- Title "Reprise avslutades oväntat", or "Reprise avslutades innan alla fönster hade visats" for an `unfinished` marker.
- "Visa alla fönster" shows every hidden ordinary app and takes every minimized window of those apps out of the Dock.
- "Låt dem vara" does nothing.

Reprise does not record on disk which windows it has hidden during a run. It therefore cannot tell them from apps the user hid and windows the user minimized, and the dialog says so.

The reveal is bounded. Showing an app is a request that returns at once. Each question to an app about its windows has a limit of 0.4 seconds, an app that does not answer or refuses is left as it is, and no question is put after 8 seconds. Without window control only hidden apps are shown, and the dialog says that minimized windows stay in the Dock. A short notice in the menu bar afterwards counts what was done.

The marker is removed when the user has answered and the reveal is done. If Reprise is quit before the answer, or the reveal is cut off, the next start asks again. The dial does not open at a start that has asked a question.

### Finding a question of the start again

A question at start used to run as a modal alert before the menu bar item existed. If another window covered it, nothing on the screen said that Reprise was running, and opening Reprise again did nothing. Now the menu bar item is made first, and both questions of a start can be reached from it and by opening Reprise once more.

The question about the last run is a window of its own (`StartQuestion`) and no modal session. The start waits for the answer and the app keeps answering meanwhile.

- Until the answer Reprise has read only the marker. It opens no list, takes no quit note, registers no shortcut, hides nothing and writes nothing. `LastRunTests.theStartWaitsForTheAnswerAndChangesNothingMeanwhile` compares the data folder byte for byte before and after.
- The menu bar item has two rows meanwhile: "Visa frågan som väntar på svar" and "Avsluta Reprise". Its help text says "Reprise väntar på svar på en fråga".
- Opening Reprise once more, or starting a second copy, brings the question in front of other windows on the Space in view. No dial is shown.
- The window has no close button and stays above other windows, as the alert did. Return chooses "Visa alla fönster" and Escape chooses "Låt dem vara".
- A quit while the question waits ends Reprise at once. Nothing was hidden by this run, the marker stays, and the next start asks again.

The dialog about a list that cannot be opened is still a modal alert, since its steps follow each other. The menu bar item is in place before it, with the same two rows. The first row brings the dialog forward, and so does opening Reprise once more. Two things were measured on macOS 27.4 with a scratch app, to know that this works during a modal session:

- AppKit's own handler of the event that opening an app once more sends does not ask the delegate while a modal session runs: 0 of 2 events arrived, and they were not delivered afterwards either. A handler of the app's own for the same event got 2 of 2. Reprise therefore installs its own handler for that event, beside the one for the quit event. The notification from a second copy that gave way arrived during the modal session without it, 2 of 2.
- The window of a menu bar item answers `worksWhenModal` with true, but AppKit sends the action of a menu row during a modal session only to a target that answers the same: 0 actions without it, 1 with it. The two rows have such a target (`StartMenu`).

Both were measured through the programming interface and with `open`, not with a click. Whether a click on the menu bar item opens its menu while the dialog is up has to be tried by hand.

### A marker from an earlier login

A logout, a restart or a shutdown can leave the marker without anything having gone wrong for the user: the apps end at the same time, so a window may not come back before its app is gone, and macOS ends a process that takes too long. At the next login every app has been started anew. Nothing that the old run hid is still hidden by it, and "Visa alla fönster" would only take out of the Dock what macOS itself restored there. A start that finds a marker from an earlier login therefore removes it and asks nothing.

The marker says which login it was written in, with two identifiers that macOS makes:

- `kern.bootsessionuuid`, which the kernel makes anew every time the Mac starts.
- The number of the audit session, read with `getaudit_addr`. launchd creates an audit session when the user logs in at the screen and identifies the login by it (`launchctl(1)`, under `login/<asid>`). The numbers begin anew when the Mac starts, so the first identifier is needed too.

Neither is a time, so a clock that is set while Reprise runs changes nothing. A start time compared with `kern.boottime` was not chosen for that reason: the kernel moves the boot time by the same amount when the clock is set (`clock_set_calendar_microtime` in XNU), and a run that started before a correction forwards would then look older than the start of the Mac.

Measured on macOS 27.4 with a small program: `getaudit_addr` and `SessionGetInfo` gave the same number as `launchctl print gui/<uid>` shows for the login. All 84 running app programs of the user had that number, among them Finder, the Dock, Terminal with its shells and the installed Reprise. The processes with another number were 168 XPC services, 2 app extensions and the 49 processes of the user's background domain. Not measured: that a logout followed by a login without a restart gives a new number. That rests on `launchctl(1)`, since a test here may not log out.

Only a marker that is known to come from another login is treated this way. One that cannot be read, one from an earlier build that does not say which login it was written in, and one read by a start that cannot tell its own login all lead to the question, as before. A marker whose process is still running stops the start whichever login it belongs to.

Limit. A copy whose program file is run directly from a remote shell has the audit session of that shell. If it ends out of order, a start from the screen takes its marker to be from an earlier login and does not ask. An app that is opened in the ordinary way always runs in the login's session.

## When the list cannot be opened

The start opens the list first and takes the quit note only when that has worked, so a failed start leaves the note for the next one. The note still expires 300 seconds after it was written.

When `Desktop(directory:)` throws, `ProjectStore.startProblem()` looks at the folder again and names the first thing that is wrong. It changes nothing: it reads the content only when no journal is waiting. The dialog "Listan över arbetsytor kunde inte öppnas" then has one text for each cause.

| Cause | Meaning | Start over offered |
| --- | --- | --- |
| `busy` | another process holds the folder lock | no |
| `folder` | the folder or one above it is missing, a link, or not private | no |
| `sidecar` | `-wal`, `-shm` or another file named `reprise.sqlite-…` | yes |
| `journal` | a rollback journal that cannot be used, or one without its database | yes |
| `database` | not an ordinary private file, empty or too large | yes |
| `content` | not SQLite, another program's database, or rows that do not hold together | yes |
| `newer` | written by a later version | yes |
| `legacy` | no database, and `projects.json` could not be read | yes |
| `unknown` | nothing is seen to be wrong now | no, another try instead |

The buttons are "Visa mappen", "Börja om med ny lista" and "Avsluta". "Visa mappen" opens the folder in Finder and the dialog comes back. Reprise does not try again by itself after that. Quit, correct the files and start Reprise again.

`unknown` means that the list may be whole: the start was refused, and a moment later nothing is wrong, as when another copy held the folder while it started. Moving such a list aside would replace a list that works with an empty one. The dialog therefore offers "Försök igen" there, as its first button, and not "Börja om med ny lista". "Försök igen" opens the list again, and the dialog comes back if that fails.

"Börja om med ny lista" asks once more. The move then looks at the folder again under the lock that a start takes, since the dialog can have been open for a long time. If nothing is wrong any more, nothing is moved, the dialog "Listan över arbetsytor flyttades inte" says so, and the start is tried again with the list as it is. Otherwise it creates the folder `Undanlagd lista <date> <time>` inside the data folder and moves into it `projects.json`, `reprise.sqlite`, every file named `reprise.sqlite-…` and the folder `Durable` with the saved links, which point into the old list. Nothing is deleted or overwritten. The start is then tried again and creates a new list with the default workspaces. Other files in the data folder stay where they are.

The order of the moves is deliberate. The earlier list goes first, since a start that found only that one would bring it back. The database goes before its journal, so a move that is cut short leaves a journal without a database, which the next start refuses, and never a database that looks whole without the journal that repairs it.

To put the old list back, quit Reprise, move the new `reprise.sqlite` and `Durable` away, and move the content of the `Undanlagd lista` folder back into the data folder. Keep a database and its journal together.

## A journal that SQLite never synced

SQLite writes the first header of a rollback journal with a zeroed magic number and record count. It fills them in when the journal records are on disk, and writes to the database only after that. A save that is cut off in between leaves a journal that SQLite does not consider hot: SQLite reads the database as it is and leaves the journal file. After a power loss the file can also be shorter, or empty.

The store used to refuse such a journal, both because of the zeroed header and because of a 512 byte minimum, so one interrupted save blocked every later start. This was confirmed with the system library 3.54.0 in `ProjectStoreTests.startupSettlesAJournalThatWasNeverSynced` and against the SQLite documentation: the file format page lists a header overwritten with zeros as one of the three ways a journal becomes invalid, and the atomic commit page requires a hot journal to have a header that is well formed and not zeroed.

Startup now accepts a journal that is empty or whose first twelve bytes are zero, when it is an ordinary private file with one link and within the size limit. It reads the list and then has SQLite remove the file by entering and leaving persistent journal mode, which writes nothing to the database. The check afterwards still refuses a start if any journal remains. A journal that begins with anything else is validated in full as before, and `reload` and `save` still refuse every journal.

Not covered: a power loss while SQLite writes the header itself can leave a header that is neither zeroed nor valid. That journal is still refused, and the start dialog names the journal as the cause.

## Checked by tests and checked in the running app

The tests use temporary folders, invented process numbers and replaced dialogs. They show no dialog, send no signal and never open the user's data folder. A delegate made for a test gets a folder that does not exist unless it is given one.

- `QuitRequestTests`: quit with a dialog open, logout and signals without a question, a logout during the question.
- `SingleInstanceTests`: the decision, the arguments that are not sessions, which processes count. The later looks are in `LastRunTests` and `StartFailureTests`, with the answer of the kernel replaced: a delegate made for a test is alone unless the test says otherwise, so no test measures itself against the processes that happen to run.
- `StartKindTests`: the event of a login start, the quiet start, when the dial opens by itself, what opening Reprise once more leads to. The events are made in the test and sent to nobody.
- `LastRunTests`: the marker, a marker from an earlier login, the bounded reveal, the texts, the start after a crash, a start that waits for its answer, a quit while it waits, a copy that started first or that works by the time of the answer, the window of the question and the menu beside it, the marker at quit. The window is made and never shown.
- `StartFailureTests`: the note survives a failed start, the dialog flow, another try, starting over, a list that reads by the time of the move, a copy that started first is seen before the note is taken or before the user is asked, the texts.
- `ProjectStoreTests`: each cause, starting over, a list in order that is not moved, the journal that was never synced.

These need the installed app and cannot be tested here:

1. Quit from another program while the settings panel is open.
2. Log out while a dialog is open, and while the question about remaining windows is open.
3. `kill -TERM` while windows are hidden, and while a dialog opened from the menu is up.
4. Force quit while windows are hidden, then start: the question, both buttons, also with `--quiet`. While the question is open: the menu bar item is there, its first row and opening Reprise once more both bring the question forward from behind another window, and no dial opens. Quit from the second row and start again: the question comes back.
5. Start a second copy with `open -n`: it exits, the first shows its dial, and the dial closes after ten seconds when it is left alone.
6. A file named `reprise.sqlite-wal` in a copy of the data folder: the dialog, each button. While the dialog is open: the menu bar item opens its menu, and its first row and opening Reprise once more bring the dialog forward.
7. Turn on **Starta Reprise vid inloggning**, log out and log in: Reprise is in the menu bar and no dial opens. Open Reprise from Finder afterwards: the dial opens.
8. Start two copies in the same moment, several times: exactly one keeps running each time, and windows that the last run had hidden are linked again once.
