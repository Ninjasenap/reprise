# Opening linked apps

When the user switches to a workspace, Reprise opens the apps that are [linked](restore-links.md) there but not running, and puts each one's main window in its saved zone. **Öppna kopplade appar vid byte** in the status menu is on by default. The user's switch is the request, so there is no approval per app. This replaces the earlier menu **Arbetsytans appar** and its separate list.

To stop one app from opening in a workspace, unlink it there with Hyper + W, or use **Glöm** under **Sparade fönsterkopplingar**.

## When apps are opened

- Only after a switch that the user starts. Never when Reprise starts, and never after a reviewed or assistant switch.
- After 0.6 seconds in the workspace, so that passing through it opens nothing.
- Once per visit. An app that the user quits stays closed until the next visit.
- One at a time. The next app opens while the previous one is still showing its windows.
- Every app that can have a saved link qualifies, Apple's included. Edge, background apps and apps outside the application folders do not.

Reprise verifies the full signature of the only installed copy against the saved identity. It checks that the files are unchanged immediately before the request, and verifies the running process afterwards. A failure is reported once per app until Reprise restarts.

The app is opened without documents, arguments or activation. It may still restore windows, use the network or take focus by itself.

## Linking and placing

Reprise links the new windows only when all of these hold:

- No copy of the app was running immediately before the request, and the returned process started during it. It remains the only running copy.
- The app is still linked to the workspace, and the user is still there.
- At least one standard, visible window is open, and the same windows are seen in three consecutive looks, about 0.8 seconds in total. Dialogs, full screen and minimized windows do not count. Reprise waits up to 30 seconds for this.
- None of the app's windows has been linked meanwhile.
- No Reprise dialog is open and no mouse button is pressed. Reprise waits for both.

The app's main window gets all of its saved workspaces and zones. Any other windows belong to this workspace until Reprise quits. The main window is then moved to the zone. If the app applies its own saved position afterwards, Reprise places it up to two more times, but never after a click. This does not raise, activate or reveal anything, and does not replace **Ångra placering**.

Typing, clicks and drags in other apps do not stop this. If the user leaves the workspace first, the app stays open and nothing is linked by this request. The ordinary [restore](restore-links.md#after-a-restart) then applies.

## Limits

- Reprise does not give focus to an app that it opens, even if the workspace is otherwise empty. Its window can be behind the front window if they overlap.
- If the user leaves while an app is starting, its window can appear on the next workspace. It is hidden at the following switch.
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
4. Quit it during the visit. It must stay closed until the next visit.
5. Restart Reprise in the workspace. Nothing may open.
6. Unlink the app with Hyper + W, quit it, and return. It must stay closed.
