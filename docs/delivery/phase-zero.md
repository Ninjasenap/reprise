# Phase 0 · Feasibility evidence

**2026-12-28 · Initial feasibility results.** The first result is a Swift package with bounded experiments. Project-local windows look feasible in the tested cases. Independent sessions across arbitrary apps remain unproven.

## Reproduce

Run from the repository root on macOS with Swift 6. The default tests never open a GUI. The C1 test reads only the installed ChatGPT and Codex app manifests at their standard paths. It is skipped unless explicitly enabled.

```sh
swift test
REPRISE_TEST_INSTALLS=1 swift test --filter InstalledIdentityTests
```

The following commands require a logged-in desktop. Run them separately in a disposable session. Neither asks for Accessibility permission. No background service is installed.

```sh
swift run reprise-probe windows
swift run reprise-probe switch
swift run reprise-probe dock
swift run reprise-probe placement
swift run reprise-probe edge
```

- **windows** briefly shows two AppKit windows containing invented text. The fixture terminates its own controller, verifies visibility and text, then closes both windows.
- **switch** binds two disposable AppKit windows to separate projects. Each A → B → A cycle edits a synthetic draft and checks window identity, geometry, minimization and onscreen state. It releases both windows before closing them.
- **dock** uses the production Dock adapter to operate on two real windows belonging to the probe's own process. It obtains AX handles only from its own application, checks each window and synthetic draft, and releases both after five complete cycles. It needs no cross-app grant. A watchdog ends the probe if the event loop stalls.
- **placement** opens one synthetic draft for up to 90 seconds. With an authorized Reprise already running and the default 30/40/30 layout, focus only that test window. Press Hyper + 1 and then Hyper + Z after observing placement. It accepts both geometries within two points and checks that the draft survived. This passive check sends no input. Prefer a LaunchServices-launched test app so the window has a stable launch date.
- **edge** requires Microsoft Edge in Applications. It starts a short-lived HTTP listener on IPv4 loopback, launches Edge with newly created user data directories and opens only generated local pages. Leave the test windows alone and avoid opening links during the run. Browser background traffic and keychain behaviour have not been independently measured. Let the command finish. It terminates only the processes it started and removes its own test directories after checking for live locks. A cleanup timeout or abrupt interruption can leave data in the system temporary directory with the prefix `Reprise-Edge-`. Confirm no test process still uses a directory before removing it.
- **Dial sketches** run offline via `open Design/dials.html`. This is a design comparison. The sketches do not call the Swift package or switch live workspaces.

## Results

Test machine running macOS 27.4 on Apple silicon. The clean Swift 6.4 test build used warnings as errors. The initial run passed 35 tests with C1 enabled. See the [native build record](native.md) for subsequent coverage. The probes are separate from that count. No compatibility claim is made for other OS or app versions.

