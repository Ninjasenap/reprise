# A workspace's own session of an app

Status, 30 December 2026: investigated, not built beyond Edge. This document records what is possible on macOS, what is not, and the design to follow if it is built.

A session here means a second running copy of an app with its own data, so that a workspace has its own sign-ins, history and settings in that app. Switching macOS user is out of scope.

## Result

It works only for apps that take a data folder on their command line. On the development Mac that is Microsoft Edge, which Reprise already supports as [the project's own Edge window](edge-profiles.md#the-projects-own-edge-window), and Visual Studio Code. It cannot be done safely for sandboxed apps, Apple's apps and ordinary native apps, which are most installed apps.

The facts below were measured in one investigation on macOS 27.4 with throwaway data folders, or read in the vendors' sources and documentation. They were not repeated afterwards. Each is marked.

## Why most apps cannot

| Kind of app | What a second copy shares with the first | Verdict |
|---|---|---|
| Sandboxed apps, from the Mac App Store or not, and Apple's apps such as Mail, Notes, Calendar, Messages and Safari | Everything. macOS gives one container per bundle identifier and user, tied to the signature. A caller cannot move it. (Read in Apple's documentation.) | Refuse. For Safari, use Safari's own profiles: each profile has its own windows, and they are linked like any windows. |
| Native apps without a sandbox | Preferences, keychain items, privacy grants, iCloud and licence state. A redirected home folder moved only files that the app places by home path: the preferences still landed in the real folder and the keychain was still the login keychain. (Measured with a probe app.) | Refuse. The state would be half separated. |
| A copy of the bundle with a new identifier | Nothing of the vendor's, but the copy has a broken signature and notarization, its updates are refused, and Reprise's own rules refuse ad hoc signed apps. | Do not build. |
| Web apps installed from Edge | Everything in the Edge data folder that they were installed from. The shim names that folder. (Read in the shims.) | Refuse. They stay with the ordinary Edge. |

## What works

Chromium browsers and some Electron apps accept `--user-data-dir`. A copy started as a new instance with its own folder has its own sign-ins, cookies, history, extensions, settings and cache. (Measured for Edge and Visual Studio Code. Visual Studio Code also takes `--extensions-dir`.)

Still shared, also for these: the keychain item that protects stored secrets, the preferences domain, privacy grants, the default app registration, notifications, the updater, and the identity in the Dock and in Command + Tab, where both copies show the same icon and name. A session is therefore separate data, not a guarantee about accounts.

An Electron app that sets its own data path ignores the flag. Then the second copy either hands its request to the first and exits, or two copies write the same data. Each app therefore needs its own probe before it is supported. (Read in Electron's source. Six of nine Electron apps examined take the single instance lock, and three set their own path.)

## Limits that no design removes

- **Opens from outside go to the oldest copy.** A file opened from Finder, a click in the Dock and a link from another app go to the instance that has run longest, also when a newer one was used last. (Measured for file opens and reopen with a probe app. Not measured for web links.) A session that outlives the ordinary app receives everything until it quits. Reprise can say which copy that is, but cannot steer it.
- **Size.** A new Edge data folder was 376 MB after a minute, and one for Visual Studio Code 31 MB. (Measured.)
- **Updates.** A session keeps running the old version after the app is updated on disk, and must be restarted before Reprise sends anything to it.
- **Policy.** An organization's `UserDataDir` policy for Edge or Chrome overrides the flag. (Read in Chromium's documentation.)

## Design, if it is built

A table of recipes, one per supported app, instead of a rule per kind of app. A recipe holds the bundle identifier, the signing team, the arguments, how to read the app's lock file and whether a second launch hands a request over to a running session. An app gets a recipe only after a probe has passed for it. The first two would be Edge and Visual Studio Code.

What is already general in the Edge feature: reserving a session, waiting for its window, the mark on a launched process, the gate for taking a session back, and the rule that a session's windows belong to their workspace and cannot be linked elsewhere, shared, pinned or saved.

What is specific to Edge today and would move into the recipe: the bundle, the executable and the signature requirement, the check for a forced data folder, the argument list, the reader of Chromium's `SingletonLock`, and the delivery of links.

Rules that would change:

1. The test "exactly one running copy" for an ordinary app counts only copies that are not sessions. Today the exception names Edge. It becomes "has a recipe".
2. Sessions are keyed by workspace and bundle identifier, not by workspace alone.
3. A running session is recognized by its lock file and by an exact match of the data folder argument of the process. Both name the process. (Measured: the arguments of every instance were readable, and both lock files name the process.) An environment tag is not reliable, since it cannot be read for Edge.
4. A lock file that names a process that no longer runs is stale. Reprise starts the app and lets it replace the lock, and never deletes it. Today any existing lock blocks the project's Edge, so by reading the code an unclean exit blocks it. (Not tested against Reprise.)
5. Sessions never enter the saved links. They get a small table of their own: workspace, bundle identifier, zone.
6. Reprise's own deliveries to a session use a second launch with the same data folder, which hands the request to the running session. (Measured for Edge and Visual Studio Code.) No Apple Events are needed for that.
7. A session starts only on an explicit command. Opening apps on arrival is unchanged.

Data lives in `Reprise/Sessions/<bundle identifier>/<workspace>`, and Edge keeps its present folder. Deleting is explicit, shows the size, is refused while a process holds the folder, and also removes the cache that Chromium keeps under `~/Library/Caches`. Removing a workspace keeps the data unless the user chooses to delete it.

The app is launched and verified as the project's Edge is today: the only installed copy, a Developer ID requirement with the recipe's team, and both the bundle and the running process verified.

## Size and risk

About 6 new and 11 changed source files, 1,100 to 1,500 lines of source and 800 to 1,000 lines of tests. (The investigation's estimate.) The risk is highest in the count of running copies, which every restore of an app with a recipe passes through, and in making the verified Edge launcher general.

The weakest point is the routing from outside. The second is the reach: on the development Mac, "an app" means two apps.
