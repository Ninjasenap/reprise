# Reprise context workflows

Working checklist, 28 December 2026. Start with this file on every resumption.
Baseline: `5238df8` on `feat/automatic-window-links`. The installed app at planning time was `7f9f0f4`. Work on `feat/context-workflows`. Keep version and build numbers unchanged.

**Resume here:** Install one candidate containing the surface fix after Henrik approves the swap (13:17 entry), then repeat P7 live persistence and detach. See [Claude Code handoff](../../CLAUDE.md). Start the installed 8bc43f0 normally if stopped. Standalone access and fixture checks passed. P1 through P5 have source changes and synthetic coverage. P7 live acceptance remains open. Read the first unchecked item and its dependencies. Check Git status and the installed signature before assuming any previous result still applies. Track implementation, synthetic evidence and live acceptance separately. A checked implementation never implies a live pass.

## Delivery order

- [x] **P1. Reliable workspaces.** Preserve automatic save on explicit binding, forget on explicit detach and retain on close. Let the user resolve ambiguous matches for apps with multiple windows by choosing the exact window. Keep owner, shares and per-workspace zones. Prefer specific document references where available. Never infer identity from a title. Test restart, multiple windows, foreign owners, missing resources and delayed saves.
- [x] **P2. Edge.** Offer an explicit picker for existing local profiles and show which workspaces reuse them. Keep isolated profiles separate. Let users associate a confirmed window with the intended profile and workspace. Never infer an account from a window title. Test missing directories, lookalikes, symlinks, shared profiles and wrong or stale windows.
- [x] **P3. Conversational control.** Add a separate opt-in local MCP route to read a scoped handoff and submit one placement or switch plan without copying JSON. The existing offline server stays offline. Require local review and fresh authorization. Check expiry, replay, revocation, invalid input and changes to scope, screen or windows. Document how a client connects.
- [x] **P4. Context suggestions.** Use explicit local associations to suggest the relevant workspace when context changes. Do not monitor text or switch silently. Respect ambiguity, dismissal, cooldown and active manual actions. Permit the assistant to propose a switch within P3's scope.
- [x] **P5. Interaction and reliability.** Review late Shift, preview flicker, release verification, focus and restoration. Cover 26/37/37, independent splits, shared windows, shortcuts and animation limits. Fix verified regressions. Document remaining platform constraints.
- [x] **P6. Integrate and verify.** After implementation, run warnings-as-errors tests, synthetic workflow and MCP checks, inspect the diff, scan secrets and verify a clean package. Record failures and rerun after corrections. Build one local candidate. No intermediate installations.
- [ ] **P7. Live acceptance.** Check existing links before a swap. Verify the exact installed signature and standalone permission, shortcut registration, Krans, window placement and switching with disposable fixtures. Record any manual or hardware checks still needed, including a real delayed Shift drag, real profile selection and restart. Keep distribution and licensing outside this iteration.

## Working agreement

The lead owns scope, sequencing, contracts, integration and independent verification. Delegate narrowly scoped implementation and reviews through Claude Code on the configured subscription. Use isolated source snapshots, one writer per file. Independent preparation may overlap. Each handoff must state files changed, checks performed and limits. Use synthetic data only. Do not pass real browser content, accounts, screenshots or credentials to a model.

For each pass update this file with the observed result and next task. Keep incomplete capabilities open, including unattended recovery of distinct windows without a stable identity, cross-client interoperability and distribution readiness.

References: [workspaces](../criteria/workspaces.md), [intelligence](../criteria/intelligence.md), [interaction](../criteria/interaction.md), [workflow settings](../criteria/workflow-settings.md), [release review](release-review.md).

## Progress log

- 12:35 CET. P1 exact-window recovery and P2 profile selection/confirmation assigned to independent Opus workers. P3 design selected: an opt-in MCP process with an ephemeral pairing code and in-memory exchange. The user approves the exported scope locally, requests the result, then reviews the exact proposal before any effect. The default CLI remains offline.
- 12:36 CET. P2 picker and focused-window confirmation integrated for combined testing. Source review confirms enumeration starts only on request, checks directory names and metadata, and ignores symlinks. No live profile examined. The user verifies the actual account in Edge. P4 suggestion logic and P5 reviews assigned in parallel.
- 12:39 CET. P1 exact-window recovery integrated: where no unique identity exists the user focuses and confirms the window on the owner workspace. A distinct persistent session per arbitrary window is still open. P3 paired handoff, client tools and cross-process fixture integrated, awaiting compilation. P5 drag change retains the original preview deadline over missing geometry. Review found two additional cases: incomplete Dock rollback and focus leaking from a shared window into another workspace. Fixes delegated.
- 12:40 CET. P4 opt-in suggestions integrated. The policy requires a stable foreground app and one signed match. A local click is required to switch. P3 integration review found that taking a proposal already ends the pairing. The UI now treats this state as closed. A second review covers payload bounds and replay.
- 12:41 CET. P5 per-workspace focus and partial rollback handling integrated. P6 started after all implementation handoffs. The local MCP test will exercise both the opt-in paired child process and the offline mode.
- 12:43 CET. P1 to P5 combined developer tests passed with warnings as errors, including the opt-in paired child process (1,635 total). Integration fixes covered Swift isolation, consumed pairing status and separate prompts for clipboard and MCP. The default helper still exposes only offline tools.
- Two controlled tests used Claude Code with Opus 5.6 as a real local MCP client against a synthetic peer. The second used the production handoff encoder and parser. For Beta and one report in a 26/37/37 layout with heights 100;60/40;25/25/50, the model chose the requested lower-right zone 6. No real window was moved. ChatGPT and Gemini were not tested.

