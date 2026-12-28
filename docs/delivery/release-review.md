# Final release review

**Decision on 2026-12-28 · Blocked.** The public repository is a development preview. No build is approved for download or sale. Repeat this review after the [two-project test](../criteria/workspaces.md#two-project-acceptance-test) and for the exact candidate. Keep a dated record against a commit, immutable artifact digest, architecture, toolchain, OS and app versions. A review of source cannot certify an installed binary.

## Required evidence

| Check | Acceptance | Current evidence and gaps |
| --- | --- | --- |
| Source provenance | A clean archive builds without local files. Licence, credit, history scan, dependency inventory and CI reviewed. | MIT licence, ignored reference trees, no external Swift packages. Run the clean build and check the matching CI revision each time. |
| Privileges and input | Review all entry points, callbacks, side effects and data flows. Test denied, scoped, full and revoked access, including during a drag. A denied operation never selects a different window. | Global left-button monitor only. Modifier and Escape state are sampled. Registered commands have no general keyboard monitor. Per-app control and live revocation remain open. |
| State and recovery | Reject corrupt, linked, unsafe, oversized or concurrently modified storage. No lost work when an identity, display, action or write fails. | Tests cover owner-only file access, concurrent changes and synthetic rollback. Test a genuine crash, stale minimized windows and monitor hot-plug with unsaved drafts. |
| Native interaction | Confirm focused placement and undo, Shift drag and cancellation, project switch and return, keyboard navigation and VoiceOver, including a display change. | The installed diagnostic at `f1912f4` passed placement, restoration and five cross-process fixture round trips. Repeat with the new application visibility path, slow shared applications and the updated drag checks. A fixture and shortcut registration alone do not prove global input routing. |
| AI configuration | Verify export scope and consent, exact review, cancellation, stale input and undo. Require a registry entry and matching manual and AI tests for every user setting. | Project and layout operations passed a synthetic proposal round trip. The registry now covers eight operations, including percentage grids, selected preferences and resource lists. A synthetic proposal from Opus 5.6 produced the exact named 26/37/37 grid for one workspace. Full setting coverage remains open. Live consent UI, future settings, scoped transport and independent review remain open. |
| SQLite migration | Preserve identity, order and active selection. Recover a failed write without replay. Reject unknown schemas, unsafe files and stale revisions. | Synthetic legacy migration, compare-and-save, blocked commit and interrupted child recovery passed, including a growing schema migration. Incomplete journals can block startup. Test additional interruption points and document recovery before shipping. |
| Application sessions | Inspect process identity, directory ownership, locks, ambiguous windows, cancellation, retained data and profile cleanup. Recheck two disposable projects after relaunch. | Synthetic Edge checks and the separate disposable browser experiment only. Word automation and native ChatGPT conversation identity remain open. Do not promise account isolation. |
| Package provenance | Review linked libraries, debug modes, entitlements, resources, signatures, notarization and installation on a clean Mac. Verify the exact recovered artifact. | Local builds use ad hoc signing with hardened runtime. The refusal tests cover malformed bundles. A positive signed and notarized artifact has not been tested. |
| Independent sign-off | Have a reviewer independent of the implementation check the high-privilege paths and fixes. Resolve material findings and repeat the exact tests. | Internal review and regression tests only. No independent external sign-off. |

## Reproduce the source checks

Run `Scripts/check-source.sh` from a clean checkout. It runs synthetic tests, checks the package graph, tests distribution refusals, assembles a local app and inspects its actual signature, linked libraries, fixture strings and payload. Run CI with read-only repository access, without artifact publication or signing credentials. Run `REPRISE_TEST_INSTALLS=1 Scripts/check-source.sh` only on a test Mac with the optional ChatGPT and Codex installations.

Scan the complete candidate history with a redacting secret scanner and inspect the repository's private alert counts. Keep raw results private. Check both file paths and contents. Absence of a scanner alert cannot establish the absence of sensitive data or security defects.

## Final binary check

For direct distribution, `Scripts/verify-distribution.sh path/to/Reprise.app VERSION TEAM_ID` is read-only. Derive the expected version and Apple Team ID from the trusted release record, never from an unknown download. The verifier checks the payload, expected Developer ID Application signer, all architectures, secure timestamp, hardened runtime, entitlements, stapled ticket and Gatekeeper. Network errors or missing tools block verification. Validate both the final download and the unpacked app. Run the live checks on a separate clean account. Confirm permission prompts and recovery after updates, including withdrawal of access.

[Apple's notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) describes the distribution checks. A Mac App Store build has a separate [sandbox requirement](https://developer.apple.com/app-store/review/guidelines/#hardware-compatibility). The current cross-app controller depends on [APIs without supported sandbox access](https://developer.apple.com/forums/thread/794253) and its browser launcher rejects sandboxed execution. There is no verified Store route for these features. Do not use a helper to circumvent sandbox policy.

## Stop conditions

A wrong window, lost edit, unapproved context disclosure, silent privilege escalation, retained sensitive logs, unexplained dependency, failed verification or unresolved material security risk blocks shipment. Record the owner, fix, regression test and remaining uncertainty. Reviewers should consult the [security policy](../../SECURITY.md) for private reporting.
