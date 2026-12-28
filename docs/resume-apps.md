# Workspace apps

**Arbetsytans appar** in the status menu lets a workspace open selected signed apps after a switch. The confirmation covers both opening the app and linking its sole new window. There is no separate setting. Choosing **Glöm** withdraws both. So does explicitly unlinking the app's window in that workspace with Hyper + W or the menu. Closing the window or app does not. A [saved window link](restore-links.md) is separate and never authorizes opening an app. Edge, Apple apps and background apps are excluded.

## Automatic linking

Reprise links a window only when all of these hold:

- No copy of the app was running immediately before the request. The returned process has a launch date between the request and its completion, passes the saved signature check and remains the only running copy.
- Accessibility access is available, and no Reprise dialog or resource opening is in progress.
- The workspace visit, catalogue revision, display configuration, manual window actions and drag counter are unchanged since just before the request. While drag monitoring is on, any mouse drag in any app advances that counter, including selecting text.
- The app exposes exactly one accessibility window. It is a standard window, visible, neither minimized nor full screen, and the window server shows no unexplained surface for the process.
- The same window passes three consecutive looks, about 0.8 seconds in total, and one final check.
- No window of that app is already linked to any workspace.

Seeing two windows ends the attempt, even if one closes later. Other inconclusive results are retried up to 25 times, 0.4 seconds apart, with a 12-second limit. The limit is checked between looks, so one slow accessibility read can exceed it slightly. Apps are handled one at a time.

If any condition fails, the app stays open, nothing is linked and the notice asks the user to link the window. An app that was already running is never linked.

Linking does not raise, activate, reveal, move or resize the window. For that reason it uses the recovery commit in `Desktop` and not `bindProjectWindow`, which takes focus. Reprise does not observe keyboard input for this feature. Typing and completed clicks without a drag do not stop linking by themselves.

## Limits

- If something else starts the same app in the brief interval after the absence check, LaunchServices may return that process. It still has to pass every check above.
- Apps with splash windows, several restored windows or additional off-screen surfaces may need manual linking.
- A change to the system clock during launch can prevent linking.

## Manual check

Use a disposable signed app in `/Applications`. Check a cold start with one window, a start that restores two windows, an app that is already running, a switch away during launch and revoked accessibility access. Only the first may link. Confirm that typing in another app keeps its focus throughout.
