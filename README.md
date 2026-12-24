# Antigravity Agents

> **A workflow-first, context-disciplined Antigravity harness built for ambitious, long-running engineering sessions.**

Long-running coding sessions don't break down because frontier models lack capability—they break down because noisy harnesses burn through context and round-trips. Every sequential tool turn re-sends the growing conversation prefix, dumps raw intermediate output into history, and forces the model to navigate overlapping delegation tools and walls of prescriptive system-prompt boilerplate.

This repository ships a clean, opinionated Antigravity (`agy`) agent setup—retaining all native Google Antigravity OAuth subscription benefits—centered on **`clean`** (your primary workflow-first daily driver) alongside **`bare`** (a companion bare-metal leaf executor for headless/CI runs and maximum solo runway).

---

## Why Workflow-First?

Inspired by codemode-style execution, **`clean`** treats **`run_workflow`** as its single native orchestration primitive:

- **Fewer round-trips, cleaner main context**: Instead of chaining exploratory searches, multi-file reads, and verify/fix loops across 10 sequential LLM turns—each paying a progressively larger prefix read and polluting history—`clean` executes a Python workflow script in **one call**. Deterministic local Python (`subprocess`, `pathlib`, `json`, `re`) handles discovery and filtering alongside spawned workers, returning only compact, schema-validated results (`finish`) to the main session.
- **Compounding worker economics (workflow vs. native subagents)**: Replacing 4 overlapping native subagent tools (~1,200+ Turn-0 tokens) with 1 `run_workflow` tool (~395 tokens) removes delegation ambiguity—and every child spawned via `clean`'s private `type_name="worker"` boots at **~2k tokens** instead of the default agent's **~8.7k tokens**. That saves ~6.6k tokens per child (~130k+ tokens across a 20-worker fan-out), which adds up fast on multi-worker tasks.
- **Full-featured CLI escape hatch (`agy-subagents`)**: Privately scoped to `clean`, ready whenever a niche session genuinely needs a steerable, durable CLI session (`--conversation`, `--input-format stream-json`) or explicit `--model`, `--effort`, or `--sandbox` flags.
- **Tracking `call_tool` readiness**: `agy`'s `run_workflow` runtime does not yet expose a default `call_tool` allowlist for programmatic harness/MCP tool chaining (see `DR-008`). Today `clean` pairs local Python with lean `worker` agents, and the maintenance runbook tracks `call_tool` on every upgrade so programmatic tool chaining plugs straight in once upstream turns it on.

---

## Through-Session Context Discipline

Protecting Turn 20 matters more than optimizing Turn 0 alone. Both `clean` and `bare` guard the live context window throughout a session:

- **Bounding `run_command` output**: `agy` runs shell commands unpaged (`PAGER=cat`) and truncates past ~10 KB (~2.5k–3k tokens), dropping the middle and saving the full stream to disk. Both agents prefer bounded or quiet native flags (`git log -n`, `rg -l`, summary flags) without hiding errors or breaking exit codes.
- **No redundant chat dumps**: Avoid pasting code blocks, raw diffs, or full recaps of edits already written to disk unless asked—every echoed diff stays in history and gets re-read on every turn that follows.
- **Tight direct execution**: For quick 1–2 step lookups or targeted edits that don't warrant a workflow, batch independent reads/edits in parallel and chain related shell commands into one `run_command` call.

---

## Why the Lean Turn-0 Baseline Matters

A lean Turn-0 prompt isn't token-golf for its own sake—**it's about *how* it's made lean**:

- **Zero tool overlap**: Pruning 5 competing orchestration/subagent tools (`invoke_subagent`, `define_subagent`, `send_message`, `manage_subagents`, `swarm`) plus UI-only noise (`ask_question`, `schedule`, `update_steps`) eliminates decision ambiguity so the model reaches for the right primitive immediately.
- **No prescriptive system-prompt bloat**: Dropping redundant XML boilerplate and built-in skills leaves high signal-to-noise without stripping what actually matters on your daily driver (`AGENTS.md`/`GEMINI.md`, workspace/user skills, MCP servers).
- **Zero accidental global pollution**: `clean` (`subagent: false`) and its private bundle (`worker.md` and skills inside `~/.gemini/config/agents/clean/`) never bleed into the Default agent or `bare`. Only `bare` is intentionally exposed as `subagent: true` (`DR-009`) so Default sessions—including surfaces like mobile Remote Control where custom main agents aren't selectable—get a ~2k-token read-write worker on tap.

### Turn-0 Baseline (`agy v1.6.4`)

```bash
# Verify programmatically on your own machine:
agy               --output-format json -p "Output 'PONG' and nothing else"
agy --agent clean --output-format json -p "Output 'PONG' and nothing else"
agy --agent bare  --output-format json -p "Output 'PONG' and nothing else"
```

| Agent Profile | Turn-0 Base Tokens | Delta vs. Default | Role & Composition |
| :--- | :---: | :---: | :--- |
| **Default Antigravity** | `12,662` tokens | Baseline | 15 built-in tools + 10 XML prompt sections + 6 built-in skills + active user skills/plugins & subagents |
| **`clean`** *(Primary)* | **`7,697` tokens** | **-4,965 (-39.2%)** | 6 core tools + `run_workflow`; full rules/skills/MCP; private `worker`, `run-workflow`, & `agy-subagents` |
| **`bare`** *(Companion)* | **`4,390` tokens** | **-8,272 (-65.3%)** | 6 core tools; `excludeDefaultComponents: true` + `inheritMcp: false`; headless/CI/Default subagent/solo runway |

*(Run `/context` inside any interactive session to inspect your live breakdown. Default and `clean` both inherit your installed global skills/plugins/MCP, so absolute totals scale with your setup—the **`-4,965` token** Default→`clean` built-in cut and **`4,390` token** `bare`/`worker` baseline are environment-independent.)*

### Deep-Dive Documentation & Visualizer

