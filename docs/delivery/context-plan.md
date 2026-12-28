# Reprise context workflows

Working checklist, 28 December 2026. Start with this file on every resumption.
Baseline: `5238df8` on `feat/automatic-window-links`. The installed app at planning time was `7f9f0f4`. Work on `feat/context-workflows`. Keep version and build numbers unchanged.

**Resume here:** P1. Read the first unchecked item and its dependencies. Check Git status and the installed signature before assuming any previous result still applies. Track implementation, synthetic evidence and live acceptance separately. A checked implementation never implies a live pass.

## Delivery order

- [ ] **P1. Reliable workspaces.** Preserve automatic save on explicit binding, forget on explicit detach and retain on close. Let the user resolve ambiguous matches for apps with multiple windows by choosing the exact window. Keep owner, shares and per-workspace zones. Prefer specific document references where available. Never infer identity from a title. Test restart, multiple windows, foreign owners, missing resources and delayed saves.
- [ ] **P2. Edge.** Offer an explicit picker for existing local profiles and show which workspaces reuse them. Keep isolated profiles separate. Let users associate a confirmed window with the intended profile and workspace. Never infer an account from a window title. Test missing directories, lookalikes, symlinks, shared profiles and wrong or stale windows.
- [ ] **P3. Conversational control.** Add a separate opt-in local MCP route to read a scoped handoff and submit one placement or switch plan without copying JSON. The existing offline server stays offline. Require local review and fresh authorization. Check expiry, replay, revocation, invalid input and changes to scope, screen or windows. Document how a client connects.
- [ ] **P4. Context suggestions.** Use explicit local associations to suggest the relevant workspace when context changes. Do not monitor text or switch silently. Respect ambiguity, dismissal, cooldown and active manual actions. Permit the assistant to propose a switch within P3's scope.
- [ ] **P5. Interaction and reliability.** Review late Shift, preview flicker, release verification, focus and restoration. Cover 26/37/37, independent splits, shared windows, shortcuts and animation limits. Fix verified regressions. Document remaining platform constraints.
- [ ] **P6. Integrate and verify.** After implementation, run warnings-as-errors tests, synthetic workflow and MCP checks, inspect the diff, scan secrets and verify a clean package. Record failures and rerun after corrections. Build one local candidate. No intermediate installations.
- [ ] **P7. Live acceptance.** Check existing links before a swap. Verify the exact installed signature and standalone permission, shortcut registration, Krans, window placement and switching with disposable fixtures. Record any manual or hardware checks still needed, including a real delayed Shift drag, real profile selection and restart. Keep distribution and licensing outside this iteration.

## Working agreement

The lead owns scope, sequencing, contracts, integration and independent verification. Delegate narrowly scoped implementation and reviews through Claude Code on the configured subscription. Use isolated source snapshots, one writer per file. Independent preparation may overlap. Each handoff must state files changed, checks performed and limits. Use synthetic data only. Do not pass real browser content, accounts, screenshots or credentials to a model.

For each pass update this file with the observed result and next task. Keep incomplete capabilities open, including unattended recovery of distinct windows without a stable identity, cross-client interoperability and distribution readiness.

References: [workspaces](../criteria/workspaces.md), [intelligence](../criteria/intelligence.md), [interaction](../criteria/interaction.md), [workflow settings](../criteria/workflow-settings.md), [release review](release-review.md).
