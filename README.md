# Reprise

**Return to a project with its windows, documents and conversations where you left them.**

Reprise is a proposed native macOS productivity app. A radial dial selects a project, drag targets place windows, and an agent can recall the same workspace from an ordinary sentence. One local model of the workspace serves all three interactions.

**Status · criteria in review.** This repository contains the product brief, acceptance tests and delivery plan. No app is built, installed or authorised. Hardware and application compatibility are open questions.

## Start here

| Question | Read |
| --- | --- |
| What has to work before we commit to a build? | [Product criteria and decision points](docs/criteria/README.md) |
| What happens to Edge, Word and ChatGPT when I switch projects? | [Workspaces and sessions](docs/criteria/workspaces.md) |
| How do I select a project and drop windows into place? | [Radial dial and zones](docs/criteria/interaction.md) |
| How does Reprise remember, learn and respond to an agent? | [Project recall and learning](docs/criteria/intelligence.md) |
| Where will a new app, action or connector fit? | [Proposed architecture](docs/architecture.md) |
| What can a single agent verify in one task? | [First work items](docs/delivery/work-items.md) · [Contributor instructions](AGENTS.md) |

## Inspiration and credit

Reprise starts in an independent repository. The following projects informed the technical questions and deserve explicit credit.

- [Plonk](https://github.com/ostapondo/Plonk) by **ostapondo** (MIT). Its [display-specific drag zones](https://github.com/ostapondo/Plonk/blob/aae06f2fcab0f0b044f8de0ebdacb9a6b66e90b3/docs/zones.md#L20-L24), saved layouts and agent tools inspired the relationship between manual placement and agent control. Its [handling of already-running apps](https://github.com/ostapondo/Plonk/blob/aae06f2fcab0f0b044f8de0ebdacb9a6b66e90b3/App/Sources/plonk/WorkspaceLauncher.swift#L74-L84) motivated a separate test for opening a missing project window.
- [Lattices](https://github.com/lattices-dev/lattices) by **Arach Tchoupani and contributors** (MIT). Its [workspace layers](https://github.com/lattices-dev/lattices/blob/155904e862112113643800ed918539a06758c9f4/docs/layers.md#L43-L50) and [checks before delayed operations](https://github.com/lattices-dev/lattices/blob/155904e862112113643800ed918539a06758c9f4/swift/Sources/LatticesWorkspaceCore/LayerOperationCoordinator.swift#L83-L99) informed tests for window identity and interrupted switches.

Behavioural references include [Rotara](https://getrotara.app/guide/workspaces) for project-local windows, [PowerToys FancyZones](https://learn.microsoft.com/en-us/windows/powertoys/fancyzones) for dragging into zones and [Moom](https://manytricks.com/moom/help/snap.html) for reusing layouts as drop targets. Reprise will have its own implementation, visual design and assets.

### Local reference material

On the authoring Mac, `resources/Plonk/` and `resources/lattices/` contain regular files from the revisions linked above, retrieved on 2026-12-27. The snapshots retain upstream licences. They omit Git history and symlinks. The entire `resources/` directory is ignored. A clean checkout must work without it. Keep these sources outside all builds, indexes used by agents at runtime and release packages.
