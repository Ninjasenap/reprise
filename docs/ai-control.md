# Assistant control

A local AI client can switch workspace, create and change workspaces, link apps, place windows in zones and change settings. This is a separate mode of `reprise-mcp`. It replaces neither the offline tools nor the [paired context](context-mcp.md).

## Decision

Henrik asked for this on 2026-12-29:

> Tanken är att jag ska kunna säga att jag ska jobba med något, och då tar AI fram rätt appar i en workspace, eller byter till en redan färdig workspace. Dessutom kan det till och med bli automatiskt med agenter

> Ai ska ju kunna placera ut fönster, bygga zonfördelningar - allt ska vara konfigurerbart med AI.

It replaces the earlier rule against AI switching without a review, for this mode only. Paired context and pasted plans still need approval.

## Path of a request

1. The client starts `Reprise.app/Contents/Helpers/reprise-mcp --control` and talks MCP over stdio.
2. The helper sends one line of JSON to `~/Library/Application Support/Reprise/Control/control.sock` and waits for one line back. It has no other access.
3. The app parses the request again, checks it against the current state and decides whether to act, ask or refuse.

The app listens only while **Inställningar → AI → Låt AI styra Reprise** is on. It is off by default. The folder has mode 0700 and the socket 0600, and both ends check that the peer has the same user. Nothing listens on the network.

- A request must arrive as one line within three seconds, and the reply must be read within three seconds. The app takes eight requests at a time and tells a further client that nothing was changed.
- A lock file, `control.lock`, beside the socket keeps a second copy of the app from replacing a live socket.
- A blank line is skipped, and an unreadable or oversize line gets an error reply. The session goes on, since a client loses every tool when the helper ends.
- The helper offers the protocol revisions 2025-11-25, 2025-06-18 and 2024-11-05. It does not offer 2025-03-26, which requires batches.
- `reprise_arrange_workspace`, `reprise_configure` and `reprise_undo` are marked as able to remove or replace something, so a client may ask before it calls them. `reprise_switch_workspace` is not.

## Tools

| Tool | Effect |
| --- | --- |
| `reprise_status` | Workspaces, linked apps, zones, screens, settings and the outcome of the latest request |
| `reprise_windows` | The active workspace's zones and the visible windows, with real sizes and places |
| `reprise_find_apps` | Installed or running apps that can be linked |
| `reprise_switch_workspace` | Switches, with the same steps as the menu |
| `reprise_arrange_workspace` | Creates or changes a workspace: layout, apps, zones, a certain window, apps to unlink. The reply says where the windows ended up |
| `reprise_configure` | The operations in the [settings schema](workflow-settings.md) and three general switches |
| `reprise_undo` | Takes back the latest change by an assistant, except what the user has changed since |

## When Reprise asks

Every change states `requested_by`. With `user`, it happens at once. With `agent`, the user's choice applies:

| Choice | An agent's own idea |
| --- | --- |
| Fråga alltid mig | A question in Reprise |
| Fråga, men gör det direkt när datorn är orörd (default) | At once after two minutes without input, unless a call or film keeps the display awake. Otherwise a question |
| Gör det alltid direkt | At once |

Removing a workspace always needs a yes in Reprise. A question expires after 90 seconds without any change. After a no, the same suggestion from an agent is refused for ten minutes. An assistant cannot change these choices.

## Links

An assistant links apps by the same rules as a drag in Krans. In the active workspace, an app counts as linked only with a window in view:

- A minimized or hidden window is brought out first. If that fails, a new link is taken back and the reply says so.
- An app that is running without any window is asked for one. If none is ready within six seconds, Reprise looks for another fifteen while the user stays in the workspace. After that a new link is taken back. Reprise shows a notice, and `reprise_status` reports it.
- An app that does not answer, or has its windows on another Space, is never asked for a new window.
- Finder is never asked for a window and never opened, since a request to open it makes a new window. The reply says that it has no window open. Reprise looks for fifteen seconds for one that the user opens, and then takes a new link back.
- A closed app is saved and opened.

