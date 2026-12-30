# Reprise

**Return to a project with its windows, documents and conversations where you left them.**

Reprise is a native macOS project in early development. The aim is to select a project on a dial, drag windows into zones, or ask an agent to restore a workspace. The same local rules should govern all three paths.

**Development in progress. No supported binary release.** Reprise builds as a menu bar app. Open the Krans dial, point at a project to see its apps fan out, and select the project or one of its windows to switch. Hold Shift during a drag to preview drop zones. The menu operates windows and workspaces, and lasting choices are in **Inställningar…**. Choose the drag keys for each workspace there in **Layout** under **Zoner vid dragning**. In search, type `Spara layout 26/37/37 som Fördelning` to preview a new default for the current workspace. For later use, type `Spara mall 26/37/37 som Skrivrum` or select **Spara bara som mall** in **Anpassa zoner…**. This leaves the current layout in place. **Fönsterlägen** saves and restores linked window positions across displays during the current session. The project catalogue lives in local SQLite. Under **Inställningar → AI**, review a proposal for the active project or type `26/37/37` directly in that editor. Choose **Alla arbetsytor** for a catalogue-wide JSON proposal. Both paths use local approval and undo. Reprise does not contact a model itself.

**Inställningar…** covers shortcuts, workspaces, theme presets and one optional macOS animation setting. That setting is global for your account and changes only after confirmation. You can also cycle through workspace windows, share a window between chosen workspaces and split columns independently. See [workflow and settings](docs/workflow-settings.md) for use and limits. Read the [native guide and limits](docs/delivery/native.md) and [feasibility results](docs/delivery/phase-zero.md).

Read the [security and data handling notes](SECURITY.md) and [release blockers](docs/delivery/release-review.md) before granting any access. A full desktop permission may expose all of your data. Start with the unprivileged dial in a test account.

## Try it locally

Use a Mac with full Xcode, Swift 6.2 or newer and a macOS SDK. The standalone Command Line Tools may lack the SwiftUI macros used by the app. The deployment target is macOS 14. The [core tests](Tests/RepriseCoreTests) use synthetic projects by default. No downloaded reference project is required.

```sh
Scripts/check-source.sh
open artifacts/Reprise.app
```

Hyper combines Control, Option, Shift and Command. The shortcuts below are defaults and can be changed in **Inställningar…**. Press Control + Command + K or Hyper + K to open Krans. Highlight a project and press R for review or Return to switch. Hyper + E opens the searchable list. Type just `26/37/37` for a one-time arrangement of the active workspace or `Studio 26/37/37` to review Studio with those widths. Type `Spara layout här 26/37/37` to save those widths for one display. Press Hyper + G, choose a numbered zone and press Return to place the focused window. Hyper + Z undoes the placement. Link a focused window with Hyper + W. Repeat on another project. Press Hyper + B to switch back and forth. Hyper + Tab moves between windows on the active workspace. Accessibility permission is required for cross-app window control. Reprise hides an app when it can account for all its windows on one workspace. For shared apps it minimizes individual windows to the Dock, which can still animate. Live links last until you quit. Linking an eligible app with one window also [saves a rule](docs/restore-links.md) that can relink it after a restart. For a saved document, try **Återkoppla öppet Word-dokument…** after restarting. For a dedicated Edge process launched by this build, choose the original workspace, select its single visible browser window and use **Återkoppla Edge-fönstret…**. Reprise asks twice and keeps the open tabs. A recovered session never receives saved links. Profile continuity cannot establish account identity. Ambiguous matches are refused.

