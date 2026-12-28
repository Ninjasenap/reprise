# Native development build

## What works together

The SwiftPM product `Reprise` is an accessory app. Its status menu manages up to twelve workspaces. Krans displays up to eight projects or two pages of six for a larger catalogue. An outlined sector previews its name. Keeping the pointer still for 420 ms displays Kompass alongside it, showing app names and the preferred layout. A check mark marks the active workspace. The preview contains no document titles or web addresses.

| Command | Action |
| --- | --- |
| Hold Hyper + D | Point and release D. The hub, an unchanged pointer or Escape cancels. |
| Hyper + K | Open Krans, then use arrows, Return or a click. |
| Hyper + W | Link or unlink the focused standard window. Use **Flytta kopplat fönster till…** to send a linked window to a different project and stay here. Known dedicated Edge sessions cannot be moved. |
| Shift while moving a window | Drop in a numbered zone. Releasing Shift first cancels. |
| Hyper + 2 or 3 | Arrange linked windows on this display in halves or 30/40/30. During a verified drag, keep that layout active until release. |
| Hyper + 1 | Place the focused window in the middle zone or the first half. |
| Hyper + Z | Undo the last successful placement in the current workspace, skipping windows moved since. |
| Hyper + E | Preview a local command such as “Ta fram fönster för att jag ska kunna jobba med projekt Studio” or “Studio halvor”. Confirm to switch. |

Hyper means Control, Option, Shift and Command together. Physical key locations follow the ANSI layout. Alfred's Hyper + V is untouched. Check the help menu for conflicting registrations. All sample workspaces start empty. Choosing a layout updates the preferred drop zones. An explicit one-off arrangement leaves the preferred layout alone.

## Configure with an assistant

1. Choose **Konfigurera med AI** and **Kopiera underlag…**. Review the instructions and all project names, IDs and layouts before copying. The system clipboard can be shared across devices and saved by clipboard tools. Cancel if you want to keep any of those names private.
2. Paste into an assistant you trust. Add a request such as “Dela Studio i halvor och skapa en arbetsyta som heter Rita med tre lika breda zoner.” You can also prepare the JSON by hand offline.
3. Choose **Granska förslag…** and paste the JSON. Review the proposed additions, changes and removals. **Tillämpa** saves one batch. Closing the preview without approval leaves the database unchanged.
4. Use **Ångra AI-ändring…** to preview and restore the last batch before another edit, a different workspace selection or quitting. This is separate from Hyper + Z.

Run `swift run Reprise --configuration-schema` for the public catalogue of settings and operations. It contains no local values. Discovery has no apply capability. The app checks field membership against this same registry.

Proposal format 1 accepts creation, renaming, preferred layout and removal. Its limits are 16 KiB, 24 operations and 12 projects. Changing a preferred layout does not move live windows. Switch away and detach any linked windows before requesting removal. Project names are data. The proposal cannot open files, change permissions, run commands or make network requests. Direct model access, learning and comprehensive settings discovery remain future work.

## Local build

Use a Swift 6.2 or newer toolchain on macOS with the macOS SDK. Run these commands from the repository root. An Xcode installation can be selected by setting `DEVELOPER_DIR` just for these commands.

```sh
Scripts/check-source.sh
swift run -c debug Reprise --check-dial
swift run -c debug Reprise --check-shortcuts
open artifacts/Reprise.app
```

The build script verifies an ad hoc local signature. The app is neither notarized nor distributed by a signing service. Put a single copy at a stable path before authorizing it. A rebuild may require fresh authorization. Close other copies before running the shortcut check. Debug-only checks are excluded from the local release bundle. The dial check uses invented data, writes a new temporary PNG and prints its path. Regenerate the icon with `swift Scripts/make-icon.swift`.

## Permissions and limits

