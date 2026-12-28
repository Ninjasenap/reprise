# Reprise product criteria

**Phase 0 is in progress.** These criteria define the target behaviour. See the [evidence and open questions](../delivery/phase-zero.md) for what has been tested.

## One ordinary interruption

A writer is editing a Word document with three Edge tabs and a ChatGPT conversation open. The writer picks project B on the dial. B needs the same three applications, with different content. The writer adjusts one window by dragging it into a zone. Returning to A brings back the original tab, chat, unsaved text, window positions and focus. A second request to open A creates no duplicates.

Later he asks “Ta fram fönster för att jag ska kunna jobba med projekt A”. Reprise reuses live windows, opens missing resources it can identify and explains any exceptions. The user can do the same from the app with no agent connected.

## What counts as success

| Capability | Observable result | Detailed checks |
| --- | --- | --- |
| Project workspaces | Switch A → B → A without a single window, edit or focus change leaking into another project. | [WS-01 through WS-11](workspaces.md) |
| Workspace dial | One deliberate gesture selects the right workspace. Cancelling leaves the desktop untouched. The same control can later present shortcuts. | [DIAL-01 through DIAL-05](interaction.md) |
| Manual placement | Drag with a modifier to place one window. Use a layout shortcut to arrange a group. One undo reverses the placement. | [ZONE-01 through ZONE-06](interaction.md) |
| Recall and learning | Resume the saved arrangement per project and screen setup. The agent can explain its choices, respect a correction and recover from an interrupted request. | [AI-01 through AI-10](intelligence.md) |
| AI configuration | Every setting can be changed manually or proposed by an authorised agent. Review and undo approved changes locally. SQLite preserves settings across restarts. | [CFG-01 through CFG-07](intelligence.md#ai-configuration-of-all-settings) |
| Workflow and settings | Customize shortcuts and appearance, share selected windows and control optional system changes explicitly. | [Proposed targets](workflow-settings.md) · [current behaviour](../workflow-settings.md) |
| Release quality | Reproduce the build from clean source, assess data access and recovery, verify the binary and document independent findings against the tested revision. | [Final release checks](../delivery/release-review.md) |

The first configuration work covers project creation, renaming, layout changes and removal. Preview, approval, undo and SQLite migration are in progress. See the [configuration work items](../delivery/work-items.md#configuration-checks) for the remaining coverage.

The current source already departs from some earlier rules, including those on window sharing and system animation settings. The [proposed amendments](workflow-settings.md#changes-to-earlier-criteria) list the affected criteria. Implemented code does not mean that a criterion has been accepted or met.

## What “separate” means

A **project** stores the intended resources. A **workspace** is its live set of windows. A **session** includes app state such as the active profile and account. A window that looks independent can still share storage or a process.

For each app, record separate results for independent windows, reopening the right content, profile or account separation, and closing locally. A shared login is acceptable only for a project that permits one. Sharing one window, or using the same Edge profile in several workspaces, provides no account separation. A fallback must be visible and chosen. A required isolation level that cannot be met blocks that operation. Do not describe a browser fallback as native app support.

## Feasibility decision

Start with two disposable projects and the [smallest tests](../delivery/work-items.md). Validate the hardest boundaries before investing in a full interface. Continue only on demonstrated capabilities. If one app cannot provide the requested independence, present the exact limitation and the smallest tested alternative for a decision. A partial result stays partial.

The product target is one native Mac app, written independently using Swift. The core flow must work without another window manager, a cloud service or a model. Key assignments, suggested layout proportions outside the initial wide-screen example and candidate module names are adjustable. Compatibility on the target Mac still needs live testing.
