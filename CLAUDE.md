# Reprise | Claude Code handoff

Read [AGENTS.md](AGENTS.md) and [the working plan](docs/delivery/context-plan.md) first. Follow the user's local instructions when present. Use Swedish with the user and in primary UI, English for technical work. Use text and shape as well as color. Keep the plan current after every milestone, failure and interruption. Separate source, synthetic tests, installed app results and remaining user checks.

## Current state, 30 December 2026

The latest verified app build is `f6eec21` on `main`. Both evening installations succeeded. The earlier screen lock is resolved. See [evening verification](docs/delivery/context-plan.md#evening-verification-30-december-2026) for the evidence and remaining live checks. Start a new branch from current main. Confirm the installed build before any swap. Keep the app and data together on rollback.

The dial shows a fan of app icons. Edge uses a separate data folder for a workspace's own browser window. See [assistant control](docs/ai-control.md) for the local control rules. The separate paired MCP review path still needs its own acceptance checks. Use the configured subscription only when available, without API billing fallback.

## Historical acceptance plan, 28 December 2026

The following list records the earlier plan. The current working checklist takes precedence. Old fixtures and client paths may no longer be present.

1. Follow P7's unchecked rows in order. Highest priority is Hyper + W, restart, recover, explicitly detach and restart again. Check both persisted rules and actual windows. Use a disposable eligible signed third-party GUI app in /Applications with no existing rule or personal work. Apple apps, Edge and ad hoc fixtures are unsuitable. Stop that specific test if no safe target exists. Do not touch unrelated saved rules. Test ambiguity with two windows and explicit focused recovery separately. Read [saved links](docs/restore-links.md) and [launch approvals](docs/resume-apps.md). A saved rule alone cannot launch a closed app. One app rule is not a durable identity for multiple windows.
2. Test [paired MCP](docs/context-mcp.md) with synthetic labels and explicit scope. Local ignored helper and client config are in `.local/context-8bc43f0/` as `reprise-mcp` and `client.json`. Use a separate trusted session if needed. No global client settings were changed. Verify local review, cancellation and stale plan rejection. Never share real window data or pairing codes in logs. The earlier real Claude client used a synthetic peer. ChatGPT and Gemini remain untested.
3. Test Edge with permitted test profiles only. Existing profile reuse shares login state. Directory selection does not verify account identity. Check delayed Shift during a physical drag, zone stability and release, second display, dismissed suggestions and any remaining P7 items. Ask Henrik only for steps requiring his input. Keep working on independent items if blocked.
4. Prioritize observed failures before adding features. Read [interaction guide](docs/delivery/native.md), [criteria](docs/criteria/README.md) and [release review](docs/delivery/release-review.md). Track remaining product goals explicitly: reliable automatic links and reopening, distinct sessions where supported and shared windows with workspace-specific zones elsewhere, flexible 2 to 12 workspaces, configurable keys and themes, independent column splits, animation controls and workspace-aware switching. Preserve local SQLite, Krans, and reviewed AI configuration and placement. Do not imply complete session isolation, native Command + Tab filtering or zero system animations. No release, commercial licensing, distribution, merge or version bump in this pass.

## Reproduce checks when code changes

Use Xcode beta on this machine. Run from repository root with synthetic inputs only.

```sh
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
swift build --product reprise-mcp
REPRISE_CONTEXT_TEST_BINARY="$(swift build --show-bin-path)/reprise-mcp" swift test -Xswiftc -warnings-as-errors
Scripts/check-source.sh
git diff --check
```

Local diagnostic logs are in `.local/live13.cNxZDp/`. For standalone tests use LaunchServices, not direct shell invocation which can inherit terminal permissions. Only run shortcut checks when no normal Reprise instance is active. For example:

```sh
result=$(mktemp -d)
open -n -W --stdout "$result/access" "$HOME/Applications/Reprise.app" --args --check-access
cat "$result/access"
```

Other debug modes: `--check-shortcuts`, `--check-dial`, `--check-windows`, `--check-fast-switch`, `--check-switch`. Inspect their printed results. Keep local artifacts, logs, personal data and resources out of Git. Stage only reviewed files. Record exact outcomes and next steps in the working plan.