- 12:46 CET. P6 passed at `8bc43f0`. Clean source checks, Git and source secret scans, all five package checksums and strict signature verification passed. Four process checks passed against the release MCP binary. The local client configuration is opt-in. No client settings changed.
- P7 preflight found no live links across six workspaces. LaunchServices denied the new ad hoc identity Accessibility access. The existing grant cannot be assumed to transfer.

- 12:47 CET. After approval, rechecked all six workspaces, quit normally and swapped the verified package into place. The installed digest matches the candidate. Strict signature verification passed. Standalone access denied before permission renewal. The previous app is retained locally for rollback.

- 12:54 CET. Installed 8bc43f0 passed standalone access, 16/16 shortcuts and dial checks. Placement, restore, minimize and unminimize passed. Five fast round trips preserved both fixtures without minimization. Ten visibility transactions averaged 19.9 ms, worst 27.2 ms. Five ordinary round trips preserved identities, frames and drafts. These figures measure fixture transactions only.
- Codex paused at user request for Claude Code takeover. Diagnostics exited. No normal Reprise process was running at handoff. No new build required. Live acceptance is still open.

- 12:57 CET. Claude Code took over at `9f00995`. The handoff branch on GitHub matches the local checkout, whose working tree was clean. Work continues on `claude/project-thread-i9cd6m`, based on that commit. A new baseline run and the installed identity check have started on the development Mac. No result is recorded yet, and P7 remains open.
- 13:04 CET. Baseline verified. On the development Mac (macOS 27.4, Xcode 27.0) at `9f00995`, 1,635 tests in total: 1,634 passed, 0 failed and 1 skipped. The skipped test is `unboundInstalledAppsCannotRouteChat()`, which needs `REPRISE_TEST_INSTALLS=1`. The same source checks passed on a clean checkout in GitHub Actions for draft pull request 1.
- The installed app has the expected CDHash `aca715df…2f11` and passes strict signature verification. Standalone access is available. One normal instance was started at 12:59. There were six workspaces, no saved link rules and no launch approvals before testing.
- 13:07 CET. P7 link test started with Custom Video Speed for YouTube (`co.eluni.Custom-Video-Speed-for-YouTube`), a disposable Mac App Store app with one window. Hyper + W was sent once. The saved rule and restart have not been checked yet. The computer-use tools cannot resolve Reprise itself, so its menu and dialogs need another route or Henrik.
- 13:10 CET. **P7 link test failed at its first step.** Hyper + W reached Reprise, but no saved rule was written: neither `links.sqlite` nor `resume.sqlite` exists. The test app still has one visible window. The notice text was not read. Its size and four-second duration fit the message that a sole visible window could not be confirmed, so the live link is inferred, not observed. Reprise was not restarted.
- Likely cause: `ManagedWindow.verifySurfaces` refuses two kinds of off-screen surface in the test app. One is 500 × 500 points at (0, 940). The other is four menu bar surfaces on the built-in display, 39 points high where Reprise computes 38 and accepts only 37 or 38. The same rule refused all 13 ordinary running apps with surfaces, and 9 of them had the 500-point surface. Some refusals may be correct, for example a real window on another Space.
- The check also guards restore, workspace apps, suggestions and Edge recovery, so those live rows wait for the fix. `BrowserSurfacesTests` refuses the 500-point surface on purpose. Do not allow it by size and position alone. Next: measure what separates it from a real window on another Space, then fix with failing tests first.
- 13:17 CET. Surface check fixed in source at `d35df37`, not installed. Tests on the development Mac: 1,642 in total, 1,641 passed, 0 failed, 1 skipped (the same one). Two of the seven new tests failed before the fix. The lead reviewed the diff.
  - Measured: the 500-point surface appears when a text field first gets focus and shares every `CGWindowList` field with a real window, so metadata cannot separate them. Real windows on another Space are in the public list from `NSWindow.windowNumbers` with all Spaces included. The hidden surface was absent in 12 of 12 running cases. The notched display has a 38-point safe area and a 39-point surface.
  - Read-only trial on 12 ordinary running apps: 0 passed the hidden-surface check before and 6 after. Five were accepted as having one linkable window. Four with one window are still refused because of one or two other unexplained hidden surfaces. Three had no window to link.
  - Untested: a minimized 500 × 500 window in that exact corner on another Space, Stage Manager, an automatically hidden menu bar and other notched resolutions.
  - The same check chooses between hiding a whole app and minimizing single windows, so the old build could fall back to Dock minimization for ordinary apps. The fixture timings from 12:54 did not cover that. Measure real switches again on the new build.
- The test app was no longer running after 13:11. The cause is unknown. Next: build one candidate with this fix, get Henrik's approval for the swap, then repeat the link test from the start.

## Live checklist and known limits

- [x] Verify the candidate digest, current links and standalone permissions before testing.
- [x] Installed app registered and released all 16 default shortcuts. Krans, Kompass, selection and cancellation passed with synthetic data.
- [x] Check fixture placement and fast/ordinary switching.
- [ ] Bind, quit and relaunch with a disposable signed app, then detach and verify absence after restart. Verify focus selection with two windows. No arbitrary app session cloning.
- [ ] Exercise the picker with authorized test profiles. Directory matching cannot authenticate an Edge account.
- [ ] Try the native MCP approval dialog end to end and reject a stale plan. No unsolicited automation or client configuration changes.
- [ ] Try delayed Shift with a physical drag, check dropdown sizing on a second screen and test a dismissed suggestion. System animations and Command + Tab retain platform limitations.
