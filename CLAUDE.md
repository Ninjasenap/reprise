# Reprise | Claude Code handoff

Read [AGENTS.md](AGENTS.md) and [the working plan](docs/delivery/context-plan.md) first. Follow the user's local instructions when present. Use Swedish with the user and in primary UI, English for technical work. Use text and shape as well as color. Keep the plan current after every milestone, failure and interruption. Separate source, synthetic tests, installed app results and remaining user checks.

## Current state, 29 December 2026

This paragraph replaces the parts of the handoff below that disagree with it. Start from **Resume here** in the working plan. Edge is an ordinary app without profile handling, and only a project's own separate Edge window is special. The dial shows a fan of app icons, and the Kompass preview is gone. A local AI may act when the user has turned assistant control on, by the rules in [assistant control](docs/ai-control.md). The app is signed with a local certificate and access has survived every installation. `Scripts/check-commit.sh COMMIT` decides whether a commit may be merged or installed, and the GitHub workflow is started by hand. Older builds cannot read the saved data, so restore app and data together.

## Take over here, 28 December 2026

Continue directly in this checkout on `feat/context-workflows`. Check `git status -sb`, `git log -5 --oneline` and `git diff --stat 8bc43f0..HEAD` first. The handoff commits after 8bc43f0 are documentation only. Do not reset the branch or start over from main. The user wants Claude Code to own execution with Opus 5.6 on the configured subscription. No API billing fallback. Delegate small independent tasks, require evidence, inspect diffs and reproduce tests. Continue between stages without waiting for routine decisions.

**First action** Confirm the installed app identity, check for a running instance and start the existing installed app normally if stopped. Codex stopped after diagnostics at the user's request. Do not rebuild or replace it for acceptance tests. The last observed installation was `~/Applications/Reprise.app`, revision `8bc43f0`, CDHash `aca715df7a9689119eb93a11169fdf50e9be2f11`. Standalone access passed after permission renewal. A different ad hoc build can lose access even with unchanged version numbers. Never bypass macOS authorization. Keep version and build unchanged. Before any future swap, check live links, restore hidden windows and protect session-only links. Prior build retained locally under `.local/local-dev.UAvKnjYh/previous/Reprise.app`. Do not launch both.

## Next acceptance steps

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
