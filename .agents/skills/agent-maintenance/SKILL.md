---
name: agent-maintenance
description: Audit, review, and synchronize custom Antigravity agents and skills following agy version upgrades or tool schema changes.
---

# Antigravity Agent & Skill Maintenance Runbook

Use this skill when auditing, updating, or synchronizing the custom agents (`clean`, `bare`, and `clean`'s private `worker`) and private skills in this repository—especially after upgrading the Antigravity CLI (`agy update`) or encountering tool/frontmatter changes.

---

## 0. Load Philosophy & Past Decisions (Required First Step)

Before proposing or making any changes, **MUST read [docs/decisions.md](../../../docs/decisions.md)** to absorb:
- The repository's **Core Philosophy & Upgrade Evaluation Rubric** (workflow-first codemode execution, through-session context discipline, lean-by-construction Turn-0 baseline, `call_tool` capability tracking, zero overlap, zero global pollution, empirical verification, pruning obsolete workarounds).
- All settled **Decision Records (`DR-*`)** and their **Revisit Triggers**, so you know *why* each trade-off exists and what upstream harness change justifies revisiting it.

---

## 1. Version Baseline Inspection

1. Check the local `agy` binary version:
   ```bash
   agy --version
   ```
2. Compare against the documented baseline in `README.md`.
3. If a version bump occurred, review release notes:
   ```bash
   agy changelog
   ```
   Or fetch `https://antigravity.google/docs/changelog.md`.

---

## 2. Toolset, Frontmatter & CLI Capability Audit

### A. Tool Schema Audit (Active Context Window)
The **active session's context window (the tool declarations block)** is the sole authoritative ground truth for currently available built-in tools and their parameter schemas.

> [!IMPORTANT]
> Do **not** rely on outdated web docs or CLI help flags to infer tool schemas; inspect the live runtime tool declarations directly.

- **`agents/clean/agent.md` (Daily Driver + Workflow-First Orchestrator — 7 Tools)**:
  - Verify it includes the 6 core tools (`read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`) + `run_workflow`.
  - Ensure overlapping/UI-only tools (`invoke_subagent`, `define_subagent`, `send_message`, `manage_subagents`, `ask_question`, `schedule`, `swarm`, `update_steps`) are evaluated against the zero-overlap rubric before keeping or pruning.
  - Ensure `excludeDefaultComponents` is **not** set (so `<user_information>`, `AGENTS.md`/`GEMINI.md` rules, `<skills>`, and MCP remain active).
  - Verify private bundle declarations: `agents: [worker.md]` and `skills: [skills/run-workflow, skills/agy-subagents]`.
  - Verify `# Principles` keeps balanced workflow-first guidance (`run_workflow` for multi-step exploration, chained verify/fix loops, Python filtering, parallel fan-out, staged pipelines, isolated worktrees) and preserves the `agy-subagents` escape hatch.
  - Verify `mainAgent: true` and `subagent: false`.
- **`run_workflow` & `call_tool` Capability Check**:
  - Compare the built-in `~/.gemini/antigravity-cli/builtin/skills/run-workflow/SKILL.md` (Windows: `%USERPROFILE%\.gemini\antigravity-cli\builtin\skills\run-workflow\SKILL.md`) against `agents/clean/skills/run-workflow/SKILL.md` to catch new workflow primitives, signature/behavior changes, or `call_tool` updates.
  - Inspect the live `run_workflow` tool description for a `call_tool` allowlist (`DR-007`), and check whether any other `DR-*` revisit triggers fired (e.g., built-in `"self"` working on custom agents, granular component opt-out, or `run_command` truncation/paging changes).
- **`agents/clean/worker.md` (Private Bare Workflow Worker — 6 Tools)**:
  - Verify `mainAgent: false`, `subagent: true`, `excludeDefaultComponents: true`, `inheritMcp: false`.
  - Verify it strictly includes the 6 core tools (the harness auto-injects `finish` inside `run_workflow`).
- **`agents/bare.md` (Companion Bare-Metal Executor & Default Subagent — 6 Tools)**:
  - Verify `mainAgent: true`, `subagent: true` (intentional ~2k read-write worker for Default sessions per `DR-008`), `excludeDefaultComponents: true`, `inheritMcp: false`.
  - Verify it strictly includes the 6 core tools and retains operational compensations (Path Grounding, Async Discipline, Execution Efficiency).

### B. CLI Capability Audit (`agy --help`)
1. Inspect available flags and subcommands:
   ```bash
   agy --help
   ```
2. Compare against the parameter matrix in `agents/clean/skills/agy-subagents/SKILL.md`.
3. Check whether Antigravity added any new custom-agent frontmatter controls (e.g. granular component filtering or skill denylisting) that improve restriction capabilities.

---

## 3. Local Installation & Verification

1. **Sync Local Changes**:
   - **Linux / macOS**: `./scripts/install.sh --local`
   - **Windows**: `.\scripts\install.ps1 -Local`
2. **Verify Agent Discovery & Isolation**:
   ```bash
   agy agents
   ```
   Confirm `clean` and `bare` appear (and `worker` does **not** appear as a top-level main agent or in the Default agent's `<subagents>` list, `clean` does **not** appear in Default's `<subagents>` list, `agy-subagents` does **not** appear in Default's `<skills>` list, while `bare` **does** appear intentionally in Default's `<subagents>` list per `DR-008`).
3. **End-to-End Workflow & `call_tool` Smoke Test**:
   - Confirm `clean` can execute `run_workflow` with `type_name="worker"` and receive a schema-validated `finish` output.
   - If the live `run_workflow` tool description changed or lists tools for `call_tool`, run a minimal `run_workflow` probe checking `"call_tool" in globals()` and executing one read-only tool call (`DR-007`).

---

## 4. Turn-0 Baseline & Worker-Cost Check

Run the non-interactive Turn-0 check to catch upstream prompt/schema bloat and verify lean worker overhead:

```bash
agy --output-format json -p "Output 'PONG' and nothing else"
agy --agent clean --output-format json -p "Output 'PONG' and nothing else"
agy --agent bare  --output-format json -p "Output 'PONG' and nothing else"
```

Compare `usage.input_tokens` across all three profiles (`bare` approximates `clean`'s per-child `worker` baseline).

---

## 5. Documentation & Baseline Sync

Whenever tool schemas, prompt components, workflow capabilities, or baseline versions change:

1. **Update `docs/turn-zero-context.md`**:
   - Update the baseline `agy` version, Turn-0 token metrics, Subset Matrix, verbatim schemas/XML sections, and Custom Agent Directives (`# Principles`) to match live runtime context.
2. **Update `docs/index.html`** (Single Source of Truth for the interactive overlay):
   - Update the title, header version tag, overlay button token counts (`Default`, `clean`, `bare`), and custom `# Principles` blocks.
   - Keep `data-tiers` attributes (`core`, `clean`, `bare`, `default`) synced with every tool and prompt section.
3. **Update `README.md`**:
   - Keep `README.md` anchored on the repository's core intent (workflow-first orchestration, through-session context discipline, and why a lean, zero-overlap Turn-0 baseline matters—not Turn-0 token-golf as a gimmick).
   - Update the Turn-0 Baseline table metrics and baseline CLI version, and confirm links to `docs/turn-zero-context.md`, `docs/decisions.md`, and `docs/index.html` (GitHub Pages) remain intact.
4. **Update `docs/decisions.md`**:
   - Append a new Decision Record (`DR-XXX`) or update an existing one whenever a harness change alters tool selection, `run_workflow`/`call_tool` capabilities, frontmatter behavior, scoping boundaries, or custom directives.
