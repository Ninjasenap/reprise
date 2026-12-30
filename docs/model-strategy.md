# Model strategy: Gemini 4 Neon, Gemini Helium, Codex & Antigravity / OpenClaw

This strategy adapts cross-model benchmarks and developer workflow evidence for **Reprise** development, balancing quality, latency, and subscription quota across **Antigravity**, an **OpenClaw developer agent**, and **Codex** (via **Codex CLI** or **`@openclaw/codex`**).

### Target operating model

This strategy works identically whether development is driven interactively from **Antigravity**, handled by a **Reprise developer agent in OpenClaw**, or switched between the two control planes over Git:

1. **Lead control plane (`Antigravity` or `OpenClaw developer agent` on `Gemini 4 Neon`):** **Gemini 4 Neon** (default `high`, configurable across `low` / `medium` / `high` / `xhigh`) owns scope, task sequencing, codebase context over 100k tokens, integration, and final verification under [the contributor instructions](../AGENTS.md) and [the proposed architecture](architecture.md). Neon should also be kept for direct follow-ups whenever model-switching overhead would cost more than delegating, and it excels at **whole-repo reviews**—surfacing performance improvements, optimizations, misaligned cross-module flows, systemic bugs, and complementary feature proposals.
2. **Fast parallel subagents (`Gemini Helium` in Antigravity or OpenClaw):** **Gemini Helium** handles fast parallel read-only research, criteria tracing, test audits (`high`), and mechanical extraction (`low`). **Gemini Neon** handles direct in-context edits (`low`/`medium`/`high` to avoid switch overhead), large multi-file synthesis (`high`), and deep whole-repo audits (`high`/`xhigh`).
3. **Codex execution (`GPT-6.3 Astra` & `GPT-6.2 Sol` via Codex CLI or `@openclaw/codex`):** Invoked non-interactively via `codex exec` / `codex exec review` or through OpenClaw's official `@openclaw/codex` harness. **GPT-6.3 Astra** is the primary surgeon for hard Swift/AppKit/Accessibility implementation, debugging, and cross-lab reviews (`medium` default; `high` for stubborn root causes; **`xhigh`** for extremely complex, indivisible tasks that cannot be broken down and require long sequential execution). **GPT-6.2 Sol (`medium`)** handles bounded routine changes, synthetic unit tests, and shell/build scripts to preserve Astra quota.

> **Core principle:** Do not mix models at every turn. Over-orchestrating simple steps wastes time and loses context. Assign *one* clear owner model per task, avoid unnecessary model-switching overhead when Neon already holds the active context, enforce one writer per file across both Antigravity and OpenClaw, keep work packets tight, and trigger a cross-lab review (**Rival Gate**) only on high-risk boundaries or after repeated failures.

---

## 1. Core models: strengths, weaknesses, and cost/speed realities

Three empirical findings explain why naive per-token comparisons lead to poor routing:

