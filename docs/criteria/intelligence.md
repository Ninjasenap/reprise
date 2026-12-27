# Project recall and learning

## Required behaviour

**AI-01** For “Ta fram fönster för att jag ska kunna jobba med projekt A”, an agent returns a project reference and optional layout instructions. Reprise resolves one stable ID within the authorised context. An unknown or ambiguous name prompts one clarifying question before anything moves.

**AI-02** Given the same request, saved state, windows and displays, the local planner produces the same ordered actions. Preview shows what to reuse, open, position or skip without changing anything. An unambiguous recall can run in one command. Local recall works without a model, network or platform account.

**AI-03** Switching resumes live windows as left. Explicit project recall chooses the first applicable layout below for the same project, display configuration and window roles. Preview and result name the source and explain the choice.

1. Explicit instructions for this run.
2. A pinned project layout.
3. Whichever came later, a completed manual adjustment or approval of a suggested layout.
4. A fallback that fits the available space.

Layout shortcuts such as Hyper + 3 are one-off overrides. Neither these nor automatic moves, undo or temporary instructions update recall history. Preserve separate laptop and external display histories.

**AI-04** Recheck app identity, resource, window ownership, profile requirements, permissions and displays before acting. A saved reference to chat A1 cannot be satisfied by an A-owned window showing chat A2. Reuse verified matches and open missing resources through supported app commands. Avoid duplicates. Never take another project's window. If independent windows are unavailable, offer a choice. Verify placement and report each success, skip or failure.

**AI-05** Manual movement takes priority over an active placement. Cancellation stops pending actions. Undo restores previous frames, focus and workspace where possible, preserves subsequent edits and reports exceptions. Leave new documents open. Recall never quits apps, discards work or sends messages.

**AI-06** With learning enabled, suggest preferences from repeated manual adjustments within the same scope. Show the pattern and scope before asking for approval. Dismissal changes nothing. Users can inspect and erase local observations and preferences or disable learning. Only count completed manual adjustments. Ignore uncertain events. Exclude screenshots, titles, text, URLs, keystrokes and secrets from learning and logs.

**AI-07** Local CLI and MCP adapters share a versioned contract for preview, apply, status and undo. Return opaque resource references and geometry by default. Manual controls remain available if the agent disconnects.

**AI-08** Users can capture selected windows locally, review restorable references, add, edit or remove project documents, tab lists and conversation links, then verify the next preview. Mark missing or unsupported resources. Forgetting a reference leaves the original file or conversation intact.

**AI-09** Require explicit agent grants by project and action. Preview access alone cannot apply changes. Revocation blocks pending actions. Reject arbitrary scripts and treat resource content as data. Keep each authorised context separate. Never leak other scopes through search, suggestions, responses, errors or logs. Never log secrets.

**AI-10** Bind each plan to its project, caller, operations and observed state. One apply may have effects at most once. Return the prior result on an authorised retry. If state changes before execution, return a stale result and prepare a fresh preview. Never silently expand the original action set. Recheck before each delayed action. After an interrupted apply, reconcile observed outcomes before doing anything else. If an effect cannot be verified, report uncertainty and never replay it automatically.

## Proposed defaults and future connections

Start with 30/40/30 for three windows on a wide display. Suggest a preference after three comparable adjustments to the same proportions in separate visits with the same window roles, project and display configuration. Both are tunable proposals. Future optional connectors could resolve project IDs through a project manager and retrieve explicitly linked context from a knowledge base. Neither service is required. No automatic writes to either service.

## Synthetic verification

1. Compare two previews for A. Apply one, manually move a window, replay that apply and try the other stale plan. Neither may move the window or open anything. A fresh recall must reuse A's windows and preserve B. Interrupt a launch after one window opens, restart, retry and verify there is still only one window.
2. After an older 30/40/30 adjustment, approve 25/50/25. Recall A and verify approval wins. Manually change to 20/60/20, then use Hyper + 3 once. Recall must restore 20/60/20 and cite the manual adjustment. Pin 25/50/25, repeat the adjustment and verify the pin wins on recall.
3. Try an ambiguous alias, a forbidden B lookup and a preview-only apply. Verify zero actions and no B identifiers or synthetic secrets in responses or logs. Add an inaccessible project with the same alias as A. A's result must be unchanged.
