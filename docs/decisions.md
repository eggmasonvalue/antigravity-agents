# Architecture Philosophy & Decision Records

Single source of truth for how this repository evaluates Antigravity (`agy`) harness changes and why the current agents are shaped the way they are.

---

## Core Philosophy & Upgrade Evaluation Rubric

Frontier models thrive in ambitious, long-running sessions when the harness acts like a **good manager**:

- **Workflow-first, codemode-inspired execution**: Every sequential tool turn in the main conversation pays another full-prefix read and leaves raw intermediate output in history. Collapsing multi-step exploration, deterministic Python glue/filtering, parallel fan-out, and staged pipelines into `run_workflow` keeps main-session context clean and cuts round-trips.
- **Through-session context discipline**: Protect the context window past Turn 0—bound noisy shell output around `agy`'s runtime behavior and avoid echoing diffs or code already written to disk.
- **Lean by construction, not token-golf**: A lean Turn-0 baseline matters *because of what gets removed*—overlapping delegation tools that create decision ambiguity, prescriptive system-prompt noise that modern models don't need, and global skill/subagent pollution—and because every spawned `worker` compounds that lean baseline across fan-outs.

Apply these six checks whenever auditing a new `agy` release:

1. **Zero-overlap primitive filter**: Add a tool to `tools:` only if it introduces a genuinely distinct capability not subsumed by shell (`run_command`), `run_workflow`, or plain chat. Overlapping tools waste Turn-0 tokens and create decision ambiguity.
2. **Right-size the tier**:
   - Always-needed primitives → `tools:`.
   - Rare, flag-heavy, or situational workflows → private co-located skill (`disable-slash-command: true`).
   - UI-only widgets, quota-heavy orchestrators, or redundant search wrappers → prune.
3. **Audit `run_workflow` runtime capabilities**: Check the live `run_workflow` tool description and runtime namespace for upstream codemode improvements—especially whether `call_tool` is bound and populated with a tool allowlist.
4. **Verify empirically, never trust docs or changelogs**: Test frontmatter fields, tool name resolution, `excludeDefaultComponents` side effects, `call_tool` bindings, and end-to-end `run_workflow` child execution in a scratch workspace before committing changes.
5. **Zero accidental global pollution**: `clean` keeps `subagent: false` so it never leaks into the Default agent's `<subagents>` registry, and `clean`'s private worker and skills live inside `agents/clean/`, never in global `~/.gemini/config/skills/`. Only `bare` is intentionally exposed as `subagent: true` (`DR-009`) so Default sessions gain a lean ~2k read-write worker.
6. **Don't micromanage, and prune obsolete workarounds**: Only add `# Principles` directives for concrete runtime gaps (like `run_command`'s unpaged ~10 KB truncation or duplicate diff echoing)—never police conversational tone. If upstream fixes a gap or exposes finer-grained controls, simplify or remove our workaround.

---

## Decision Records

### DR-001: Make `run_workflow` the Single Native Orchestration Primitive (`agy v1.5.13`)
- **Decision**: Drop `invoke_subagent`, `define_subagent`, `send_message`, and `manage_subagents` from the primary agent; expose `run_workflow` as `clean`'s single native orchestration primitive, keeping `agy-subagents` as a private full-featured CLI escape hatch.
- **Why**:
  1. **Codemode / long-session economics**: Sequential tool loops and multi-turn subagent ping-pong resend the growing main-session prefix on every exchange and pollute main context with raw intermediate outputs. `run_workflow` collapses multi-step exploration, deterministic local Python filtering/glue, parallel fan-out, staged pipelines, isolated Git worktrees (`workspace="branch"`), and stateful multi-turn children into one call returning schema-validated results (`finish`).
  2. **Zero overlap + compounding token savings**: Replacing 4 overlapping native subagent tools (~1,200+ Turn-0 tokens) with 1 `run_workflow` tool (~395 tokens) removes delegation ambiguity, and spawning `type_name="worker"` (~2k Turn-0 tokens/child) instead of the ~8.7k default agent saves ~6.6k tokens per worker—which adds up rapidly across multi-worker runs.
  3. **Escape hatch preserved**: Rare niche sessions requiring steerable, durable CLI sessions (`--conversation`, `--input-format stream-json`) or explicit `--model`/`--effort`/`--sandbox` flags stay fully supported in the private `agy-subagents` skill at ~40 Turn-0 tokens.
