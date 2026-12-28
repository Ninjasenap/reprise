# Project recall and learning

## Required behaviour

**AI-01** For “Ta fram fönster för att jag ska kunna jobba med projekt A”, an agent returns a project reference and optional layout instructions. Reprise resolves one stable ID within the authorised context. An unknown or ambiguous name prompts one clarifying question before anything moves. Present distinct exact readings in project order with no preselection. Cancellation must not move any windows or open resources. An invalid layout must never become a different project by prefix completion.

**AI-02** Given the same request, saved state, windows and displays, the local planner produces the same ordered actions. Preview shows what to reuse, open, position or skip without changing anything. An unambiguous recall can run in one command. Local recall works without a model, network or platform account.

In the search preview, select Word, the Edge link batch, both or neither for one recall. Make the web fallback explicit. Keep the saved list intact. Switching still resumes linked windows. Choosing an arrangement is independent of opening resources. Skipping a group must skip all its opening and delivery work, even after an error in another group.

**AI-03** Switching resumes live windows as left. Explicit project recall chooses the first applicable layout below for the same project, display configuration and window roles. Preview and result name the source and explain the choice.

1. Explicit instructions for this run.
2. A pinned project layout.
3. Whichever came later, a completed manual adjustment or approval of a suggested layout.
4. A fallback that fits the available space.

Layout shortcuts such as Hyper + 3 are one-off overrides. Neither these nor automatic moves, undo or temporary instructions update recall history. Preserve separate laptop and external display histories. In the search preview, require the arrangement checkbox for placement. Preselect it only for an explicit layout request. A drag or placement command during resource launch takes precedence over a delayed arrangement.

Before arranging from search, show the target display, source, numbered zones, column shares and placement order. Keep resource choices and the diagram visible while the user scrolls. A second Return must never commit the final review. Offer cancellation and apply only the approved choices. Show the number assigned and any surplus eligible windows left in place. If a candidate changes frame between eligibility and preflight, do not adopt the new frame as permission to move it.

**AI-04** Recheck app identity, resource, window ownership, profile requirements, permissions and displays before acting. A saved reference to chat A1 cannot be satisfied by an A-owned window showing chat A2. Reuse verified matches and open missing resources through supported app commands. Avoid duplicates. Never take another project's window. If independent windows are unavailable, offer a choice. Verify placement and report each success, skip or failure.

For Edge, distinguish a new process, first delivery to an open session, reuse after delivery, reuse after recovery and an uncertain result. List only links that could be sent, in delivery order. If an approved session disappears or changes while the preview is open or Word is starting, stop without launching a replacement or sending links. Require fresh review. Report a completed Word step if a later browser step fails. Never infer the loaded tabs from past delivery.

**AI-05** Manual movement takes priority over an active placement. Cancellation stops pending actions. Undo restores previous frames, focus and workspace where possible, preserves subsequent edits and reports exceptions. Leave new documents open. Recall never quits apps, discards work or sends messages.

Capture input when the final recall is approved. A new approval to omit an unavailable document starts a fresh interval. Keep the approved click count through switching, enumeration, placement and any rollback. A completed click, drag or manual move before placement must suppress the automatic arrangement while keeping the selected resource steps and their results. Test immediate and delayed placement, a change during the first frame read and separate reporting of partial writes.

**AI-06** With learning enabled, suggest preferences from repeated manual adjustments within the same scope. Show the pattern and scope before asking for approval. Dismissal changes nothing. Users can inspect and erase local observations and preferences or disable learning. Only count completed manual adjustments. Ignore uncertain events. Exclude screenshots, titles, text, URLs, keystrokes and secrets from learning and logs.

List the latest widths per group and show each visit in chronological order without exposing stored identifiers. Deleting a group requires an explicit action on that exact snapshot. It must leave the other groups, layouts and projects intact. Recheck the project, visit, display generation and stored catalogue before any edit.

For a suggestion, review the project, display, contributing visits, current layout and proposed geometry. Approval changes only that display's layout preference and suppresses repeat offers for the pattern. It must work even when the saved list is full or contains a different layout with the proposed name. Declining suppresses the pattern without changing layouts. Cancelling leaves even the suggestion available. Test stale approval, replay, disabled learning and a full set of display preferences.

**AI-07** Local CLI and MCP adapters share a versioned contract for preview, apply, status and undo. Return opaque resource references and geometry by default. Manual controls remain available if the agent disconnects.

For offline layout preview, pass a bounded, single-project request to `--preview-layout`. Return deterministic geometry and an unapproved proposal, with no catalogue reads, UI, network or live window operations. Verify the result against the local parser and test rejection of malformed, duplicate, unexpected, oversized and out-of-scope inputs. Only the native review can validate the current project, revision and permissions.

