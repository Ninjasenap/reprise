# First work items

**Phase 0 is in progress.** See the [evidence by work item](phase-zero.md). Each row below defines a target. A successful simulation leaves the corresponding live test open.

Each row is one assignment. The orchestrator provides one input, one file or fixture to own, a single expected result and the relevant criteria. Split further if a row needs more than one testable change. Rows are ordered within each group. Agents may run independent simulations in parallel. The orchestrator schedules one live desktop test at a time per Mac to avoid interference with focus, keyboard and displays.

## First feasibility checks

Start with W1 and W2 on an isolated fixture. Then use only disposable project windows, local test pages and throwaway documents. Keep real projects out of the test. Stop a run if an unrelated window changes. Never force quit a user application.

| ID | Criteria | One task | Passing observation |
| --- | --- | --- | --- |
| W1 | WS-01 | Simulate two processes with the same bundle ID and two same-title windows each. Reorder and rename them. | All four owners remain correct. Unresolvable matches stay unclaimed. |
| W2 | WS-09 | Simulate a failure on the second of three moves. | No window is stranded. The result names the failed step and successful recoveries. |
| W3 | WS-02, WS-09 | Switch two disposable native windows and terminate only the test controller. | Both windows are reachable without Reprise. Their edits survive. |
| E1 | WS-03, WS-05 | With Edge already open in A, request B with three labelled local pages. | Exactly one new window, all three pages in order, A unchanged. |
| E2 | WS-10 | Serve the fixture on loopback. Repeat with two test profiles, then an unverifiable profile. | Same-origin markers stay separate. No project URL opens for the uncertain profile. |
| W4 | WS-03 | Delay a B request and create a lookalike in A by hand. | No focus theft, no wrong assignment, ambiguity reported. |
| D1 | WS-06 | Open two disposable Word documents and make a new blank document in B. | The original unsaved edit in A survives. |
| D2 | WS-08 | Cancel B's save prompt, then complete local close on a saved document. | No shared process quits and A is intact. |
| D3 | WS-06, WS-10 | Request a document requiring an unverified Word account. | The document stays unopened. Record account separation as unproven. |
| C1 | WS-07 | Resolve two installed-app candidates with one bundle ID. | Select only the verified ChatGPT installation or abstain. |
| C2 | WS-07 | Request a second native ChatGPT window. | A and B have independent windows. No message is sent. |
| C3 | WS-07, AI-04 | Select a pre-existing test conversation separately in each. | Correct conversations persist. A browser fallback is recorded separately. |
| C4 | WS-07, WS-10 | Try a chat requiring an unknown account, then a browser fallback with ambiguous profile labels. | Neither route receives the conversation link. |
| R1 | WS-03 | With Edge open only in A, click its Dock icon while B is active. | B receives the window or Dock routing is explicitly unsupported. |
| R2 | WS-03 | Open a fixture link from outside Reprise. | No silent redirection to A. Record external routing separately. |

## Interaction and agent proofs

| ID | Criteria | One task | Passing observation |
| --- | --- | --- | --- |
| I1 | DIAL-01, DIAL-04 | Sketch the ring for 3, 8 and 12 projects using synthetic labels. | Names, current project and candidate are distinguishable in greyscale. |
| I2 | DIAL-02, DIAL-03 | Use a recorder to compare pointer release and Return through overflow. | Each confirmation switches once. Escape, neutral release and stationary corner openings produce no action. |
| I3 | DIAL-05, WS-11 | Record Switch, Move and a sample layout action. | Each confirmation sends one distinct command. Move changes one owner, Switch changes none, cancellation sends nothing. |
| Z1 | ZONE-04 | Calculate thirds and 30/40/30 on wide and scaled displays. | Rectangles partition the usable area with exact outer edges. |
| Z2 | ZONE-01, ZONE-02 | Drop once with Shift. Repeat releasing Shift first, then with Escape. | One valid placement, zero placements on either cancel. |
| Z3 | ZONE-03, ZONE-05 | Release Hyper + 3 before mouse-up during a drag on both keyboards. | One preview, one drop, one undo. Escape still cancels. Alfred still receives Hyper + V. |
| Z4 | ZONE-06 | Place only the focused fixture window by keyboard. | VoiceOver announces the zone and result. Other frames stay unchanged. |
| A1 | AI-01, AI-02 | Resolve the Swedish example against synthetic projects and compare previews. | Equivalent plans and zero side effects. An ambiguous request moves nothing. |
| A2 | AI-03, AI-06 | Replay the saved, approved and pinned layout sequence. | Expected choice and reason. B with identical roles remains unaffected. |
| A3 | AI-04, AI-05, AI-10 | Resubmit a plan after a manual move, then interrupt a delayed apply. | No replay, no late placement, no overwritten correction. |
| A4 | AI-07, AI-09 | Attempt apply with preview access only. | Both interfaces deny it with zero actions and no out-of-scope detail. |
| A5 | AI-08 | Remove a saved resource and preview again. | The plan omits it. The original still exists. |
| A6 | AI-05, AI-06 | Undo a recall after a manual move and text edit. | Prior workspace and focus return. Later edits survive. Only the deliberate move counts towards learning. |
| A7 | AI-09, AI-10 | Revoke access before a delayed action runs. | Zero additional effects and no private results returned. |
| A8 | AI-06 | Repeat a reshaping on three separate visits with learning enabled. | One scoped suggestion appears. Dismissal changes no preference. A subsequent reset removes the observations. |
| M1 | WS-04 | Disconnect the ultrawide, then reconnect with the laptop active. | No inaccessible window or loss of the wide layout. |

