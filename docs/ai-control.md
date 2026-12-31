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
- A lock file, `control.lock`, beside the socket keeps a second copy of the app from replacing a live socket. The second copy tells the user that another copy already takes the requests.
- A blank line is skipped, and an unreadable or oversize line gets an error reply. The session goes on, since a client loses every tool when the helper ends.
- The helper offers the protocol revisions 2025-11-25, 2025-06-18 and 2024-11-05. It does not offer 2025-03-26, which requires batches.
- `reprise_arrange_workspace`, `reprise_configure` and `reprise_undo` are marked as able to remove or replace something, so a client may ask before it calls them. `reprise_switch_workspace` is not.

## Tools

| Tool | Effect |
| --- | --- |
| `reprise_status` | Workspaces, linked apps, zones, screens, settings and the outcome of the latest request. While a question is open the outcome is a fixed text, never what the question shows |
| `reprise_windows` | The active workspace's zones and the visible windows, with real sizes and places |
| `reprise_find_apps` | Installed or running apps that can be linked |
| `reprise_switch_workspace` | Switches, with the same steps as the menu. The reply says what could not be confirmed, see [what a switch reports](#what-a-switch-reports) |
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

A question expires after 90 seconds without any change. After a no, the same suggestion from an agent is refused for ten minutes. An assistant cannot change these choices.

### What always needs a yes

A change that `reprise_undo` cannot bring back needs a yes in Reprise, whoever asked for it and whatever the choice above is:

- removing a workspace, which deletes its settings and its learning history
- turning learning off for a workspace, which deletes its history. An assistant can never turn learning on.

Everything else is done at once when the user asked for it. For most of it the reason is that undo restores it: names, layouts, zones, saved layouts, linked web pages, icons, contrast, the drag key, links and unlinks of apps, created workspaces and switches.

The three general switches are also done at once, but undo restores only the switch, not what the switch caused in the meantime:

- **Koppla fönster automatiskt.** While it was on, windows that the user brought forward were linked, and unlinked windows were minimized at a switch. Those links stay when the switch goes back off. Turning it off shows the windows that Reprise had hidden without a link.
- **Koppla loss fönster som minimeras.** A window that was minimized while it was on stays unlinked.
- **Öppna kopplade appar vid byte.** Apps that were opened stay open. Openings that were cancelled when it was turned off are not started again.

When Reprise asks about one of them, the question says in words what turning it also does, where there is something to say. They need no yes, because `AssistantEffects.losses` counts only what is deleted for good: a removed workspace and a learning history. It decides this from the catalogue before and after the change, where the effects of a switch do not show. A new kind of change needs a yes if it deletes something that undo cannot restore.

### The question

- The question lists everything that is created, changed, unlinked, cleared, replaced or switched, one thing on each line. What cannot be undone stands first, marked with a symbol and the words "Går inte att ångra". The menu repeats those lines.
- The list scrolls inside the panel when it is long, so the buttons stay in view on any screen. A change too large to read in a question, more than 12 000 characters, is refused, and the client is told to split it.
- What the question shows stays on this Mac. It can hold saved links, a document's place and screen identifiers. A client reads only fixed texts about a question: that it is open, and then yes, no, no answer, a locked screen or that the mode was turned off.
- One question at a time. A request that needs a yes while another question is open is refused, and the open question stays. A request that needs no yes is carried out as usual and leaves the question open.
- A yes applies only to what the question described. Just before the change, Reprise works out the effects again from the current state. If they differ in any way, for example because the user has changed the workspace, switched or linked something meanwhile, nothing is changed and both the user and the client are told so.
- Nothing is changed and nothing is asked while the screen is locked or another user has the screen. The client gets that reason. If Reprise cannot tell, it refuses too. A question that is open when the screen is locked, or when assistant control is turned off, is withdrawn.
- Names of apps come from their bundles and reach both the user and the client. They are made into one line of at most 80 characters, without control characters, direction marks or other invisible characters, where they are read. The client's name and reason are made into one line when the request is parsed. Every text is cleaned once more where the question is drawn.

## Undo

`reprise_undo`, and **Ångra AI:ns senaste ändring** in the menu, take back the latest change by an assistant piece by piece. A piece goes back only if it is still as the assistant left it. A later choice by the user always stands.

- Settings of workspaces are compared value by value: name, layout, zones for the workspace and for each screen, saved layouts, linked web pages, the icon, contrast and the drag key. A switch of workspace, new learning history or a change to something else does not stand in the way. A workspace whose old name is taken keeps its name, and the rest goes back.
- A created workspace is removed only if it is unchanged, without windows and links, and not active. A removed workspace comes back with its settings in its old place, if its symbol and name are free. Learning stays off and its history is gone.
- A general switch goes back only if it still has the value that the assistant gave it. What happened because of the switch in the meantime is not taken back, see [what always needs a yes](#what-always-needs-a-yes).
- An unlinked app gets its saved link and its saved zone back, and every window that is still open is linked again with its own zone. An app that was linked is unlinked, and kept from automatic linking there if it was before. A single window that was linked beside the app's other windows is unlinked alone.
- A zone goes back only where the window or the saved link still has the zone that the assistant chose.
- Windows are moved back only if the latest placement is the assistant's own, and neither a switch nor a move by the user has come since. The user's own latest placement is never taken back.
- A request that changed nothing is not recorded, so the change before it can still be undone.

The reply says "Ångrat" only when every piece went back. Otherwise it says "Delvis ångrat" and names what was left and why, or fails with "Inget kunde ångras". A change that stopped halfway is recorded, and the failed reply says that a part was done and can be undone. An undo is tried once: after it, the record is gone.

An undo that an agent suggests is asked about like any other idea of its own. The question is bound to that change, so a yes never undoes a later one.

## Links

An assistant links apps by the same rules as a drag in Krans. In the active workspace, an app counts as linked only with a window in view:

- A minimized or hidden window is brought out first. If that fails, a new link is taken back and the reply says so.
- An app that is running without any window is asked for one. If none is ready within six seconds, Reprise looks for another fifteen while the user stays in the workspace. After that a new link is taken back. Reprise shows a notice, and `reprise_status` reports it.
- An app that does not answer, or has its windows on another Space, is never asked for a new window.
- Finder is never asked for a window and never opened, since a request to open it makes a new window. The reply says that it has no window open. Reprise looks for fifteen seconds for one that the user opens, and then takes a new link back.
- A closed app is saved and opened.

Menu bar apps (`LSUIElement`), such as OpenClaw, are found while that installation has a place in the Dock or is already saved for that location (or is the sole copy of a legacy saved rule). Their links are saved like others. Distinct installations that share one bundle identifier in the application folders are each verified and saved independently by bundle identifier and canonical location. Only a running app outside the application folders is linked until Reprise quits, and the reply says so; a standard-folder app whose signature cannot be confirmed is refused instead of falling back to an unsaved session link. Which folders and signatures are accepted is described under [what is saved](restore-links.md#what-is-saved). An ad hoc or locally signed app in an application folder, such as a web app from Edge, is saved.

In a workspace that is not shown, only the link is made. Its window appears at the switch. Undoing an unlink follows the same rules.

## Finding apps

`reprise_find_apps` and `reprise_arrange_workspace` look in the same places:

- `/Applications`, `~/Applications` and `/System/Applications`, two levels of subfolders down
- `/System/Volumes/Preboot/Cryptexes/App/System/Applications`, where macOS keeps Safari. The link at `/Applications/Safari.app` leads there and is followed. No other link is followed, and the app is listed at its real place.
- `/System/Library/CoreServices/Applications`, and Finder alone from `/System/Library/CoreServices`. The roughly one hundred helpers beside Finder are not listed.
- every running app with a place in the Dock, wherever it is installed

An app is chosen by canonical location, by bundle identifier or by a name. An exact canonical path (such as `/Applications/ChatGPT.app` or `~/Applications/Tool.app`, up to the 100-character query limit of `reprise_find_apps`) selects that installation directly. Next comes an unambiguous bundle identifier, then the name that Reprise lists, then the name macOS shows or the bundle file name, and last a substring match. At each step, if more than one installation matches (including multiple installations sharing a bundle identifier), the request is refused and the reply lists them.

Two installed apps can show the same name, as two web apps from one site do, or two installations in different folders can share both display name and bundle identifier. Reprise lists web apps with distinct file names separately, and when two hits still share name or bundle identifier, disambiguates them with their bundle identifier or canonical location (and `reprise_find_apps` includes locations whenever installations share a bundle identifier). Approvals, explicit window ownership checks, unlinks, saved zones and undo all bind to the selected installation.

`reprise_find_apps` adds "kan bara kopplas tills Reprise avslutas" to a running app outside the folders where a link can be saved. That note goes by the folder alone. An app in a standard folder whose signature cannot be confirmed is refused.

## What a switch reports

A switch is done once the workspace is saved as active. Focus and zones come after it and can each fall short without undoing it. The reply and the notice say so in Swedish, and never more than Reprise read back:

- "Fokus kunde inte bekräftas." The window was sent an activation, but its app did not answer as frontmost with that window within a fifth of a second, or the window could not be activated at all. The window may still have come forward.
- "N fönster kunde inte placeras i sin zon." The frame could not be read, the app refused the zone or the choice changed meanwhile.
- "N fönster är minimerat eller dolt och väntar på sin zon." Nothing was written to it. It is said without a warning symbol, since the user may have minimized it.
- "N fönster har en zon på en skärm eller i en layout som inte finns nu." The display is not connected, or the layout has another structure than when the zone was chosen.
- "Ny inmatning avbröt ..." The user pressed the mouse button during the switch, which stops focus and placement.
- "N fönster kunde inte döljas eller visas." The switch left them as they were, for example because their app did not answer.

The notice of the assistant's request replaces the one that the switch itself showed, since there is one notice. It therefore repeats these sentences after "client: text" and has the warning symbol whenever one of them is a fault. The outcome under `latest_request` in `reprise_status` has the same text.

Only the reply ends with **Förlopp**, which names the branch that the switch took, in counts and without names: how many reads it took to confirm focus, or why it was not confirmed, and how many windows were moved, already in place, refused, waiting, or without a display or layout. `reprise_arrange_workspace` with `show` places the windows itself and says where they ended up, so it only adds **Förlopp vid bytet**.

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
- An assistant sees workspace names, linked apps, zones, screen sizes, names and canonical installation locations of installed and running apps (including visible windows and status entries), and the place of visible windows. It sees no window titles or content, and cannot close windows or apps. The client sends what it reads to its own service.
- One undo step, kept until Reprise quits. There is no redo.
- One outcome is kept for `reprise_status`. A later request replaces it, also while a question from another client is open.
- A question shows which apps a change links and unlinks, not how many of their windows are minimized by it.
- Themes and keyboard shortcuts are not available to assistants yet.
- Only clients on the same Mac, except through an OpenClaw node. ChatGPT, Claude and Gemini on the web or a phone need a remote server, which does not exist.

## Clients

`COMMAND` is the absolute path to the helper in the installed app. Only Claude has been tried against the running app. The rows for the other clients describe where each one is configured and are untried, and the settings say the same.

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

Unit tests cover parsing, the choice between acting, asking and refusing, what a question shows and what a client may read of it, the binding of a yes, the cleaning of names, the size of the panel, the undo of settings, the socket and the tool list, with synthetic data. They do not show that a real client calls the tools, that real windows move or that links and zones of real windows come back. Record such results separately.