| [Work item](work-items.md) | Evidence | Still open |
| --- | --- | --- |
| W1, W2, W4 | Model tests distinguish four same-title windows across two process lifetimes, read back a failed placement, report incomplete rollback and reject ambiguous launches. Move, pin, detach and local close use explicit identities. | Real third-party window lifetimes, restart from disk and permission loss. |
| W3 | Three consecutive runs with two same-title AppKit windows confirmed A → B → A using window server IDs. Both original frames and text markers survived controller termination. | The fixture host cooperates and restores its own windows. Recovery of unrelated apps after a manager crash is unproven. |
| WS-02, WS-09 | Five A → B → A cycles in a regular AppKit process retained both original window IDs, edited drafts and frames. The test released both windows after 22 changes in minimization state. | Window server visibility after minimizing can mean a missing single-window row. This is separate from the cross-process Accessibility test. |
| E1 | Edge 159.0.4402.72 reported three A pages in one test window. Opening B produced a second window on the original test process. All six distinct pages were still reporting. The disposable profile's session file recorded the ordered groups A/1 through A/3 and B/1 through B/3 in separate windows. | The generated session file is secondary evidence. Selected tabs, rendered tab strips and reuse after manual edits remain unverified. |
| E2 | Two disposable Edge data directories loaded the same origin. X and Y survived page reloads. Changing Y to Z left fresh X reports unchanged. A simulated adapter withheld the URL for missing, ambiguous or incorrect profile evidence. | Only live local storage separation was observed. An initial run left stale lock links after process exit. The probe now checks the exited owner, and repeat runs left zero fixture directories. No same-directory profile, disk persistence across restarts, account, cookie or cloud isolation guarantee. |
| D1, D2 | In Word 16.118.1, two new unsaved documents held different synthetic markers. Cancelling B's close kept B intact. Closing B without saving preserved A's exact marker. Both fixtures were discarded. | Manual desktop test. The save-to-disk path, automated routing and switching are pending. |
| C1 | ChatGPT 26.1218.51550 and Codex 26.623.141536 declared the same bundle identifier. The opt-in test used both installed manifests and confirmed that unbound routing stopped. | Verify an explicit installation binding before any launch. |
| C2, C3, R1, R2 | No live routing claim. No conversations were opened or messages sent by these tests. | Independent native chat windows, conversation selection, fallback, Dock and external links. |
| D3, C4 | Scope checks in the model reject missing or mismatched account and browser profile evidence. | Live account verification. |
| I1 | Krans, Satellit and Kompass use check marks for current and outlined targets for preview. The sketches were inspected with 3, 6, 8 and 12 projects, including greyscale and a narrow viewport. Twelve uses two groups of six. | Native rendering, long names, real screen corners, VoiceOver and controlled speed comparisons. |
| I2, I3, Z1, Z2, Z3 | Synthetic tests cover pointer and keyboard selection, cancellation, single dispatch of Switch, Move and Layout, shared boundaries, negative origins, modifier drops and latched layout shortcuts. A 5120-point usable frame partitions into 1536, 2048 and 1536 points. | Actual global input, drag detection, hotkey conflicts, applying the recorded layout, keyboard-only placement (Z4) and display reconnection (M1). |
| A1 to A8 | Deterministic fixtures exercise the Swedish example phrase, scoped plans, preview-only access, revoked grants, correction order, suggestion thresholds, cancellation before and between steps, retries, removal and undo. A failed placement reports incomplete recovery while preserving pending focus. | No language model, CLI or MCP control surface, durable state, crash reconciliation or real app effects in the planner. |

## Dock evidence

On the development Mac, a minimized AppKit standard window reported the AXDialog subrole. The new same-process Dock check completed five round trips and 22 state changes with two identically titled windows. The frames, identities and synthetic edits survived. An initial piped invocation stalled and was terminated. Repeat the test after updates. The result does not establish access to a different process or third-party window behaviour.

## Edge evidence limits

The [tab-order check](../../Sources/RepriseProbe/TabOrder.swift) inspects only the run's disposable data directory. It compares navigation entries with the six exact loopback URLs and reads the window and tab indices in the generated snapshot. It accepts a limited subset of the Chromium session format with two opaque record sizes seen on Edge 159. The test reports inconclusive for other formats. The app has no session-file reader.

## Hot key time evidence

Recorded on 30 December 2026, on macOS 27.4. Reprise drops a key press that has waited more than half a second when its turn comes, so it needs the time of the press.

- **Stated by Apple.** The Carbon headers say that `GetEventTime` gives the time an event occurred, in seconds since startup, that `GetCurrentEventTime` counts the same way, that `CreateEvent` takes zero to mean now, and that `CreateEventWithCGEvent` copies the time of the event it is given. They say nothing about the time of a hot key event.
- **Read from HIToolbox.** The function that makes a hot key event is called only from `CreateEventWithCGEvent`. It calls `CreateEvent` with the time zero and attaches the event from the window server without copying its time. A hot key event therefore carries the time when the app took it from the window server, not the time of the press.
- **Measured.** A hot key event was built in memory from a system event dated five seconds back and converted the same way. Nothing was posted. `GetEventTime` gave an age of about zero, and `CopyEventCGEvent` gave back the event with an age of 5.0 seconds. `GetCurrentEventTime` and the system uptime differed by less than a microsecond.
- **Not verified.** No key was pressed for this, so it is not confirmed that an event from a real press carries the window server's event, or that its time is the time of the press. If it carries none, Reprise uses the Carbon time and drops only a press that waited in its own line. The unit of that stamp is documented as nanoseconds, while Apple silicon counts its clock in ticks of about 42 nanoseconds. A stamp that the clock has already passed in ticks is read as ticks, so either unit gives the same time. The Mac had not slept since startup, so the two clocks were not compared across sleep. A press whose time is missing or in the future is always delivered, and so are presses that look old on three occasions in a row. An occasion lasts one second from its first old press, so the keys come back within a few seconds also when a key is pressed again and again.

## Next decision

Verify whether a second native ChatGPT window can hold a separate test conversation. Keep Word's unsaved edit as a control. Only then attempt the [two-project acceptance test](../criteria/workspaces.md#two-project-acceptance-test). A window is a weaker guarantee than an independent account. Keep a required profile blocked until it can be verified.