For an assistant integration, run `swift run Reprise --configuration-schema` to print the supported settings and operations as JSON without reading a project, opening the UI or requesting desktop access. For a one-off geometry preview using only supplied data, see [offline layout planning](docs/delivery/native.md#offline-layout-planning) and the [approval flow](docs/delivery/native.md#configure-with-an-assistant). The separate [read-only MCP helper](docs/delivery/native.md#local-mcp-helper) provides the single-project schema and offline layout previews over standard input and output. It has no access to the project catalogue or desktop controls.

Started with `--context`, the same helper can also [exchange a window plan with Reprise](docs/context-mcp.md). You enter a pairing code, approve the exact text to share and later review the plan. A queued plan changes nothing until you approve it in Reprise. Use this only with a client you trust. The [delivery plan](docs/delivery/context-plan.md) tracks what remains to be verified.

[Compare the original dial designs](Design/dials.html) in a browser after checking out the repository. Click a project or use the arrow keys and Return after focusing a sector. Compare 3, 6, 8 or 12 workspaces in colour or greyscale. These Swedish sketches use invented projects and have no control over your desktop.

[RepriseCore](Sources/RepriseCore) owns the model. [RepriseProbe](Sources/RepriseProbe) contains separate experiments that open temporary windows. Run them only in a test session using the [probe instructions](docs/delivery/phase-zero.md#reproduce).

## Start here

| Question | Read |
| --- | --- |
| What has to work before we commit to a build? | [Product criteria and decision points](docs/criteria/README.md) |
| What happens to Edge, Word and ChatGPT when I switch projects? | [Workspaces and sessions](docs/criteria/workspaces.md) |
| How do I select a project and drop windows into place? | [Radial dial and zones](docs/criteria/interaction.md) |
| What does a new user meet at the first start? | [The guide for a new user](docs/first-run.md) |
| What can I customize, share or reopen? | [Workflow and settings](docs/workflow-settings.md) |
| How does Reprise remember, learn and respond to an agent? | [Project recall and learning](docs/criteria/intelligence.md) |
| Where will a new app, action or connector fit? | [Proposed architecture](docs/architecture.md) |
| What can a single agent verify in one task? | [First work items](docs/delivery/work-items.md) · [Contributor instructions](AGENTS.md) |

## Licence

Reprise source code and documentation are available under the [MIT License](LICENSE). The external projects credited below retain their respective licences.

## Inspiration and credit

Reprise starts in an independent repository. The following projects informed the technical questions and deserve explicit credit.

- [Plonk](https://github.com/ostapondo/Plonk) by **ostapondo** (MIT). Its [display-specific drag zones](https://github.com/ostapondo/Plonk/blob/aae06f2fcab0f0b044f8de0ebdacb9a6b66e90b3/docs/zones.md#L20-L24), saved layouts and agent tools inspired the relationship between manual placement and agent control. Its [handling of already-running apps](https://github.com/ostapondo/Plonk/blob/aae06f2fcab0f0b044f8de0ebdacb9a6b66e90b3/App/Sources/plonk/WorkspaceLauncher.swift#L74-L84) motivated a separate test for opening a missing project window.
- [Lattices](https://github.com/lattices-dev/lattices) by **Arach Tchoupani and contributors** (MIT). Its [workspace layers](https://github.com/lattices-dev/lattices/blob/155904e862112113643800ed918539a06758c9f4/docs/layers.md#L43-L50) and [checks before delayed operations](https://github.com/lattices-dev/lattices/blob/155904e862112113643800ed918539a06758c9f4/swift/Sources/LatticesWorkspaceCore/LayerOperationCoordinator.swift#L83-L99) informed tests for window identity and interrupted switches.

Behavioural references include [Rotara](https://getrotara.app/guide/workspaces) for project-local windows, [PowerToys FancyZones](https://learn.microsoft.com/en-us/windows/powertoys/fancyzones) for dragging into zones and [Moom](https://manytricks.com/moom/help/snap.html) for reusing layouts as drop targets. Reprise will have its own implementation, visual design and assets.

### Local reference material

On the authoring Mac, `resources/Plonk/` and `resources/lattices/` contain regular files from the revisions linked above, retrieved on 2026-12-27. The snapshots retain upstream licences. They omit Git history and symlinks. The entire `resources/` directory is ignored. A clean checkout must work without it. Keep these sources outside all builds, indexes used by agents at runtime and release packages.