Menu bar apps (`LSUIElement`), such as OpenClaw, are found while they have a place in the Dock or if they are already linked. Their links are saved like others. An app that cannot be saved, because it lies outside the application folders, has several installed copies or lacks an accepted signature, is linked until Reprise quits, and the reply says so. It has to be running with a window. Which folders and signatures are accepted is described under [what is saved](restore-links.md#what-is-saved). An ad hoc or locally signed app in an application folder, such as a web app from Edge, is saved.

In a workspace that is not shown, only the link is made. Its window appears at the switch. Undoing an unlink follows the same rules.

## Finding apps

`reprise_find_apps` and `reprise_arrange_workspace` look in the same places:

- `/Applications`, `~/Applications` and `/System/Applications`, two levels of subfolders down
- `/System/Volumes/Preboot/Cryptexes/App/System/Applications`, where macOS keeps Safari. The link at `/Applications/Safari.app` leads there and is followed. No other link is followed, and the app is listed at its real place.
- `/System/Library/CoreServices/Applications`, and Finder alone from `/System/Library/CoreServices`. The roughly one hundred helpers beside Finder are not listed.
- every running app with a place in the Dock, wherever it is installed

An app is chosen by its bundle identifier or by a name. The identifier is tried first and always selects one app. Then comes exactly the name that Reprise lists, then the name that macOS shows or the name of the bundle file, and last a part of any of them. At each step, a name that fits several apps is refused, and the reply names them.

Two installed apps can show the same name, as two web apps from one site do. Reprise then lists each of them by the name of its bundle file, if those names differ. The name that they share still finds them, and the reply to such a request names both. If names in that reply are still the same, the bundle identifier follows each of them.

`reprise_find_apps` adds "kan bara kopplas tills Reprise avslutas" to a running app outside the folders where a link can be saved. That note goes by the folder alone. An app in a folder whose signature cannot be confirmed is also linked only until Reprise quits if it is running, and is refused if it is closed. The reply to the arrangement says which.

## Windows and zones

`reprise_windows` exists so that an agent never has to measure or move windows with scripts. Reprise does not know about such moves and takes them back at the next switch.

- Zones are numbered level by level: first the top zone of every column, then the second zone of the columns that have one. The tool also gives column and row.
- A window number lets several windows of one app have a zone each. Only one zone per app is saved, so after a restart the others need a new choice.
- Apps can share a zone. The one named first ends up in front.
- After a new layout, all linked windows in the workspace are placed again. If the number of zones in any column has changed, apps that were not mentioned have no zone. Reprise does not guess one. The reply names them.
- A window that does not take its zone's size is reported with both sizes. Many apps have a minimum size.

## Limits

- Reprise cannot verify `requested_by`. It relies on what the client states.
- Any program that the user runs can use the socket while the mode is on.
- An assistant sees workspace names, linked apps, zones, screen sizes, names of installed and running apps, and the place of visible windows. It sees no window titles or content, and cannot close windows or apps. The client sends what it reads to its own service.
- One undo step, kept until Reprise quits.
- Themes and keyboard shortcuts are not available to assistants yet.
- Only clients on the same Mac, except through an OpenClaw node. ChatGPT, Claude and Gemini on the web or a phone need a remote server, which does not exist.

## Clients

`COMMAND` is the absolute path to the helper in the installed app.

| Client | Configuration |
| --- | --- |
| Claude desktop | `mcpServers.reprise` in `claude_desktop_config.json` with `command` and `args: ["--control"]` |
| Claude Code | `claude mcp add --scope user reprise -- COMMAND --control` |
| ChatGPT desktop and Codex | `[mcp_servers.reprise]` in `~/.codex/config.toml` with `command` and `args = ["--control"]` |
| Antigravity | `mcpServers.reprise` in `~/.gemini/config/mcp_config.json` |
| OpenClaw | `nodeHost.mcp.servers.reprise` in `~/.openclaw/openclaw.json` on the Mac, also when the gateway runs on another machine |
| Gemini for Mac | A local MCP server, added in the app |
| OpenClaw with several Macs | See below |

## OpenClaw and several Macs

The other clients start the helper on the Mac they run on, so each controls that Mac only. OpenClaw can run its Gateway on another machine and reach several Macs as nodes. Each Mac then runs its own helper, configured under `nodeHost.mcp.servers` in `~/.openclaw/openclaw.json` on that Mac.

Give the server a name that is unique among the Macs, such as `reprise-laptop` and `reprise-studio`. The agent then sees `reprise-laptop_reprise_status` and `reprise-studio_reprise_status`, and OpenClaw adds the node's name to each description. Reprise needs no change for this. If two Macs share a name, OpenClaw still keeps them apart, but with a 32 character device id in front of each tool name. The longest names are then cut off, and names saved in allow or deny lists stop matching.

A node does not pass on the instructions that the helper gives other clients. The [OpenClaw skill](../Integrations/openclaw/reprise/SKILL.md) carries them, along with setup and how to choose the Mac.

Anyone who can message an agent with these tools can ask it to control Reprise. Deny `reprise*` for agents that other people can reach.

Tested on 2026-12-29 with OpenClaw 2026.12.23 on Linux: one Gateway, two nodes and a synthetic server with the six tool names. With unique and with shared names, all calls reached the intended node. `deny: ["reprise*"]` removed the tools from one agent in both cases. Not tested: two real Macs, or a model choosing between them.

### Publish the skill

ClawHub is OpenClaw's public registry. Publishing reaches other people and needs Henrik's approval and his GitHub sign-in. Everything on ClawHub is licensed MIT-0, which drops the attribution that MIT requires. This applies to the skill's text, not to the app.

Before the first release, assistant control must be in `main`, since the skill links there. There is no ready-made download of the app, and its interface is in Swedish. The skill states both.

```sh
clawhub skill publish Integrations/openclaw/reprise --slug reprise --name Reprise \
  --categories productivity,automation --topics "macos,window-management,workspaces" --dry-run
```

Remove `--dry-run` to publish. A dry run does not check the categories.

## Checks

Unit tests cover parsing, the choice between acting and asking, the socket and the tool list, with synthetic data. They do not show that a real client calls the tools or that real windows move. Record such results separately.
