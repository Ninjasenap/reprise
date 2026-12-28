# Proposed architecture

One native Swift app owns project state and macOS window operations. The user can reach the same actions from the menu bar, the dial, a shortcut or an authorised agent. The prototype uses system SQLite for catalogue persistence, the Dock for linked windows and an explicit text exchange for configuration. A live agent transport remains a proposal.

## Boundaries

These are proposed responsibilities. Create packages and directories only as actual code arrives.

| Area | Owns | Verification boundary |
| --- | --- | --- |
| Domain | Projects, workspaces, window roles, session requirements, action types, undo records | Pure Swift tests with invented identifiers |
| Layout | Zone geometry, target selection, display changes, layout precedence | Table tests for usable rectangles, mixed scales, negative origins and rounding |
| Coordinator | Scope grants before lookup, resolve, plan, authorise effects, verify, cancel and undo | Fake windows, delayed callbacks, permission changes and interruptible actions |
| Mac | AppKit overlays and displays, shortcuts, Accessibility, focus and window events | Disposable native windows plus real-device checks |
| App adapters | Edge, Word, ChatGPT and a generic window-only fallback | Independent tests for each app version and capability |
| Interface | Menu bar, workspace dial, zone editor and action previews | Keyboard, pointer, VoiceOver and appearance checks |
| Local store | References, membership, frames, revisions, grant and apply records, opt-in learning | Round trip, migration, deletion and recovery fixtures |
| Integrations | A local command line and MCP, then optional platform connectors | Identical contract tests for every entry point |

The domain and planner take values and return decisions. They never import a model SDK, call macOS window services or contact external services. Adapters translate effects to platform operations. Only the coordinator can request a change. A second controller must never fight a drag already in progress.

## Local configuration boundary

`ConfigurationProposal` accepts a bounded version 1 request. It reuses the same `ProjectBook` operations as the menu and produces immutable before and after values. The user reviews the actual difference. `Desktop` prevents changes to active identity or linked window ownership and commits only the revision reviewed. Undo is another checked transaction. A connector must never obtain a database handle, file path, raw AX access or an approval capability.

`ProjectStore` owns the private directory, migration and path checks. `SQLiteCatalog` binds values into the ordered projects table, versioned project options and singleton state table, validates the schema and logical invariants, compares revisions under a write transaction and checks the result before commit. The live window group, undo stack, pasted proposal and browser data are outside this database.

## How a request travels

1. **Resolve** a user-selected project ID or an agent reference only within the caller’s permitted projects. A display name is a label, never proof of identity.
2. **Observe** displays and eligible live windows. Distinguish application identity, process lifetime, live window and saved resource. Bind the installed app explicitly if identification is ambiguous.
3. **Plan** against a revision of the observed state. Prefer an existing verified resource. Include the intended app, action, workspace, target zone and reason for each step. An unverified required profile blocks opening its data.
4. **Apply** through the appropriate adapter. Record the previous workspace, frames, focus and a local operation ID before any effect. The coordinator distinguishes manual gestures from its own moves. Exclude uncertain events from learning. Recheck the request before every effect, including delayed callbacks.
5. **Verify** actual frames, ownership, focus and resource identity. Return completed, partial, blocked, stale or cancelled with a per-action account and recovery options. A process launch alone does not count as restored content.

## Extension checks

- **New app.** Declare support individually for focusing, opening a new window, restoring resources, verifying profile or account and closing locally. An unsupported capability must have an explicit outcome. Test with two projects sharing the same application.
- **New dial action.** Supply a label, symbol, eligibility rule and typed action. Reuse navigation, cancellation and dispatch. A preview or hover cannot run the action.
- **New AI connector.** Translate a scoped request into the existing commands. Do not give the connector an independent path to Accessibility, shell execution or raw window contents. Removing the connector leaves manual use intact.
- **New data source.** Keep linked records at their source. A project may hold a user-approved reference, such as an external project ID. Partition learning by authorised context, opaque project ID, roles and display configuration. Store only geometry, movement origin and feedback within each partition. Keep project links out of logs, prompts and training observations.

## App identity check

Two app installations can report the same bundle identifier. Use a collision fixture and verify the selected installation before routing a request. Recheck app paths and versions before a live test. Test each operation live before claiming support, even when the app exposes a menu command or a scripting definition.
