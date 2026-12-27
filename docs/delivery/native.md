# Native prototype · 0.1.0

## What works together

The SwiftPM product `Reprise` is an accessory app. Its status menu manages up to twelve workspaces. Krans displays up to eight projects or two pages of six for a larger catalogue. An outlined sector previews its name. Keeping the pointer still for 420 ms displays Kompass alongside it, showing app names and the preferred layout. A check mark marks the active workspace. The preview contains no document titles or web addresses.

| Command | Action |
| --- | --- |
| Hold Hyper + D | Point and release D. The hub, an unchanged pointer or Escape cancels. |
| Hyper + K | Open Krans, then use arrows, Return or a click. |
| Hyper + W | Link or unlink the focused standard window. Unlink it in its own workspace before moving it. |
| Shift while moving a window | Drop in a numbered zone. Releasing Shift first cancels. |
| Hyper + 2 or 3 | Arrange linked windows on this display in halves or 30/40/30. During a verified drag, keep that layout active until release. |
| Hyper + 1 | Place the focused window in the middle zone or the first half. |
| Hyper + Z | Undo the last successful placement in the current workspace, skipping windows moved since. |
| Hyper + E | Preview a local command such as “Ta fram fönster för att jag ska kunna jobba med projekt Studio” or “Studio halvor”. Confirm to switch. |

Hyper means Control, Option, Shift and Command together. Physical key locations follow the ANSI layout. Alfred's Hyper + V is untouched. Check the help menu for conflicting registrations. All sample workspaces start empty. Choosing a layout updates the preferred drop zones. An explicit one-off arrangement leaves the preferred layout alone.

## Local build

Use a Swift 6.2 or newer toolchain on macOS with the macOS SDK. Run these commands from the repository root. An Xcode installation can be selected by setting `DEVELOPER_DIR` just for these commands.

```sh
swift test
Scripts/build-app.sh
artifacts/Reprise.app/Contents/MacOS/Reprise --check-dial
artifacts/Reprise.app/Contents/MacOS/Reprise --check-shortcuts
open artifacts/Reprise.app
```

The build script verifies an ad hoc local signature. The app is neither notarized nor distributed by a signing service. Put a single copy at a stable path before authorizing it. A rebuild may require fresh authorization. Close other copies before running the shortcut check. The dial check uses invented data and writes a rendering to `artifacts/krans.png`. Regenerate the icon with `swift Scripts/make-icon.swift`.

## Permissions and limits

- macOS Accessibility is needed for other apps' windows. This grants broad access. Permission is optional for the dial and catalogue. Reprise never changes a system permission. Open the menu again after granting access. The drag monitor observes mouse and modifier events, checks Escape during a candidate drag and retains no input history.
- Only linked windows participate in project switching. The current implementation minimizes windows to the Dock and restores only windows marked as minimized by Reprise. A manually minimized window stays minimized. Two changes by another app between reads may be indistinguishable. A failed operation attempts rollback. Use the menu's release command or the Dock if needed.
- Names, stable IDs, icons, preferred layouts and active project are saved at `~/Library/Application Support/Reprise/projects.json`. Live handles and undo records exist only in memory. Quit releases managed windows. After a crash, use the Dock and relink manually. The app never reattaches by title.
- The explicit Edge menu action requests a fresh blank window in a project-specific browser directory under `~/Library/Application Support/Reprise/Browser/<UUID>/`. This is persistent browser data. Removing the project never deletes that directory. The action requires a verified Edge installation, a dedicated data directory and a matching new app instance. It refuses to attach to a running profile by guesswork. The separate disposable Edge probe tests window and storage behaviour, not this menu flow.
- Project switching does not provide account isolation, redirect Dock launches, take ownership of other Spaces or intercept system app switching. It does not automate Word's save prompts or choose a ChatGPT conversation. Existing documents and chats may be linked as ordinary windows if their apps support the required operations.
- Local command matching is deterministic. The code exercises agent authorization and learning separately with synthetic inputs. No remote AI connection or general command execution is enabled.

## Build record · 2026-12-28

A clean archive built on Apple silicon with Swift 6.4 and macOS 27.4. With the optional installation check enabled, all 69 tests passed across the core (66) and probe (3) suites. The packaged binary passed the synthetic dial check. All eight global shortcut pairs registered and were released in the shortcut check. Registration does not prove routing on an external keyboard. Cross-app control, Shift drag and the persistent browser command require further live testing.

## Reproduction checks

See [phase 0](phase-zero.md) for the disposable Edge and AppKit experiments. The optional `--check-windows` mode uses only a child process running this same executable. It refuses to run without Accessibility permission. It never falls back to the user's front window.
