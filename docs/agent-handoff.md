# Local assistant handoff

A user can ask a chat assistant to choose a workspace and place selected windows. The text travels by copy and paste, or through an opt-in [local MCP helper](context-mcp.md). Both routes use the same format and local approval. Reprise makes no network request for the exchange, and the format has no command, path or URL field.

## Copy and paste

1. Focus a window, open **Mer → Planera fönster med AI** and choose **Välj främsta fönstret…**. Type the label to share. Repeat for up to 12 windows, or skip this step to only switch workspace. Reprise reads no window titles and does not search for other windows.
2. Check **Arbetsytor som delas**. Only the active workspace is selected by default. Add others if the assistant should be able to switch to them. At least one must remain selected.
3. Choose **Kopiera underlag…**, review the listed workspaces, labels and exact text, and copy it. Paste it into ChatGPT, Claude or Gemini with the goal.
4. Within 15 minutes, choose **Klistra in plan…** and paste the JSON reply. Review the workspace, screen, layout, zones and omitted windows. The preview marks a proposed layout as temporary.
5. Approve. Reprise switches if necessary, places every window in the plan and then links them to the workspace. A plan without windows only switches. If its workspace is already active, Reprise says so and changes nothing.

## Paired local MCP

This route requires a trusted client that runs `reprise-mcp --context`. The helper without arguments stays offline and cannot take part.

1. Select windows and workspaces as in steps 1 and 2 above.
2. Ask the assistant to call `reprise_pair`. Choose **Dela med lokal MCP-klient…** and enter the 16-character code. The code identifies an endpoint. It does not prove which client or assistant is behind it.
3. Review the exact text and choose **Dela**. Nothing is shared before this. The client and its AI service can read and keep the text.
4. The assistant reads the handoff and queues one plan with `reprise_propose`. Queueing changes nothing, and Reprise does not fetch the plan automatically.
5. Choose **Hämta förslag**, review the plan and choose **Genomför** to apply it. Cancelling keeps the fetched plan available while the share is valid.

The pairing lasts 15 minutes from `reprise_pair`, and the handoff 15 minutes from when Reprise prepares the text. The earlier limit applies until the plan is fetched. **Återkalla MCP-delning** ends the share sooner but cannot recall text already read. An invalid plan also ends it, so a new code is needed. Only one handoff can be outstanding, so a new copy replaces an MCP share and the reverse.

The [delivery plan](delivery/context-plan.md) tracks implementation and acceptance.

## Version 1 format

The context contains `version`, `token`, `expires` (Unix seconds), `projects` (`id`, `name`, `layout`, `rows`, `heights`, `zoneCount`) and `windows` (`id`, `label`), which can be empty. `layout` lists the column widths. `heights` lists each column from top to bottom, such as `30/70|100|20/30/50`. `rows` is the largest number of zones in any column. Only the selected workspaces are included, and the assistant can choose only among them. IDs are random. Project IDs are new for each handoff. Window IDs last as long as the selection.

The reply has these required fields:

```json
{"version":1,"token":"<token>","project":"<project id>","windows":[{"id":"<window id>","zone":1}]}
```

Zones start at 1 and run row by row from the top, left to right, skipping columns without that row. With the heights above, zones 1 to 3 are the top zones of the three columns, zone 4 is the second in column 1, and zones 5 and 6 are the second and third in column 3. Each window and zone may appear once. `windows` can be empty for a plan that only switches workspace.

A reply that places at least one window can add one optional field with a layout for that placement only:

```json
"layout":{"widths":"40/60","heights":"30/70|100"}
```

Both strings are required and must use this exact form, without spaces. The limits are those of `ZoneTemplate`: 2 to 6 columns, 1 to 6 zones per column, at most 12 zones and at least 10 percent each. Zone numbers then refer to the proposed layout. If the percentages match the saved layout, the saved layout is used. Unknown or duplicate fields, unknown IDs, invalid zones and replies over 16 KiB are rejected.

## Safety rules

- The workspace selection is kept in memory only. It resets to the active workspace after a switch or when a selected workspace is removed. New workspaces are never added automatically.
- Any change to the workspace selection invalidates the previous handoff, even if the change is reversed. Changes from an outdated menu or during a dialog are rejected. Text already copied or read by a client cannot be recalled.
- A handoff works once. It is consumed immediately before the first effect, even if a later step fails. Cancelling the preview or pasting malformed JSON does not consume it. An invalid plan fetched over MCP ends the share.
- A changed catalogue, workspace visit, selection, screen or usable area makes the handoff stale. Changing Space between copy and paste is allowed.
- The saved layout must match the handoff exactly, including heights, at preview, before the first effect and before each placement. This also applies when the plan proposes its own layout.
- A proposed layout is never saved. Later arrangements, zone choices and shared-window zones keep using the saved layout, so a shared window can overlap a temporary zone. Window cycling depends on links, not on layouts.
- Windows already linked to any workspace are rejected, as are the windows of a project's own Edge. Ordinary Edge windows can be included.
- Every window must be unambiguously visible with the frame shown at preview. New clicks stop placement.
- Links are added only after all placements succeed. A failed batch attempts to restore the frames and links nothing. The workspace switch is not reversed.
- **Ångra placering** restores frames, not links or the previous workspace.

## Integration

Call `addAgentMenu(to:)` from `menuNeedsUpdate`, after the early return for an ongoing opening. The hook reads the front window again, so it adds one focus lookup when the menu opens. The live operations are in the final extension of `Desktop.swift` because they need its private window group and placement history.

## Verification

Synthetic tests cover the format, independent splits, switch-only plans, proposed layouts, expiry, one-time use, stale state, selection changes and ownership rules. Run these checks on a Mac with permission to control windows:

1. Hand off two unlinked windows to another workspace. Verify the switch, zones and links, then undo the placement.
2. Move or close a selected window during preview. Verify that nothing changes.
3. Select a linked window and a window from **Öppna arbetsytans eget Edge-fönster**. Verify that both are refused.
4. Paste an approved reply again. Verify that it is refused.
5. Click during placement. Verify that no windows are linked and that the result asks for a check of the frames.
6. Copy a handoff without selected windows and approve a switch. Verify that the preview comes first and that no new windows are linked.
7. Approve a proposed layout. Verify the zones, then check that the saved layout of the workspace is unchanged.
8. Copy with the default selection. Verify that only the active workspace appears in the summary and JSON. Add another workspace and verify that **Klistra in plan…** is disabled until you copy again, and that both names then appear.
9. Pair a local MCP client, share a handoff and choose **Hämta förslag** before and after a plan is submitted. Cancel the review and verify that nothing changes, then reopen and approve it.
10. Share again, then revoke, switch workspace, change the selection and quit in separate runs. Verify each time that the client can no longer read the handoff.