- **Revisit if**: Antigravity merges subagents and workflows into a single tool or adds a compelling native capability unreachable via `run_workflow` + CLI.

### DR-002: Collapse `better-agy` and `lean-agy` into `clean` and `bare` (`agy v1.5.13`)
- **Decision**: Ship two distinct roles—**`clean`** (daily-driver human-facing engineer & workflow manager) and **`bare`** (bare-metal leaf executor for headless `-p`/CI, CLI workers, and max solo runway).
- **Why**: Once overlapping native subagent tools are removed, the old split between `better-agy` (native subagents) and `lean-agy` (no native subagents) disappears. The remaining real boundary is **full workspace citizen** (`clean`: rules, skills, MCP, `run_workflow`) vs **stripped execution substrate** (`bare`: `excludeDefaultComponents: true`, `inheritMcp: false`, 6 leaf tools).
- **Revisit if**: A third genuinely non-overlapping operational mode emerges.

### DR-003: Remove `excludeDefaultComponents: true` from `clean`; Keep It on `bare` and `worker` (`agy v1.5.13`)
- **Decision**: Do not set `excludeDefaultComponents: true` on `clean`; retain it on `bare` and `clean`'s private `worker.md`.
- **Why (empirically verified)**: In `v1.2.2`, `excludeDefaultComponents: true` preserved `<identity>`, `<user_information>`, and `<skills>`. By `v1.5.13`, it strips **all** default components—including `<user_information>`, `<user_rules>` (`AGENTS.md`/`GEMINI.md`), and `<skills>` (even explicit frontmatter `skills:`). Omitting it on `clean` still drops `<identity>`, `<conversation_transcript>`, `<work_efficiently>`, `<slash_commands>`, `<subagents>`, and all built-in skills automatically (~49% Turn-0 cut) while keeping workspace rules and private skills working. On `bare` and `worker`, stripping human UI scaffolding (`<artifacts>`, `<communication_style>`, `<slash_commands>`) is a net win (~76% cut), and missing workspace/async mechanics are compensated in ~4 lines of `# Principles` (with `clean` briefing `worker` explicitly).
- **Revisit if**: Antigravity adds granular component opt-out (e.g., excluding `<artifacts>` / `<communication_style>` without dropping `<user_information>`, `<user_rules>`, or `<skills>`).

### DR-004: Privately Co-Locate `worker.md` and Skills Inside `agents/clean/` (`agy v1.5.13`)
- **Decision**: Bundle `worker.md` (`mainAgent: false`, `subagent: true`) and `skills/{run-workflow,agy-subagents}/SKILL.md` (`disable-slash-command: true`) inside `agents/clean/` and bind them via relative frontmatter paths (`agents:` / `skills:`).
- **Why (empirically verified)**:
  1. `agy v1.3.1+` resolves relative `skills:` and `agents:` paths against the custom agent's directory, enabling opt-in per-agent scoping with zero bleed into Default or `bare`.
  2. Custom agents cannot invoke built-in `"self"` or `"research"` (fails with `subagent "self" not found`), and `subagent: false` blocks `run_workflow`—so a private co-located `worker.md` (`subagent: true`) is required for `run_workflow` to work without polluting Default's subagent list.
  3. Custom agents drop the built-in `run-workflow` skill, so `clean` needs a private `run-workflow` skill that also instructs `type_name="worker"`.
  4. Note: Antigravity still lacks per-agent negative filtering (denylisting global/workspace skills from one agent while keeping `<skills>` enabled); opt-in co-location is the cleanest boundary available.
- **Revisit if**: Antigravity exposes built-in `"self"` to custom agents, supports per-agent skill denylists, or natively scopes plugin skills per agent.

### DR-005: Set `inheritMcp: false` on `bare` and `worker`, Keep Inheritance on `clean` (`agy v1.5.13`)
- **Decision**: Lock `inheritMcp: false` on `bare` and `worker`; let `clean` inherit user/workspace MCP servers.
- **Why**: Connected MCP servers can inject thousands of tool schema tokens silently. `clean` is the daily driver where users expect configured MCP tools to work; `bare` and leaf `worker` instances prioritize deterministic ~2k Turn-0 cost.
- **Revisit if**: Antigravity moves all MCP tools strictly to zero-Turn-0 lazy discovery.