- 🧭 **[Philosophy & Decision Records](docs/decisions.md)**: Core philosophy, upgrade evaluation rubric, and architectural decision log (`DR-001`–`DR-009`) with revisit triggers.
- 📄 **[Turn-0 Context Specification](docs/turn-zero-context.md)**: Verbatim dump and token accounting for all built-in tool schemas and system prompt XML blocks.
- 🎨 **[Interactive Turn-0 Overlay](https://eggmasonvalue.github.io/antigravity-agents/)** ([`docs/index.html`](docs/index.html)): Interactive visualizer comparing verbatim Turn-0 context across `Default`, `clean`, and `bare`.

---

## Included Agents

### 1. `clean` — Primary Daily Driver & Workflow Orchestrator
A full Antigravity citizen that keeps workspace rules (`AGENTS.md`/`GEMINI.md`), user/workspace skills, and MCP servers while pruning overlapping delegation tools and built-in noise.

- **Tools Kept (7)**: `read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`, `run_workflow`.
- **Tools Pruned (8)**: `invoke_subagent`, `define_subagent`, `send_message`, `manage_subagents`, `swarm`, `schedule`, `ask_question`, `update_steps`.
- **Prompt & Skills Trimmed**: Automatically drops `<identity>`, `<conversation_transcript>`, `<slash_commands>`, `<subagents>`, and built-in skills (`agy-customizations`, `antigravity-guide`, `conversations`, `run-workflow`, `swarm_monitor`, `swarm_pane`).
- **Privately Scoped Bundle** (`~/.gemini/config/agents/clean/`):
  - **`worker.md`** (`mainAgent: false`, `subagent: true`, `excludeDefaultComponents: true`, `inheritMcp: false`): Lean leaf worker (~2k Turn-0 tokens/child) invoked via `run_workflow(..., type_name="worker")`.
  - **`skills/run-workflow/SKILL.md`**: Concise workflow reference covering deterministic Python + `worker` patterns, `parallel`/`pipeline`, stateful multi-turn workers, budget/token caps (`with_budget`, `tokens_used`), isolated worktrees (`workspace="branch"`), and explicit worker briefing rules.
  - **`skills/agy-subagents/SKILL.md`**: Full-featured CLI orchestration escape hatch for steerable, durable sessions (`--conversation`, `--input-format stream-json`) or explicit `--model`/`--effort`/`--sandbox` flags (targeting `--agent bare`).

> [!NOTE]
> **Per-Agent Scoping (`agy v1.3.1+`)**: Antigravity resolves relative `skills:` and `agents:` paths against the custom agent's directory (`~/.gemini/config/agents/clean/`). Co-locating `worker.md`, `skills/run-workflow/`, and `skills/agy-subagents/` inside `clean/` scopes them strictly to `clean` with **zero bleed** into Default or `bare`. Both private skills also set `disable-slash-command: true` to keep your `/` menu clean.

### 2. `bare` — Companion Bare-Metal Executor & Default Subagent
A stripped, deterministic execution substrate (`mainAgent: true`, `subagent: true`, `excludeDefaultComponents: true`, `inheritMcp: false`)—the standalone counterpart to `clean`'s private `worker`. Drops all built-in XML blocks and replaces only load-bearing operational mechanics (`pwd` path grounding, async no-polling, parallel/chained batching, context discipline).

- **Tools Kept (6)**: `read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`.
- **Best For**:
  - Lean ~2k-token read-write subagent/workflow worker inside Default Antigravity sessions (`invoke_subagent` / `run_workflow`—especially handy on surfaces like mobile Remote Control that only launch the Default agent).
  - Headless `-p` / CI automation and `--json-schema` structured extraction.
  - Ultra-lean CLI worker target for `agy-subagents` (`agy --agent bare -p ...`).
  - Maximum solo context runway with zero ambient prompt bias.

---

## ⚡ Installation

### Linux / macOS
```bash
curl -fsSL https://raw.githubusercontent.com/eggmasonvalue/antigravity-agents/main/scripts/install.sh | bash
```

### Windows (PowerShell)
```powershell
irm https://raw.githubusercontent.com/eggmasonvalue/antigravity-agents/main/scripts/install.ps1 | iex
```

*(Upgrading from `v0.1`/`v0.2`? The installer automatically removes legacy `better-agy.md`, `lean-agy.md`, and the old global `skills/agy-subagents/` directory.)*

---

## Usage

```bash
# Primary daily-driver & workflow orchestrator
agy --agent clean

# Companion bare-metal solo / headless / scripted execution
agy --agent bare
agy --agent bare --output-format json -p "Audit the staged git diff for bugs."
```

Or switch between `clean` and `bare` via the interactive `/agents` panel inside the CLI.

---

## Maintainer Skill & Local Development

- **`agent-maintenance`** ([`.agents/skills/agent-maintenance/SKILL.md`](.agents/skills/agent-maintenance/SKILL.md), repo-local, not installed globally): Audits live tool declarations, `run_workflow`/`call_tool` capabilities, frontmatter behavior, scoping isolation, end-to-end workflow smoke tests, Turn-0 baselines, and doc sync after `agy` upgrades.
- **Automated Upgrade Watcher & Rolling Sync PR** ([`scripts/sync/README.md`](scripts/sync/README.md)): Linux `systemd --user` daily update timer (`04:30`) + binary `inotify` watcher that restarts stale `antigravity-cli-daemon.service` instances and refreshes a single rolling PR (`chore/sync-agy-latest`) via headless `/agent-maintenance` in an isolated worktree. Install with `./scripts/sync/install.sh` (or `--daemon-only` for daemon auto-restart alone).
- **Install from a local checkout**:
  - **Linux / macOS**: `./scripts/install.sh --local`
  - **Windows**: `.\scripts\install.ps1 -Local`
