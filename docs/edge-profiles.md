# Existing Edge profile references

A workspace can refer to an ordinary Edge profile that the user already has. This is separate from the isolated project profile opened by `ProjectBrowser`, which is unchanged.

## Behaviour

- **Välj bland profiler på datorn…** lists existing profile directories once each time it is chosen. The user picks one and, if it is not already saved, gives it a local label. See [Profile picker](#profile-picker).
- **Lägg till profil…** is the manual fallback. The user enters a local label and the exact directory name, `Default` or `Profile N` (1 to 9999). The name is not checked against the disk when saved. Before each launch, Reprise checks only that the directory exists. A wrong name can still open another existing profile.
- **Profiler per arbetsyta** lists every current workspace with its saved profile label, or **Ingen profil**. The rows are read-only.
- Several workspaces can use one saved profile. They then share logins, cookies, history and extensions. This is not isolation.
- **Öppna nytt Edge-fönster** requests a new window each time it is chosen.
- **Öppna vid byte hit om Edge är stängt** is off by default and set per workspace. Choosing a different profile turns it off again. If Edge is linked to the workspace, the saved link opens it instead. The choice acts only after a user-initiated switch, and only when no process with Edge's bundle identifier is running. An isolated project window counts as running Edge.
- **Öppna vid byte hit även om Edge är igång** is a separate choice, also off by default and turned off by a different profile. See [Opening while Edge is running](#opening-while-edge-is-running).
- A saved profile can belong to several workspaces, one or none. Edge windows are linked and saved like those of other apps. See [Saved links](#saved-links).
- After checking the actual profile in Edge, use **Bekräfta Edge-profil för fönster** to associate the focused window with the workspace. The confirmation is local to this session. It records the user’s choice and cannot prove which account Edge is using. Edge's own startup settings decide whether it restores earlier tabs or windows.

## Saved links

An ordinary Edge window is [linked](restore-links.md) when the user brings it forward, places it in a zone or uses Hyper + W, and the link is saved per workspace with its zone. No profile has to be chosen. There is no separate consent. Before each link, Reprise checks the locks of the projects' own Edge profiles in its own folder, and refuses a window that may belong to one of them. Those windows are never saved this way.

Reprise cannot see which profile a window uses. One window therefore gets several saved workspaces by itself only if they have the same choice under **Befintlig Edge-profil**, where no choice counts as one:

| Chosen profiles | The only Edge window |
| --- | --- |
| None, in any workspace | Gets every saved workspace, like any other app |
| The same in some workspaces | Linked in one of them, it gets the others with that choice |
| Different, after a restart of Reprise | Is not linked until the user brings it forward |

When a switch [opens Edge](resume-apps.md), it uses the workspace's chosen profile, with a new window. If that profile cannot be confirmed, or macOS has not yet been asked about the folder, nothing opens and a notice says why. Without a chosen profile, Edge opens as usual and Edge decides which profile to show. A notice says so once until Reprise restarts. A project's own Edge does not count as Edge being open, also when it has been running since before Reprise restarted. The lock in the project's profile identifies it. If the lock cannot be read with certainty, that Edge counts as the ordinary one, and nothing is opened or restored.

Limits:

- The saved link names Edge, not a profile. If Edge restarts with only a window in another profile, that window can be linked in its place. Unlink it with Hyper + W.
- With two profiles open, each window is linked where it is brought forward. Unlinking the last linked Edge window in a workspace keeps Edge from being linked there automatically, whatever the profile.
- Two Edge windows in one workspace share one saved zone. The latest placement counts.
- Whether accessibility gives a dependable profile name has not been investigated. No title is read for this.

## Opening while Edge is running

This choice covers the case where Edge is already open with another profile that is not linked to anything. After a switch the user started, Reprise requests a window in the workspace's profile, whether or not Edge is running, unless one of these applies:

- The workspace already has a linked Edge window. Shared windows and the isolated project window count, and so does a window that cannot be read at the moment.
- A window has already been requested for this workspace while the same Edge process was running. Requests from **Öppna nytt Edge-fönster**, and launches that could not be confirmed, count too. Closing the window does not lead to another request until Edge restarts.
- Edge has been running since before Reprise started. A window may already exist that Reprise could not link again. Reprise shows one notice per workspace and opens nothing until that Edge has quit.

Processes that Reprise started for isolated project profiles are not counted as Edge in the last two rules. One left over from an earlier Reprise run cannot be recognized and is treated as ordinary Edge.

Reprise cannot see which profile an unlinked window uses, and never infers it from a title. A duplicate window is therefore possible, and the prompt says so. Each workspace that shares a profile can get its own window. The new window comes forward by itself, and that does not link it. Bring it forward again after using another app, or after 10 seconds, or use Hyper + W.

## Profile picker

`ProfilePicker` reads entry names directly under `~/Library/Application Support/Microsoft Edge`, only after the user chooses the menu item. Building the menu, starting Reprise and switching workspaces never scan. It does not open files or list the contents of any profile directory, so it cannot show Edge's own profile names or accounts.

Only directories owned by the current user and named exactly `Default` or `Profile N` are listed. Symlinked profiles are skipped, and a symlink anywhere in the root path stops the scan. More than 4096 entries or 128 matching directories is an error, not a shortened list. Scan results are not stored.

macOS can refuse the scan because the folder belongs to another app. This happened in the installed app on 28 December 2026, while the same scan worked from a terminal. The check before a launch opens the chosen directory and may be refused in the same way. In that case Edge is not started. See [Folder access](#folder-access).

Each row shows the directory name, any label saved in Reprise and how many current workspaces use it. Nothing is preselected. Choosing a saved profile reuses its reference. The directory is checked again just before saving.

To identify a directory, the user opens Edge in the intended profile, enters `edge://version` in the address bar and reads the last component of the profile path. The dialog explains this in Swedish.

## Folder access

Apple documents no way to request access to another app's data in advance, and no usage text for it. macOS asks by itself at the first real access. Reprise therefore makes that access only right after the user has chosen something that needs it: **Välj bland profiler på datorn…**, **Öppna nytt Edge-fönster** or turning on one of the two opening choices. One dialog explains it first. Cancelling reads nothing. The explanation is shown once and remembered in the app's preferences.

An automatic opening at a switch never makes the first access. Reprise says once per launch what to choose instead. This also applies to choices turned on in an earlier version.

If macOS refuses, nothing is opened or saved. A dialog offers **Öppna inställningar**, which opens **Integritet och säkerhet > Filer och mappar**. At an automatic opening only a notice is shown. The menu row **macOS hindrar läsning av Edges mapp…** opens the same dialog until an access succeeds. Reprise never retries by another route and does not need **Full skivtillgång**.

The settings page was identified from system files on macOS 27.4 and has not been opened from Reprise. If macOS forgets an earlier answer, for example after a build with another signature, it may ask again without the explanation.

## Launch boundary

`ProfileLauncher` checks the fixed `/Applications` bundle against the same signing requirement as `ProjectBrowser`. The only arguments are `--profile-directory=<validated name>` and `--new-window`. Workspace scope is checked again after verification, together with Edge's absence or, for the second choice, the rules above. An unrelated Edge launch in the short interval between that check and the LaunchServices handoff cannot be excluded.

As the last step before the handoff, the live launcher requires the exact named directory under `~/Library/Application Support/Microsoft Edge`. It opens a descriptor to that directory and compares its stored name, including case. This launch check does not list profiles or read files. A missing directory, a non-directory, a symlink anywhere in the path, or any access error stops the launch. This means a home folder reached through a symlink is unsupported.

The check shows existence only, not that Edge still has the profile registered, that it is intact, or that it is the intended one. An empty or leftover directory passes, and Edge may then set up a new profile in it. A directory removed between the check and Edge's startup cannot be excluded.

A successful request is not proof that Edge opened the intended profile or window. Failed launches are never retried automatically.

## Storage

References are stored in `Reprise/ProfileLinks/profiles.sqlite` under Application Support, keyed by workspace UUID. The directory has mode 0700 and the file 0600. It contains labels, directory names, workspace UUIDs and the two opening choices, with no credentials or browser data. Reads create nothing. A file from an earlier version loads unchanged. The format changes to version 2 only while a workspace uses **Öppna vid byte hit även om Edge är igång**. Earlier builds cannot read version 2. Invalid content is rejected and left in place. Writes fail if the stored value changed after the menu was built.

Removing a workspace leaves its unused reference in this file. Forgetting the saved profile removes all its references.

## Integration

- Call `addProfileMenu(to:)` while building the status menu.
- Call `reopenProfileIfNeeded()` after a successful user-initiated switch, not at startup or after programmatic changes.
- Create the controller during startup. It records which Edge processes were already running.
- Tests that reach either hook must first assign `AppDelegate.profileController` with a temporary store and synthetic launcher. The default controller uses the real Application Support directory.

## Live checks still required

Use a disposable profile to check the picker dialog with keyboard and VoiceOver, saving and reusing a picked profile in two workspaces, a cold start, a refused launch for an unused profile number without a new directory appearing, an explicit window while ordinary Edge is running, an explicit window while only an isolated project Edge is running, rapid workspace switching, and the second choice with another unlinked profile open, after closing the linked window and after restarting Reprise while Edge runs.