## Configuration checks

The [configuration criteria](../criteria/intelligence.md#ai-configuration-of-all-settings) cover every setting. The project operations in version 1 are the first subset under development. Use disposable catalogues and a local proposal fixture for these checks.

| ID | Criteria | One task | Passing observation |
| --- | --- | --- | --- |
| G1 | CFG-02, CFG-03 | Preview each version 1 operation offline against a copy of A and B. | The preview shows the same result as a manual edit. The original, revision and desktop are unchanged. |
| G2 | CFG-02 | Append one malformed or unknown change to a valid batch. | The entire batch is rejected before any write. |
| G3 | CFG-03 | Cancel a proposed project removal. | The project, linked resources and revision remain intact. |
| G4 | CFG-03, AI-10 | Approve a batch once and submit it twice. | Only the reviewed changes persist. The revision advances once. |
| G5 | CFG-03, CFG-05 | Make a manual edit between preview and approval. | The stale proposal cannot overwrite it. A fresh preview is required. |
| G6 | CFG-05 | Block commit after editing several project rows. | Reopening returns the previous complete catalogue and revision. |
| G7 | CFG-06 | Import a legacy catalogue, rename a project in Reprise and restart. | IDs, order and active selection survive. The later edit wins. The JSON is byte-identical. |
| G8 | CFG-06 | Supply corrupt SQLite alongside valid JSON. | Reprise reports an error and leaves both files intact. No defaults or silent fallback appear. |
| G9 | CFG-07 | Undo one approved removal. | The original project ID, order and values return at a higher revision. Linked files remain untouched. |
| G10 | CFG-07 | Edit a setting manually after approval, then request the old undo. | Reprise reports a conflict and preserves the edit. |
| G11 | CFG-01 | Compare the catalogue of manual settings with the agent interface, then add an unregistered fixture setting. | Coverage fails on the missing key. Every released key has a type, scope, constraints, reset policy and sensitivity. |
| G12 | CFG-01, CFG-02 | Run the same permitted and conflicting value through both routes for each setting. | Both accept the same values and yield the same saved result after approval. |
| G13 | CFG-04 | Cancel an export containing a synthetic private label. | Review identifies the label locally. No payload reaches the agent or logs. |
| G14 | CFG-03, CFG-04, AI-09 | Submit a proposal that would give its caller broader access. | No grant takes effect without a separate local consent decision. |
| G15 | CFG-05 | Restart after an approved global, project and display batch. | All three values retain their scopes and share one committed revision. |
| G16 | CFG-03, WS-11 | Attach a fixture window to B after previewing its removal. | Applying the proposal now fails. B and its window stay intact. |

## Integration decision

Run the [two-project test](../criteria/workspaces.md#two-project-acceptance-test) only once the component checks can be repeated safely. Compare A and B before and after each switch, including the first after restarting Reprise. Repeat the same recall through the agent and the local command. Record direct results separately from Dock, agent, profile and web fallbacks.

A wrong project, lost unsaved work, stranded window or disclosure outside the permitted context blocks the affected path. A successful simulation cannot waive a failing live check. Report proven paths, unsupported paths and the smallest next decision before expanding scope.

## Final step · Independent release review

Run the [release review](release-review.md) after functional acceptance and again for the exact build being shipped. Record the revision, environment, commands, observed outcomes and residual risks. Keep public source separate from an approved download. Do not offer the app for sale while a release blocker remains.