### DR-006: Scope `# Principles` to Concrete Context Leaks, Not Conversational Tone (`agy v1.5.13`)
- **Decision**: Focus `Context Discipline` on `run_command`'s unpaged ~10 KB middle-dropping output (`PAGER=cat`) using safe native bounds (`git log -n`, `rg -l`, summary flags) without hiding errors or breaking exit codes, plus avoiding pasting code blocks/raw diffs/file recaps already written to disk—with **no** directive restricting conversational tone or micromanaging `read_file` (which already enforces its own 800-line / 46 KB cap).
- **Why**: Tool outputs and echoed code blocks persist in conversation history and compound across every subsequent turn, whereas prescribing `| head`/`| tail` or aggressive `read_file` slicing risks `SIGPIPE`, masked exit codes, and extra round-trips. Conversational style with a human belongs to the model and project context, not the harness.
- **Revisit if**: `run_command` gains tighter context-friendly defaults that eliminate middle-truncation surprises and ~10 KB history churn.

### DR-007: Prune `update_steps` UI Checklist Tool (`agy v1.5.17`)
- **Decision**: Exclude `update_steps` (added in `agy v1.5.16`) from `clean`, `bare`, and `worker`.
- **Why**: `update_steps` is a UI-only live step checklist widget rendered above the CLI prompt. Its verbose schema costs ~620 Turn-0 tokens and instructs the model to emit extra step-transition tool calls (including a trailing all-done call before the final reply) alongside mandatory per-step progress narration—violating both the zero-overlap / UI-widget filter and anti-micromanagement principles.
- **Revisit if**: `update_steps` becomes required for durable checkpoint/resume semantics or sheds its Turn-0 schema bloat and mandatory narration turns.

### DR-008: Pair Local Python with `worker` Inside `run_workflow` Until Upstream Exposes `call_tool` (`agy v1.5.21`)
- **Decision**: Document deterministic local Python (`subprocess`, `pathlib`, `json`, `re`) + `agent(..., type_name="worker")` in `clean`'s `run-workflow` skill, and omit `call_tool` usage until the harness actually binds and populates it.
- **Why (empirically verified)**: Built-in `run-workflow` documents `call_tool(name, **args)` as available *"Where the `run_workflow` tool description lists tools for `call_tool`."* In current `agy` sessions, `run_workflow`'s description does not list a `call_tool` allowlist and calling `call_tool` inside a workflow script raises `NameError: name 'call_tool' is not defined`. Leaving dead `call_tool` instructions in `clean`'s skill would cause broken workflow scripts.
- **Revisit if**: An `agy` upgrade advertises `call_tool` tools in `run_workflow`'s live tool description and empirical testing confirms `call_tool` is bound in the script namespace—at which point we should immediately update `clean`'s `run-workflow` skill and `# Principles` to chain harness/MCP tools programmatically in code.

### DR-009: Expose `bare` as an Intentional Subagent (`subagent: true`) for Default Sessions (`agy v1.5.21`)
- **Decision**: Set `subagent: true` on `agents/bare.md` (with a description explicitly stating no MCP/skills/repo rules are inherited), while keeping `clean` at `subagent: false` and `clean/worker.md` privately scoped.
- **Why**: Some surfaces (such as Antigravity mobile Remote Control) force the Default agent rather than allowing a custom main agent. Default ships only `self` (~9.6k+ tokens), `research` (read-only/no-network), and `image-generator`—no lean read-write worker. Exposing `bare` gives Default sessions a ~2.1k-token read-write worker for both `invoke_subagent(TypeName="bare")` and `run_workflow(..., type_name="bare")` at ~30 Turn-0 tokens in Default's `<subagents>` list and zero Turn-0 cost to `clean` (which drops `<subagents>`). `clean` still retains its private `worker.md` for `finish`-oriented workflow execution.
- **Revisit if**: Antigravity adds a built-in lean read-write subagent to Default or allows selecting custom main agents across all surfaces (including mobile Remote Control).