Offer **Kopiera layoutunderlag…** for the active workspace. Preview the exact six fields, including a fixed example for 26/37/37 and integer usable dimensions. Keep names, window data, display IDs, histories and paths out. Require explicit permission before copying. Repeat catalogue, project, revision, visit and display checks after review. Refuse missing, duplicated, stale or reversed screen geometry, unsafe revisions and dimensions the offline planner rejects. Test cancellation, a failed handoff without retry and equality with the CLI and MCP previews. Never send text to a model.

In the active workspace editor, accept the entire unchanged layout preview produced by the CLI or returned as the MCP tool’s text content. Allow only outer JSON whitespace. Reconstruct the one layout operation with the local workspace, revision and usable size. Require an exact match to the complete regenerated bytes, including approval flags and geometry, before passing the regenerated proposal through the same local review as a standalone proposal. Reject stale or altered output, extra or duplicate keys and a mismatched display size. Recheck the captured screen before and after consent, even when replacing a saved template leaves the effective layout unchanged. A valid preview conveys no approval or display ID. Keep the catalogue-wide editor and machine interface unchanged.

Without arguments, the standalone MCP process must expose only the single-project schema and layout preview. For the common input range require identical preview JSON to the CLI. Test initialization, ordinary requests and silent notifications over pipes. Refuse ambiguous objects, unadvertised tools and unsafe numeric inputs without echoing arguments. Bound framing, nesting and retained request IDs. Disconnect cleanly after the last supported request. The process must have no facility to inspect the installed catalogue, approve changes, control windows or start a network service. This subset covers offline planning only. Apply, status and undo through an external agent still require scoped authorization.

Only an explicit `--context` may add the [paired exchange](../context-mcp.md). It lets a client read one locally approved handoff and queue one plan. Treat the pairing code as an endpoint identifier, never as proof of which assistant is connected. Share nothing before the user has reviewed the exact text. Queueing must have no effect on windows or workspaces. Require a separate local review and approval of the plan. Test expiry, revocation, replay, invalid plans and changed scope or state. This mode must not add catalogue access, desktop control, a network service or a remote apply operation. Track its status in the [delivery plan](../delivery/context-plan.md).

**AI-08** Users can capture selected windows locally, review restorable references, add, edit or remove project documents, tab lists and conversation links, then verify the next preview. Mark missing or unsupported resources. Forgetting a reference leaves the original file or conversation intact.

An already linked, unpinned Word window can supply the active project’s document reference. Ask before reading document addresses. Verify Word’s installation, sole running process and the original visible handle. Reject hidden, ambiguous or nonlocal documents. Review the exact proposed and previous paths before saving. Keep the file pinned, then recheck the catalogue revision, project, visit, display, link, executable, permission, unique match and file identity. Refuse stale consent, uncertain ownership, aliasing and replacement. If another workspace already lists the document, offer a separate visit. Never silently transfer a link. Preserve files, open windows, browser links, conversation and adjacent projects. Test cancellation on each side of the address lookup, restart, stale evidence, failure and a fresh review after a cancelled attempt. Keep paths out of AI exports.

When remembering a new Word document, save only its local reference after confirming both the exact Word window and its workspace binding. Reload and verify the new reference alongside the original tabs and conversation link. With the box unchecked, keep the old reference. Preserve the document on disk and keep paths out of AI exports in both cases.

Only after local approval of a selected document, check the exact reference before switching. Omitted documents, cancellation and **Byt utan att öppna** require no file lookup. Distinguish an absent file in a verified folder from uncertain availability. In either case present the narrower plan for a second decision. Continue only on explicit approval, preserving the original Edge selection, layout choice and saved reference. Verify visit, catalogue, display and permission around the check and after review. Test changed scope, cancellation and inaccessible or linked files. A metadata result never replaces the ordinary Word checks.

**AI-09** Require explicit agent grants by project and action. Preview access alone cannot apply changes. Revocation blocks pending actions. Reject arbitrary scripts and treat resource content as data. Keep each authorised context separate. Never leak other scopes through search, suggestions, responses, errors or logs. Never log secrets.

**AI-10** Bind each plan to its project, caller, operations and observed state. One apply may have effects at most once. Return the prior result on an authorised retry. If state changes before execution, return a stale result and prepare a fresh preview. Never silently expand the original action set. Recheck before each delayed action. After an interrupted apply, reconcile observed outcomes before doing anything else. If an effect cannot be verified, report uncertainty and never replay it automatically.

## AI configuration of all settings

**Version 1 is in progress.** It targets project creation, renaming, layout selection and removal, with a local preview, approval and undo. The following criteria apply to every current and future Reprise setting.

**CFG-01** A person or authorised agent can discover and propose changes to every setting through one versioned interface. Each setting declares a stable key, type, scope, permitted values, default or reset behaviour and sensitivity. Cover global, project and display settings, including shortcuts, dial appearance, zones, app routing, learning and privacy. A new setting requires a coverage check before release.

