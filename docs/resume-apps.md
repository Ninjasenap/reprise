# Opening linked apps

When the user switches to a workspace, Reprise opens the apps that are [linked](restore-links.md) there but not running, and puts each one's main window in its saved zone. **Öppna kopplade appar vid byte** under **Inställningar → Kopplingar** is on by default. The user's switch is the request, so there is no approval per app. This replaces the earlier menu **Arbetsytans appar** and its separate list.

To stop one app from opening in a workspace, unlink it there with Hyper + W, or use **Glöm…** under **Sparade fönsterkopplingar** in the same tab.

## When apps are opened

- Only after a switch that the user starts. Never when Reprise starts, and never after a reviewed or assistant switch.
- After 0.6 seconds in the workspace, so that passing through it opens nothing.
- Once per visit. An app that the user quits, or whose last window the user closes, stays that way until the next visit.
- One at a time. The next app opens while the previous one is still showing its windows.
- Every app that can have a [saved link](restore-links.md#what-is-saved) qualifies, except Finder. That includes Apple's apps, also Safari in its system folder, and locally signed apps such as web apps from Edge. Background apps and apps outside the application folders do not.
- Finder is never opened and never asked for a window. It runs in every session, and a request to open it makes a new window. Its saved link only links its windows again.

Reprise verifies the full signature of the saved installation bundle against the saved identity. A location-bound link never falls back to another installation sharing the same bundle identifier, and requests a new application instance when another copy is already running so LaunchServices does not route to a sibling. Only a legacy link without a saved location requires a single installed copy across the standard folders. Reprise checks that the files are unchanged immediately before the request, and verifies both signature and canonical running location afterwards. A failure is reported once per app until Reprise restarts.

A check that does not end within 60 seconds, the time in line included, is not a failure. Nothing was compared, so the app is neither confirmed nor refused. Reprise opens and links nothing from that check, reports nothing, and checks again at the next visit. The work of a check cannot be stopped, so Reprise does not start the same check again while the earlier one is still running. A check that hangs for good then holds one of the two places in line, and the other stays free for other apps. An app that was opened but could not be checked in time is left to the pass that [links running apps](restore-links.md), which checks it again.

For an app with a [local identity](restore-links.md#strict-and-local-identity), the saved identity pairs the bundle identifier with its canonical installation location (`~/Applications/...` or `/Applications/...`). Reprise verifies a validly signed build with that identifier at that exact location (never substituting another folder). The process that starts must be valid, carry the same identifier and run from the bundle that was verified.

The app is opened without documents or activation. It gets no arguments. It may still restore windows, use the network or take focus by itself.

## Apps that run without a window

A linked app can be running with no window here. After the same 0.6 seconds, Reprise counts its ordinary windows:

- None: after verifying the saved signature, it asks the app for one, as a click in the Dock does, and waits up to 6 seconds.
- Exactly one: after verifying the saved signature, it brings that window out and links it here.
- Several: it leaves them, since only the user can say which one is meant.

Choosing such an app in Krans does the same at once, and takes the app's main window if there are several, verifying the signature first. The link is confirmed only when a window is in view. If none comes, Reprise says so and claims no link.

## Linking and placing

Reprise links the new windows only when all of these hold:

- No copy of the app was running immediately before the request, and the returned process started during it. It remains the only running copy.
- The app is still linked to the workspace that it was opened for. The user may have moved on.
- At least one standard, visible window is open, and the same windows are seen in three consecutive looks, about 0.8 seconds in total. Dialogs, full screen and minimized windows do not count. Reprise waits up to 30 seconds for this.
- None of the app's windows has been linked meanwhile.
- No Reprise dialog is open and no mouse button is pressed. Reprise waits for both.

The app's main window gets all of its saved workspaces and zones. Any other windows belong to this workspace until Reprise quits. The main window is then moved to the zone. If the app applies its own saved position afterwards, Reprise places it up to two more times, but never after a click. This does not raise, activate or reveal anything, and does not replace **Ångra placering**.

Typing, clicks and drags in other apps do not stop this.

An opened app belongs to the workspace that it was opened for. If the user has moved on when its windows appear, they are linked to that workspace and hidden, unless they also belong to the active one. If the user is back by then, they are placed as usual. No further apps are opened for a workspace that the user has left. Quitting Reprise brings hidden windows back.

An app that Reprise has opened is not linked automatically because it comes forward by itself. That applies until the user has been in another app, or until 10 seconds after its windows were linked. Placing it in a zone or using Hyper + W always links it.

If nothing could be linked within the limit, the ordinary [restore](restore-links.md#after-a-restart) applies.

## Limits

- Reprise does not give focus to an app that it opens, even if the workspace is otherwise empty. Its window can be behind the front window if they overlap.
- If the user leaves while an app is starting, its window can be visible on the next workspace for about a second before it is hidden. The app can also take focus in that time. If its windows never settle within 30 seconds, they stay in view until the following switch.
- Which document the app shows is up to the app.
- If something else starts the same app in the brief interval after the absence check, the returned process still has to pass the signature check. It is not linked by this request.
- A window that opens after the others have settled is not linked. Bring it forward to link it.
- A change to the system clock during launch can prevent linking.

An approval list from an earlier version may remain in `Resume/resume.sqlite`. It is no longer read or changed.

## Manual check

Use disposable apps in `/Applications` that are linked to an empty workspace with a zone.

1. Quit one app and switch to the workspace. It must open and move to its zone. Type in another app meanwhile. Focus must stay there unless the opened app takes it.
2. Quit an app that restores two windows. Both must belong to the workspace, with the main one in the zone.
3. Quit the app and pass quickly through the workspace. It must stay closed.
4. Quit it, switch to the workspace and leave at once after it starts to open. Type on the next workspace. The window must disappear there, not be linked there, and be in its zone when you return.
5. Quit it during the visit. It must stay closed until the next visit.
6. Restart Reprise in the workspace. Nothing may open.
7. Close its last window but leave the app running. Krans must show it as an app without a window. Leave and return. A window must come.
8. Unlink the app with Hyper + W twice, quit it, and return. It must stay closed.