- The Accessibility API requires a system permission to control other apps. On the tested Swedish macOS 27.4 build, ordinary apps appear under **Integritet och säkerhet > Förbigå skydd för system och appar**. The separate **Hjälpmedel** pane accepts designated assistive apps only. macOS describes this grant as full control of the computer and all apps with potential access to all data. The user must decide whether to trust the build. Do not authorize a different copy. On other releases the pane may be called Accessibility.
- Permission is optional for the dial and catalogue. Reprise never changes a system permission. Open the menu again after granting access. The drag monitor observes left mouse events, samples modifiers and Escape during a drag and retains no input history. A short Escape press between samples may be missed. See [Apple's updated permission model](https://developer.apple.com/news/?id=oqng0zjk).
- Only linked windows participate in project switching. The current implementation minimizes windows to the Dock and restores only windows marked as minimized by Reprise. A manually minimized window stays minimized. Two changes by another app between reads may be indistinguishable. A failed operation attempts rollback. Use the menu's release command or the Dock if needed.
- Names, stable IDs, icons, preferred layouts and active project are saved at `~/Library/Application Support/Reprise/reprise.sqlite`. When the database is absent, a valid legacy `projects.json` is imported with the original IDs, order and active selection. The old file remains untouched. An unreadable database blocks startup even if the old file is still present. The catalogue uses a private directory and file with modes 0700 and 0600. Changes refuse an unsafe, missing or concurrently edited catalogue. Names are limited to 40 characters and 256 UTF-8 bytes. Live handles and undo records exist only in memory. Quit releases managed windows. After a crash, use the Dock and relink manually. The app never reattaches by title.
- The Edge menu action asks for confirmation before requesting a fresh blank window in a project-specific browser directory under `~/Library/Application Support/Reprise/Browser/<UUID>/`. This is persistent browser data. Removing the project never deletes that directory. The action requires a verified Edge installation, a dedicated data directory and a matching new app instance. It refuses to attach to a running profile by guesswork. The separate disposable Edge probe tests window and storage behaviour, not this menu flow.
- Project switching does not provide account isolation, redirect Dock launches, take ownership of other Spaces or intercept system app switching. It does not automate Word's save prompts or choose a ChatGPT conversation. Existing documents and chats may be linked as ordinary windows if their apps support the required operations.
- Local command matching is deterministic. The code exercises agent authorization and learning separately with synthetic inputs. No remote AI connection or general command execution is enabled.

## Build record · 2026-12-28

The first 0.1.0 clean build passed 69 tests with optional installation checks. On macOS 27.4, launching that installed app through LaunchServices reported access while running the binary from a shell did not. The separate window check returned an unavailable result even after launch with access. A passive placement fixture timed out without an observed move.

In 0.1.1, the developer build passed the native dial check and registered and released all eight shortcuts. Neither result proves global keyboard routing. This revision adds stage-level fixture diagnostics, catalogue protections, stricter identity checks, reduced event monitoring and a separate [release review](release-review.md).

In 0.1.1 the authorised child test confirmed placement and restoration twice. Both runs reported a failed minimization even though the window subsequently appeared minimized. The exact AX failure was not observed. Version 0.1.2 issues a single Dock request and checks the same window for two matching reads within a bounded interval, including after an inconclusive AX timeout.

The 0.1.2 source at `552c865` passed 143 tests with optional installation checks on an arm64 Mac with macOS 27.4 and Swift 6.4. The clean build rejected 18 malformed distribution fixtures. The same test suites passed separately with Address Sanitizer and Thread Sanitizer. The developer build passed the native dial check and registered and released all eight shortcuts.

The configuration smoke test gave Claude a synthetic catalogue and a request to rename a workspace, change its default layout and create another workspace. The returned JSON was checked against the expected result before calling the approval path in a disposable harness. Reopening the database confirmed the change. Undo and a second reopen restored every original ID and value. This exercised the data path. It did not automate the menu, clipboard or a remote connection from Reprise.

One interrupted SQLite child process left flushed, uncommitted changes. Startup restored the previous rows and revision. Torn, unexpected or insecure journals may still block startup. Preserve the entire directory for recovery. Never discard a journal or use the legacy file as a silent replacement.

The installed diagnostic at `552c865` confirmed placement, restoration and minimization. Unminimizing was rejected as unsupported. The corresponding child switch check failed. A local AppKit fixture observed the same AX element transition from AXStandardWindow to AXDialog while minimized, then back to AXStandardWindow when restored. The revised adapter allows that narrow restore on the retained handle after its own successful or inconclusive hide request. Placement and initial selection still require an ordinary window. A separate cross-process run of the revised code is required before claiming that this fixes the installed behaviour.

With the schema registry and revised Dock adapter, the clean archive passed 154 tests, the 18 distribution refusal checks, dial check, shortcut registration and read-only schema check. All 154 tests also passed with Address Sanitizer and Thread Sanitizer separately. An isolated app harness used the same proposal entry and review code with a temporary catalogue. Pasting, previewing, confirming and reversing a synthetic workspace addition produced the expected database state after each reopen. The harness emitted an AppKit window movement warning. Accessibility exposed the expected labels and controls. The captured image was blank, so visual quality and VoiceOver remain unverified.

## Development workflow

Keep the bundle version and build number fixed during development. Identify test builds by Git revision and executable digest. Use the same-process `swift run reprise-probe dock` check for ordinary iterations. Reserve the installed high-privilege app for consolidated tests. The local signature changes with the executable even when both version fields stay fixed. macOS can require the owner to authenticate a new binary.

## Reproduction checks

See [phase 0](phase-zero.md) for the disposable Edge and AppKit experiments. The optional debug-only `--check-windows` mode uses only a child process running this same executable. It refuses to run without Accessibility permission. It never falls back to the user's front window. The debug-only `--check-switch` mode uses two child processes, identical window titles and separate drafts. It checks five A to B to A cycles and a final release through both AX reads and child reports. It does not test independent accounts, real document recovery or focus restoration in third-party apps.