* **Per-token price misleads:** On reference API rates, Neon (\$3/\$15 per 1M tokens) is 62.5% cheaper per token than Astra (\$8/\$40), yet Neon thinks aloud using large volumes of reasoning tokens billed as output. On medium-sized, well-scoped coding tasks, **Astra (`medium`) is therefore often 2–10x faster and cheaper per finished task** ([Copes, 2026](https://flaviocopes.com/gpt-6-3-astra-vs-gemini-4-neon/)). Once context exceeds ~100k–272k tokens—where Astra's per-token tier jumps across the whole call while Neon stays flat up to 1M with 95% caching—Neon becomes decisively cheaper and steadier ([Emergent, 2026a](https://emergent.sh/learn/gpt-6-3-astra-vs-gemini-4-neon)).
* **Single-shot brilliance vs. multi-step repeatability (*pass^5*):** On Zapier AutomationBench 1.5.3 (100 enterprise workflows run 5 times each), Astra solved 76 tasks at least once, but succeeded all five times on only **45%**. **Neon scored 71%** and **Helium 52%** ([Zapier, 2026b](https://zapier.com/benchmarks/gpt6_3-astra-report); [LLM Leaderboard, 2026](https://llmleaderboard.com/models/gemini-4-neon)). Neon and Helium are therefore far more dependable for orchestration, checklists, and repeatable subagent sweeps, while Astra excels in bounded execution loops.
* **Two kinds of error and shared lab blind spots:** Without attached sources (AA-Omniscience v1.1), Astra answers more often correctly (65.4% vs. 60.5%) but guesses confidently when wrong—**22.2 errors per 100 questions** vs. Neon's **5.7** ([TrueStandard, 2026](https://truestandard.ai/blog/does-gpt-6-3-astra-hallucinate-64-percent)). Conversely, when reading long attached documents, Astra can stick more strictly to what attached evidence proves, whereas Neon occasionally over-extrapolates ([MindStudio, 2026](https://www.mindstudio.ai/blog/gpt-6-3-astra-vs-gemini-4-neon)). Models from the same lab also share blind spots, making cross-lab review effective when stakes are high ([StackSpend, 2026](https://www.stackspend.app/blog/model-selection/best-coding-models-august-2026)).

| Model | Surface | API reference price (in/out per 1M) | Strengths | Risks / limits | Effort sweet spot | Primary Reprise role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Gemini 4 Neon** | Antigravity Lead / OpenClaw dev agent (or `acp-antigravity`) | \$3 / \$15 *(flat to 1M, 95% cache)* | #1 workflow stability (71% *pass^5*), 95.2% long-context accuracy (GraphWalks 256k–1M), whole-repo scans (performance, optimizations, misaligned flows, systemic bugs, complementary feature ideas), zero handoff overhead when context is loaded, low ungrounded guessing, strong code security (+6.2% SecPass), #2 SimpleBench (94.4%), high steerability. | Slower and token-heavy on `xhigh`; can occasionally over-extrapolate from attached sources; 64k synchronous output limit. | `high` default (~60 vs. 61 index against `xhigh`, at half the tokens and 30% less time); usable across all efforts (`low`/`medium` for quick in-context work without model-switching; `xhigh` for deep whole-repo audits or architectural synthesis). | Lead orchestrator, planning, whole-repo audits & optimization/feature proposals, direct in-context edits to avoid switch overhead, >100k synthesis, verification, and Rival Gate reviewer. |
| **Gemini Helium** | Antigravity subagents / OpenClaw subagents | \$1.50 / \$7.50 *(flat to 1M, 95% implicit cache)* | 4x faster TTFT than Sol; high instruction discipline (halved unsolicited side effects vs. Hydrogen); 52% *pass^5* (beats Astra); 86.8% GraphWalks; 1,753 Elo on AA-Briefcase (`xhigh`); built for parallel subagents. | Steep quality cliff below `high` (−15 pts at `medium`); weaker on hardest coding (FrontierCode 40.2%); 65k output limit. | `low` only for mechanical extraction; `high`/`xhigh` for judgment or synthesis; **avoid `medium`**. | Parallel codebase research, criteria tracing, test/doc audits, fast extraction. |
| **GPT-6.3 Astra** | Codex CLI (`gpt-6.3-astra`) / `@openclaw/codex` | \$8 / \$40 *(tier jump over 272k)* | #1 hard code migration (89.6%), CursorBench (67.7%), Terminal-Bench (67.3%); clean diffs, writes edge-case tests proactively, fast and token-efficient at `medium`; sharp technical/decision prose (AA-Briefcase 1,748 Elo). | Less consistent in long unguarded multi-step loops (45% *pass^5*); higher ungrounded guess rate; can drift from spec or over-engineer without tight scope; `persistent` costs ~3x. | `medium` for daily engineering and review; `high` for stubborn localized root causes; **`xhigh`** for extremely complex, indivisible tasks requiring long sequential execution; `max` only for rare one-shot extremes; avoid `persistent`. | Surgical Swift/AppKit/AX implementation, complex bug fixes, indivisible long-sequence tasks (`xhigh`), and cross-lab Rival Gate. |
| **GPT-6.2 Sol** | Codex CLI (`gpt-6.2-sol`) / `@openclaw/codex` | \$2 / \$10 *(tier jump over 272k)* | Small quality drop at `medium` (−6 pts); low cost per finished coding task (\$1.01); 128k max output; strong on bounded scripts and terminal automation. | High ungrounded hallucination rate (55% AA-Omniscience); slow TTFT on `max` (66.7 s); weak on dense documents/policy (30 GDP, 11 Harvey). | `medium` for bounded code and scripts under 272k tokens. | Routine bounded changes, synthetic unit tests, and shell scripts. |

*Note on built-in UI previews:* Antigravity's `browser` subagent defaults to `flash` and should be used when visually inspecting static HTML prototypes such as [the dial sketches](../Design/dials.html).

*(Sources: [Emergent, 2026a](https://emergent.sh/learn/gpt-6-3-astra-vs-gemini-4-neon), [2026b](https://emergent.sh/learn/gemini-4-neon-benchmarks), [2026c](https://emergent.sh/learn/gpt-6-2-sol-benchmarks); [Copes, 2026](https://flaviocopes.com/gpt-6-3-astra-vs-gemini-4-neon/); [DataCamp, 2026](https://www.datacamp.com/blog/gemini-helium-vs-gpt-6-2-sol); [Apiyi, 2026a](https://help.apiyi.com/en/gpt-6-3-astra-vs-gemini-4-neon-en.html), [2026b](https://help.apiyi.com/en/gemini-helium-vs-gpt-6-2-sol-en.html); [Zapier, 2026a](https://zapier.com/benchmarks/gemini-neon-4-report), [2026b](https://zapier.com/benchmarks/gpt6_3-astra-report); [TrueStandard, 2026](https://truestandard.ai/blog/does-gpt-6-3-astra-hallucinate-64-percent); [Endor Labs, 2026](https://www.endorlabs.com/learn/gpt-6-3-astra-on-codex-top-five-security-same-as-gpt-6-astra-but-nearly-5x-faster-with-similar-cost); [Gostrivo, 2026](https://gostrivo.com/gemini-helium-review/); [LLM Leaderboard, 2026](https://llmleaderboard.com/models/gpt-6-3-astra).)*

---

## 2. Reprise decision matrix

| Reprise work area | Primary model & effort | Support / Rival Gate | Invocation surface |
| :--- | :--- | :--- | :--- |
| **Scope, planning, work-item breakdown & delivery tracking** (`docs/criteria/`, `docs/delivery/`) | **Neon (`high`)** | **Helium (`high`)** for parallel inventory; **Astra (`medium`)** Rival Gate on major architecture changes | Antigravity Lead / OpenClaw dev agent |
| **Whole-repo audits: performance, optimizations, misaligned flows, systemic bugs & complementary feature proposals** | **Neon (`high` / `xhigh`)** | **Helium (`high`)** for parallel evidence checks; **Astra (`medium`)** to implement selected hot-path fixes | Antigravity Lead / OpenClaw dev agent (or `acp-antigravity`) |
| **Small/medium in-context follow-ups & edits already loaded in the active session** | **Neon (`low` / `medium` / `high`)** *(avoids model-switching overhead)* | None unless Rival Gate triggers | Antigravity Lead / OpenClaw dev agent |
| **Parallel read-only codebase research, criteria tracing & test audits** | **Helium (`high`)** | **Neon (`high`)** synthesizes findings | Antigravity `research` / `run_workflow` or OpenClaw subagents |
| **Mechanical extraction, formatting & file/symbol sweeps** | **Helium (`low`)** | None | Antigravity `research` / `run_workflow` or OpenClaw subagents |
| **Hard Swift/AppKit/AX implementation, concurrency/windowing bugs & complex refactors** (`Sources/RepriseMac`, `Sources/RepriseApp`, complex `Sources/RepriseCore`) | **Astra (`medium`; `high` when stuck; `xhigh` for extremely complex, indivisible long-sequence tasks)** | **Neon (`high`)** reviews diff and runs checks | Codex CLI (`codex exec`) / `@openclaw/codex` |
| **Routine bounded edits, synthetic unit tests & shell/build scripts (<272k)** (`Tests/RepriseCoreTests`, `Tests/RepriseMCPTests`, `Scripts/`, `Tests/Scripts/`) | **Sol (`medium`)** | **Neon (`high`)** reviews diff and runs checks | Codex CLI (`codex exec`) / `@openclaw/codex` |
| **Security-sensitive code & trust boundaries** (`Sources/RepriseMCP` pairing/scope, `SQLiteCatalog`/`ProjectStore`, AX permissions, [SECURITY.md](../SECURITY.md)) | **Astra (`medium`/`high`)** or **Neon (`high`)** | **Mandatory cross-lab Rival Gate** (opposite lab reviews) | Codex CLI / `@openclaw/codex` + Lead (`Antigravity` or `OpenClaw`) |
| **Technical docs, decision docs & release reviews** (`docs/*.md`, [release-review.md](delivery/release-review.md)) | **Neon (`high`)** *(or **Helium `xhigh`** on bounded inputs)* | **Astra (`medium`)** for final evidence tightening; **never Sol** | Antigravity Lead / OpenClaw dev agent + optional Codex read-only review |
| **Live macOS desktop, Dock probe & installed-app checks** (`Sources/RepriseProbe`, `--check-access`, `--check-switch`, etc.) | **Neon (`high`)** serialized one run at a time | None during live execution (no parallel focus/UI interference) | Antigravity Lead (preferred for interactive UI/auth) or scheduled solo OpenClaw run — never concurrent |

---

## 3. Invocation playbook

### A. Antigravity subagents & workflows

* **Effort policy:**
  * Run **Gemini Neon** at the effort that fits the task: `low` / `medium` for quick in-thread follow-ups and light edits when context is already loaded (avoiding model-switching overhead), `high` as the default for orchestration, planning, and >100k-token investigations, and `xhigh` for deep whole-repo audits (performance, optimizations, misaligned flows, systemic bugs, feature proposals) or hard architectural synthesis.
  * Run parallel read-only `research` subagents and test/criteria audits on **Gemini Helium (`high`)**.
  * Use **Gemini Helium (`xhigh`)** when a subagent produces bounded analytical prose or dense synthesis from provided files.
  * Use **Gemini Helium (`low`)** only for pure classification, extraction, or checklist formatting.
  * **Never use `Gemini Helium (medium)`**—benchmarks show a ~15-point capability drop below `high`.
* **Concurrency & isolation:**
  * Read-only subagents (`research`, read-only `self`) use `Workspace: "inherit"`.
  * Write-capable subagents either own strictly disjoint files or use `Workspace: "share"` / `"branch"`; the lead reviews and integrates all changes.
  * Use `run_workflow` for fan-out pipelines across many files or independent work items; use `invoke_subagent` for a single focused delegation.

### B. OpenClaw developer agent & control-plane switching

When driving Reprise development from an **OpenClaw developer agent** instead of (or in rotation with) Antigravity, the same model selection, effort policy, and Rival Gate rules apply, mapped onto OpenClaw's official harnesses:

| Role | Antigravity | OpenClaw developer agent |
| :--- | :--- | :--- |
| **Lead orchestrator & >100k synthesis (`Neon`)** | Antigravity Lead (`self` / `research`) | OpenClaw dev agent on Gemini 4 Neon (Gemini API / supported quota) or via `acp-antigravity` (`agy acp`) |
| **Parallel sweeps & extraction (`Helium`)** | Antigravity `research` / `run_workflow` | OpenClaw subagents on Gemini Helium (4x faster TTFT, 95% implicit cache on shared prompts >4,096 tokens) |
| **Surgical coding & Rival Gate (`Astra`)** | Codex CLI (`codex exec` / `codex exec review`) | Official `@openclaw/codex` plugin (`codex app-server`, native thread resume & sandbox) or direct Codex CLI fallback |
| **Routine scripts & synthetic tests (`Sol`)** | Codex CLI (`codex exec -m gpt-6.2-sol`) | Official `@openclaw/codex` plugin (`gpt-6.2-sol`) or direct Codex CLI fallback |

* **Harness & TOS compliance:** Use OpenClaw's official `@openclaw/codex` integration for Codex models and unmodified `agy acp` (`acp-antigravity`) or Gemini API credentials for Gemini models ([OpenClaw, 2026a](https://docs.openclaw.ai/plugins/codex-harness); [2026b](https://docs.openclaw.ai/tools/acp-agents-setup); [Google AI Studio, 2026](https://aistudio.google.com/docs/google-ai-plan-in-other-apps)). Avoid unofficial OAuth wrappers. Always pass an explicit `agentId` for the Reprise developer agent so OpenClaw keeps its context isolated from personal or other-project sessions.
* **Switching & coexistence rules:**
  1. **Git and delivery docs are the handoff contract:** When alternating between Antigravity and the OpenClaw developer agent, keep the active branch clean, commit or clearly isolate worktrees (`--worktree`), and record milestone state in [context-plan.md](delivery/context-plan.md) and [work-items.md](delivery/work-items.md) rather than relying on chat history inside either tool.
  2. **Never run concurrent writers in one working tree:** Do not let an Antigravity session and an OpenClaw developer session edit the same checkout simultaneously.
  3. **Default unattended OpenClaw runs to synthetic build-tree checks:** Let OpenClaw run `swift build`, `swift test`, and [check-source.sh](../Scripts/check-source.sh) unattended. Reserve live macOS desktop checks (`Sources/RepriseProbe`, `--check-access`, `--check-switch`, or installed-app acceptance) for interactive Antigravity lead control or an explicitly scheduled solo window—never in parallel across both control planes.

### C. Codex CLI (`codex-cli 0.180.0`)

Use Codex CLI directly from Antigravity or as a fallback from the OpenClaw developer agent. Verified model slugs in the local Codex environment are `gpt-6.3-astra` and `gpt-6.2-sol` (both support `--effort` levels `low`, `medium`, `high`, `xhigh`, `max`, etc.). Always pass `--no-read-memories` and `--ephemeral` so Codex does not pull cross-project personal memories or accumulate stale local session state. Do not write scratch files to tracked paths or `/tmp`; capture stdout directly, or write `-o` output under an ignored `.local/` path if needed.

1. **Hard / surgical implementation (`gpt-6.3-astra`, `medium` / `high` / `xhigh`, workspace-write):**
   ```sh
   codex exec \
     -m gpt-6.3-astra \
     --effort medium \
     -s workspace-write \
     --no-read-memories \
     --ephemeral \
     -C /Users/henrik/Repos/reprise \
     "Work item <ID>: implement <single observable outcome> in <allowed files only>. Follow AGENTS.md. Use synthetic fixtures only. Run <verification command> and report changed paths, commands run, observed results, and unresolved risks."
   ```
   *(Swap `--effort medium` for `--effort high` on stubborn localized root causes, or `--effort xhigh` for extremely complex, indivisible tasks that require long uninterrupted sequential execution. Add `--worktree` instead of sharing the working tree when running concurrent write tasks.)*

2. **Routine bounded edits, unit tests & scripts (`gpt-6.2-sol`, `medium`, workspace-write):**
   ```sh
   codex exec \
     -m gpt-6.2-sol \
     --effort medium \
     -s workspace-write \
     --no-read-memories \
     --ephemeral \
     -C /Users/henrik/Repos/reprise \
     "Add synthetic unit tests in <test file> covering <cases>. Do not edit production files. Run swift test --filter <TestName> and return paths, command output, and risks."
   ```

3. **Read-only critique / plan review (`gpt-6.3-astra`, `medium`, read-only):**
   ```sh
   codex exec \
     -m gpt-6.3-astra \
     --effort medium \
     -s read-only \
     --no-read-memories \
     --ephemeral \
     -C /Users/henrik/Repos/reprise \
     "Review the proposed change in <paths> against <criteria file>. Check for edge cases, race conditions, and scope drift. Report findings only; modify no files."
   ```

4. **Diff-based cross-lab review (`codex exec review`):**
   `codex exec review` runs read-only against the current working directory (it does not accept `-s`, `-C`, or `--worktree`; run it from `/Users/henrik/Repos/reprise`):
   ```sh
   codex exec review \
     --uncommitted \
     -m gpt-6.3-astra \
     --effort medium \
     --no-read-memories \
     --ephemeral \
     "Review against Reprise criteria: check AX/window identity edge cases, cancellation safety, synthetic test isolation, and AGENTS.md compliance."
   ```
   *(Substitute `--base main` or `--commit <SHA>` when reviewing committed branch work.)*

---

## 4. Rival Gate (cross-lab review) & escalation ladder

Developer studies show that having **Neon plan/review and Astra build**—or **Neon build and Astra top-down review**—catches spec drift, over-engineering, and edge-case omissions ([Bowen, 2026](https://www.youtube.com/watch?v=bMpc8bjrCcE); [Professor LoulouLon, 2026](https://www.youtube.com/watch?v=Sf-0mfgkig0); [r/codex, 2026](https://www.reddit.com/r/codex/comments/1ytqqzq/astra_and_neon_together_feel_like_magic/); [r/ChatGPTCoding, 2026](https://www.reddit.com/r/ChatGPTCoding/comments/1ym7u3k/my_dev_workflow_lately_gemini_4_neon_for_coding/)). To avoid burning quota on low-risk edits, trigger **Rival Gate** only when at least one condition holds:

* **Accessibility, window ownership, focus, or recovery logic** in `Sources/RepriseMac` or coordinator state transitions.
* **Persistence, schema migrations, revision checks, or undo transactions** in `Sources/RepriseCore` (`SQLiteCatalog`, `ProjectStore`, `ConfigurationProposal`).
* **Local MCP pairing, scope enforcement, or payload validation** in `Sources/RepriseMCP` or [context-plan.md](delivery/context-plan.md).
* **Architecture, security, or distribution boundary changes** touching [architecture.md](architecture.md), [SECURITY.md](../SECURITY.md), or [check-source.sh](../Scripts/check-source.sh).
* **Two failed fix attempts** by the current owner model/harness.

### Escalation ladder

1. **Helium (`low` / `high`)** — Read-only triage, search, criteria mapping, audit.
2. **Neon (`low` / `medium`) or Sol (`medium`)** — Stay on Neon (`low`/`medium`) when context is already loaded and avoiding model-switching overhead wins; delegate to Sol (`medium`) for standalone routine scripts, boilerplate, and synthetic tests (<272k).
3. **Astra (`medium`)** — Surgical implementation, complex Swift/AX debugging, cross-lab review.
4. **Astra (`high` / `xhigh`) or Neon (`high` / `xhigh`)** — Escalate to Astra `high` for stubborn localized bugs, **Astra `xhigh`** for extremely complex, indivisible long-sequence tasks, or **Neon (`high`/`xhigh`)** for whole-repo root causes, cross-module flow misalignment, or cross-lab handoff after two failed attempts.

---

## 5. Cost, speed, and quota optimization rules

1. **Match Neon effort to task size and avoid needless model-switching:** Default Neon to `high` (~60 vs. 61 index at half the tokens and ~30% less wall time than `xhigh`), drop to `low`/`medium` for quick in-context follow-ups so you do not pay context-handoff overhead, and step up to `xhigh` for whole-repo optimization/flow audits.
2. **Default Astra to `medium`; reserve `high`/`xhigh` for true difficulty:** `medium` is Astra's speed and token-efficiency sweet spot for daily Swift work. Escalate to `high` for stubborn localized problems and **`xhigh` for extremely complex, indivisible tasks requiring long sequential runs**; avoid `persistent` (~3x cost).
3. **Offload routine work to Sol (`medium`) under 272k tokens:** Keep Sol for bounded scripts and unit tests to protect Astra quota. Never run Sol at `max` (66.7 s average time to first token) and never use Sol for dense specification or policy documents.
4. **Parallelize sweeps on Helium (`high` or `low`, never `medium`):** Helium delivers 4x faster TTFT than Sol and benefits from 95% implicit prompt caching across shared codebase/system instructions.
5. **Respect context thresholds:** Keep Codex CLI prompts focused and well below 272k tokens (where Astra and Sol pricing tiers jump). Keep >100k-token cross-document synthesis and full-repo surveys inside Antigravity on Neon/Helium.
6. **Send crisp work packets:** Ambiguous prompts force workers to spend expensive turns rediscovering file paths, criteria, and test commands.
7. **Current temporary quota tilt (~next couple of weeks):** Treat this strategy as lightweight guidance for quality and balance rather than a rigid system. While Codex subscription capacity is higher (200-tier Codex vs. 100-tier Gemini for the next couple of weeks), prefer routing larger implementation and review tasks to Codex when Codex is a strong fit for quality.

---

## 6. Delegation contract & Reprise safety boundaries

All model delegation in this repository must follow [AGENTS.md](../AGENTS.md), whether orchestrated interactively from **Antigravity** or autonomously from the **OpenClaw developer agent**:

* **Lead input packet:** State one work item from [work-items.md](delivery/work-items.md) (or equivalent small task), the target [acceptance criteria](criteria/README.md), a single observable outcome, explicit allowed files (one writer per file across both Antigravity and OpenClaw), synthetic fixtures only, and the exact verification command.
* **Required worker return:** Changed paths, commands actually run, observed results (explicitly distinguishing unit/model checks, fixture tests, and live desktop runs), and unresolved risks or blockers.
* **Lead integration & verification:** Read the full `git diff` and independently reproduce checks—never count cross-model agreement as proof. Standard verification after code or script changes:
  ```sh
  export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
  swift build --product reprise-mcp -Xswiftc -warnings-as-errors
  REPRISE_CONTEXT_TEST_BINARY="$(swift build --show-bin-path)/reprise-mcp" swift test -Xswiftc -warnings-as-errors
  Scripts/check-source.sh
  git diff --check
  ```
* **Hard repository rules:** Keep the app version and build metadata unchanged during development; keep `resources/` ignored, untracked, and unreferenced; never place real chat content, personal filenames, account data, pairing codes, credentials, or screenshots in worker prompts, OpenClaw agent memories, logs, or test outputs.
* **Relationship to `AGENTS.md`:** [AGENTS.md](../AGENTS.md) summarizes these lightweight routing defaults and points here when planning choices are unclear. Codex (`codex exec` / `codex exec review` or `@openclaw/codex`) serves as the primary cross-lab execution and review partner alongside Gemini models in Antigravity and OpenClaw.

---

## 7. References

* Apiyi (2026a). [GPT-6.3 Astra vs. Gemini 4 Neon: Key Differences and How to Choose](https://help.apiyi.com/en/gpt-6-3-astra-vs-gemini-4-neon-en.html).
* Apiyi (18 December 2026b). [Gemini Helium and GPT-6.2 Sol: Key Differences and How to Choose](https://help.apiyi.com/en/gemini-helium-vs-gpt-6-2-sol-en.html).
* Bowen, B. (21 December 2026). [I Paired GPT-6.3 Astra With 3 Frontier AIs — One Crushed the Rest!](https://www.youtube.com/watch?v=bMpc8bjrCcE) (YouTube).
* Copes, F. (13 December 2026). [GPT-6.3 Astra vs Gemini 4 Neon](https://flaviocopes.com/gpt-6-3-astra-vs-gemini-4-neon/).
* DataCamp (19 December 2026). [Gemini Helium vs GPT-6.2 Sol: Faster Model or Cheaper Task?](https://www.datacamp.com/blog/gemini-helium-vs-gpt-6-2-sol).
* Emergent (18 December 2026a). [GPT-6.3 Astra vs Gemini 4 Neon: Which AI Model Is Better?](https://emergent.sh/learn/gpt-6-3-astra-vs-gemini-4-neon).
* Emergent (23 November 2026b). [Gemini 4 Neon Benchmarks: Scores, Speed, Cost, and Comparisons](https://emergent.sh/learn/gemini-4-neon-benchmarks).
* Emergent (20 November 2026c). [GPT-6.2 Sol Benchmarks: Scores, Speed, and Costs](https://emergent.sh/learn/gpt-6-2-sol-benchmarks).
* Endor Labs (23 December 2026). [GPT-6.3 Astra on Codex: top-five security, same as GPT-6 Astra but nearly 5x faster](https://www.endorlabs.com/learn/gpt-6-3-astra-on-codex-top-five-security-same-as-gpt-6-astra-but-nearly-5x-faster-with-similar-cost).
* Google AI Studio (2026). [Use your Google AI Ultra plan in eligible coding agents](https://aistudio.google.com/docs/google-ai-plan-in-other-apps).
* Gostrivo (19 December 2026). [Gemini Helium Review: Google's Fast New AI Model Explained](https://gostrivo.com/gemini-helium-review/).
* LLM Leaderboard (28–30 December 2026). [GPT-6.3 Astra](https://llmleaderboard.com/models/gpt-6-3-astra) & [Gemini 4 Neon](https://llmleaderboard.com/models/gemini-4-neon).
* MindStudio (13 December 2026). [GPT-6.3 Astra vs Gemini 4 Neon: Which Model Should You Use?](https://www.mindstudio.ai/blog/gpt-6-3-astra-vs-gemini-4-neon).
* Note / Hanadium (19 December 2026). [Thorough Explanation of Gemini Helium](https://note.com/hanadix/n/n95440bbc37d4?hl=en).
* OpenAI (11 December 2026). [Introducing GPT-6.3 Astra](https://openai.com/index/introducing-gpt-6-3-astra/).
* OpenClaw (2026a). [Codex harness — OpenClaw Docs](https://docs.openclaw.ai/plugins/codex-harness).
* OpenClaw (2026b). [ACP agents — setup — OpenClaw Docs](https://docs.openclaw.ai/tools/acp-agents-setup).
* Professor LoulouLon (24 December 2026). [Why T3 Code Was the Best App of 2026 (and 4 Habits for 2027)](https://www.youtube.com/watch?v=Sf-0mfgkig0) (YouTube).
* Reddit, r/ChatGPTCoding (16 December 2026). [Gemini 4 Neon for coding, GPT Astra for review](https://www.reddit.com/r/ChatGPTCoding/comments/1ym7u3k/my_dev_workflow_lately_gemini_4_neon_for_coding/).
* Reddit, r/codex (26 December 2026). [Astra and Neon together feel like magic](https://www.reddit.com/r/codex/comments/1ytqqzq/astra_and_neon_together_feel_like_magic/).
* StackSpend (2 August 2026). [Best Coding Models (August 2026)](https://www.stackspend.app/blog/model-selection/best-coding-models-august-2026).
* TeamAI (2026). [ChatGPT Models Compared: Versions, Pricing, Which to Use](https://teamai.com/blog/large-language-models-llms/understanding-different-chatgpt-models/).
* TrueStandard (21 December 2026). [Does GPT-6.3 Astra Really Hallucinate 64% of the Time?](https://truestandard.ai/blog/does-gpt-6-3-astra-hallucinate-64-percent).
* TryFriday (19 December 2026). [AA-Briefcase Leaderboard](https://www.tryfriday.ai/leaderboard/benchmarks/aa-briefcase).
* Yang, P. (12 December 2026). [I Tested GPT-6.3 Astra vs Gemini 4 Neon](https://www.youtube.com/watch?v=RU_EUl6aZEg) (YouTube).
* Zapier (17 November 2026a). [Gemini 4 Neon AutomationBench Results](https://zapier.com/benchmarks/gemini-neon-4-report).
* Zapier (4 December 2026b). [GPT-6.3 Astra AutomationBench 1.5.3 Results](https://zapier.com/benchmarks/gpt6_3-astra-report).
