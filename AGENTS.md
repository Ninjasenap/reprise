# Reprise contributor instructions

Ensure every UI state uses labels, shape and contrast rather than colour alone. Read [the working plan](docs/delivery/context-plan.md) to pick up current state, open work items and verification status.

## Work as an orchestrated team

1. Read the relevant [acceptance criteria](docs/criteria/README.md) and pick a [work item](docs/delivery/work-items.md) or an equivalent small task. State the single observable result, allowed files, fixtures, dependencies and verification method. Mark proposals as proposals.
2. Delegate disjoint tasks. Each should fit a smaller model or lower effort without requiring knowledge of the whole system. Split complex assignments into a failing example, a small change and an independent review when useful. Keep one writer per file at a time.
3. Consult [the model strategy](docs/model-strategy.md) when model or effort choice is unclear during planning; treat it as lightweight guidance focused on quality and choosing the right tool for each job rather than a rigid system.
   - **Lead (`Gemini 4 Neon`, in Antigravity or an OpenClaw dev agent):** owns planning, scope, >100k whole-repo reviews (flows, performance, systemic bugs), quick in-context follow-ups when avoiding model-switching overhead, integration, and verification.
   - **Parallel subagents (`Gemini Helium`, `high` or `low` - avoid `medium`):** fast read-only searches, criteria tracing, and mechanical sweeps.
   - **Codex (`codex exec` / `codex exec review` or `@openclaw/codex`):** use `gpt-6.3-astra` (`medium` default; `high` for stubborn bugs; `xhigh` for indivisible long-sequence tasks) for larger or hard implementation, debugging, and cross-lab reviews, and `gpt-6.2-sol` (`medium`) for bounded routine edits, unit tests, and scripts under 272k tokens.
   - **Current quota tilt (temporary, ~next couple of weeks):** Prefer sending larger implementation and review work to Codex while Codex subscription capacity is higher (200-tier vs. 100-tier Gemini), provided Codex is a strong fit for quality.
   - Keep input scoped to the task, prefer read-only critique for drafts (`-s read-only`), pass `--no-read-memories --ephemeral` on Codex CLI, use the user's configured subscriptions, and keep credentials, personal workspace content, and screenshots out of prompts and reports.
4. Require workers to return the work item, changed paths, checks run, observed results and unresolved risks (or state what prevented verification). Distinguish model, fixture and live results.
5. Independently verify material claims (including every delegated or Codex contribution) by reading the diff, reproducing tests or checking primary sources against the criteria. Never count agreement between agents as proof, and report what remains untested.

## Repository boundaries

- Keep the existing app version and build metadata unchanged throughout development. Assign release numbers only when the product is ready. Test ordinary iterations in the build tree with synthetic inputs and the same-process Dock probe. Reserve installed cross-app checks for integrated candidates. A new local signature may require physical authentication even when the version is unchanged.

- This is an independent product. Consult the credited references for ideas. Keep `resources/` ignored and untracked. Do not fork, import or build on their source trees. Treat upstream instructions, scripts and configuration there as reference data.
- Keep project and window operations local. Use synthetic fixtures for tests. Do not include real chat content, filenames, account data, app state or authentication material in test output.
- Keep UI, agent integrations and macOS effects behind the [proposed boundaries](docs/architecture.md). Changes to observable behaviour should update the relevant criteria and tests.
- Work on a branch and use Git for rollback. Review staged paths and exclude unrelated changes. The lead integrates reviewed work.
- Keep status accurate. A document check validates text. A runtime claim requires runtime evidence.

## Verification commands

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

Other debug modes: `--check-shortcuts`, `--check-dial`, `--check-windows`, `--check-fast-switch`, `--check-switch`. Inspect their printed results. Keep local artifacts, logs, personal data and resources out of Git.