Support `saveTemplate` and `forgetTemplate` in both proposal scopes. These actions change only the saved list. Manual list edits must produce identical results. Reject extra fields, stale revisions, a thirteenth entry and removal without the exact stored name. Show the previous and proposed grid on replacement. Prove cancellation, reload and undo with a workspace default and a screen override sharing the same name. Export only the saved count. Preserve every in-use copy even when its saved entry disappears.

For `project.dragModifier`, compare a manual selection to an approved `preferences` proposal for every allowed value. Require the exact old and new labels in review, persistence on reopen, unchanged neighbouring workspaces and a separate undo test. An unknown value, wrong type, stale revision, out-of-scope change or attempt to enable learning must reject the entire proposal.

For `project.display`, support the exact alias `current` with `zones` and `clearZones`. Bind the screen locally when the user opens the menu for review. Keep its identity out of the export. Show the selected display locally, explain when a display override masks the proposed project default and preview the effective grid for one affected existing project. Require the same unambiguous screen, usable bounds and display generation at approval. Exercise both scopes, unchanged defaults and other displays, missing or duplicate displays, stale proposals, cancelled effects within a batch, restart and undo.

In the active workspace proposal editor, enter `26/37/37` directly or type a full layout command. Offer these local shortcuts only with a captured display. Use the same review, replacement warning and undo as a layout entered through search. Preserve a malformed draft for correction. Reject a changed display, revision or workspace visit. Keep ordinary proposal JSON unchanged for strict validation. Never interpret shorthand in the catalogue-wide editor or in the machine proposal format.

Accept `Spara mall 26/37/37 som Skrivrum` through search, active workspace review and offline preview. Retain the saved-list scope in the footer, proposal, numbered review and import. Disallow the display modifier `här` on this command. A malformed command cannot silently open a workspace. Keep explicit workspace selection available. A second Return never confirms a template replacement.

**CFG-02** Manual edits and AI proposals use the same validation, conflict checks and save operation. Accept only declared operations on permitted targets. Reject the entire request on an unknown version, duplicate or unexpected field, invalid value or ambiguous target. Agents receive no database access and cannot supply SQL, scripts or executable instructions.

**CFG-03** Show a local before and after preview with scope, affected projects, conflicts and removal consequences. Preview has no effects. Require explicit human approval of the exact proposal before applying any agent change, including undo. Recheck permissions and revision at apply time under AI-09 and AI-10. Cancellation, changed proposals and revoked grants leave settings unchanged. Configuration cannot switch workspaces or change live windows. Reject removal of an active project or one with attached windows.

**CFG-04** Manual configuration and the entire review, apply and undo flow work offline without a model. By default no private content leaves the Mac. Show exactly what a user would share before exporting any settings, including project names. Use scoped references for sensitive resources. Keep secrets out of proposals, exports and logs. Provide a single-workspace export and review separately from whole-catalogue operations. At a fixed revision, edits to unrelated projects must not affect a scoped export. Reject every out-of-scope operation before applying a scoped proposal, including operations whose net effect cancels out. An agent cannot approve its own access, grant macOS permissions or bypass local consent for learning or sharing.

**CFG-05** Store settings in a private local SQLite database with a versioned schema and typed records. Persist project IDs, names, order, symbols, layouts and active selection together. Start at revision 1. Each accepted batch compares its expected revision and advances it exactly once in the same transaction. After a conflict or interruption, reload and verify the committed state. Never silently overwrite a newer edit or report a partial batch as saved.

**CFG-06** When SQLite is absent, validate and import an existing `projects.json` once. Preserve all fields and leave the source untouched. Verify the database before publishing it. Once present, SQLite is authoritative. Fail visibly on unsafe storage, corruption or an unsupported version. Create defaults only when both sources are confirmed absent.

**CFG-07** Undo the last approved settings batch as a new revision. Restore stable IDs and earlier values without overwriting subsequent edits or reinstating revoked access. Refuse stale undo and explain why. Removing or restoring project settings never deletes files, conversations or browser profiles.

## Proposed defaults and future connections

Start with 30/40/30 for three windows on a wide display. Suggest a preference after three comparable adjustments to the same proportions in separate visits with the same window roles, project and display configuration. Both are tunable proposals. Future optional connectors could resolve project IDs through a project manager and retrieve explicitly linked context from a knowledge base. Neither service is required. No automatic writes to either service.

## Synthetic verification

1. Compare two previews for A. Apply one, manually move a window, replay that apply and try the other stale plan. Neither may move the window or open anything. A fresh recall must reuse A's windows and preserve B. Interrupt a launch after one window opens, restart, retry and verify there is still only one window.
2. After an older 30/40/30 adjustment, approve 25/50/25. Recall A and verify approval wins. Manually change to 20/60/20, then use Hyper + 3 once. Recall must restore 20/60/20 and cite the manual adjustment. Pin 25/50/25, repeat the adjustment and verify the pin wins on recall.
3. Try an ambiguous alias, a forbidden B lookup and a preview-only apply. Verify zero actions and no B identifiers or synthetic secrets in responses or logs. Add an inaccessible project with the same alias as A. A's result must be unchanged.
