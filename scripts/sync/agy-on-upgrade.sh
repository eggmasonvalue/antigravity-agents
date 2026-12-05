#!/usr/bin/env bash
set -euo pipefail

# agy-on-upgrade.sh
# Triggered by systemd (agy-binary-watch.path / agy-update.service) or run manually.
# 1. Restarts antigravity-cli-daemon.service if it is running on a stale binary.
# 2. If agy version shifted ahead of origin/main (and any open sync PR), runs
#    headless /agent-maintenance in an isolated git worktree and creates or
#    force-updates a single rolling PR (default branch: chore/sync-agy-latest).

export PATH="${HOME}/.local/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

CONFIG_FILE="${XDG_CONFIG_HOME:-${HOME}/.config}/agy-sync.env"
STATE_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/agy-sync"
LOCK_FILE="${STATE_DIR}/lock"
VERSION_FILE="${STATE_DIR}/last-version"
DAEMON_UNIT="antigravity-cli-daemon.service"

# Defaults (overridable via ~/.config/agy-sync.env)
AGY_AGENTS_REPO="${AGY_AGENTS_REPO:-}"
AGY_SYNC_BRANCH="${AGY_SYNC_BRANCH:-chore/sync-agy-latest}"
AGY_SYNC_DAEMON_ONLY="${AGY_SYNC_DAEMON_ONLY:-false}"
AGY_SYNC_TIMEOUT="${AGY_SYNC_TIMEOUT:-600s}"
AGY_SYNC_MODEL="${AGY_SYNC_MODEL:-}"

if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
fi

DRY_RUN=false
FORCE=false
DAEMON_ONLY="${AGY_SYNC_DAEMON_ONLY}"

usage() {
    cat <<'EOF'
Usage: agy-on-upgrade [OPTIONS]

Options:
  --daemon-only   Only check/restart antigravity-cli-daemon.service; skip repo PR sync
  --force         Force daemon restart and PR sync even if already at current version
  --dry-run       Show what would happen without restarting daemon or running agy sync
  -h, --help      Show this help
EOF
}

for arg in "$@"; do
    case "$arg" in
        --daemon-only) DAEMON_ONLY=true ;;
        --force)       FORCE=true ;;
        --dry-run)     DRY_RUN=true ;;
        -h|--help)     usage; exit 0 ;;
        *)
            echo "[agy-on-upgrade] Unknown option: $arg" >&2
            usage >&2
            exit 2
            ;;
    esac
done

log() {
    echo "[agy-on-upgrade $(date -Iseconds)] $*"
}

mkdir -p "$STATE_DIR"

# Serialize concurrent triggers (e.g. .path watcher + daily timer ExecStartPost)
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    log "Another agy-on-upgrade instance is already running; exiting."
    exit 0
fi

# Brief settle wait when triggered live by inotify so atomic binary replace completes
if [ "$DRY_RUN" = false ]; then
    sleep 2
fi

if ! command -v agy >/dev/null 2>&1; then
    log "ERROR: agy binary not found in PATH ($PATH)"
    exit 1
fi

CURRENT_VER="$(agy --version 2>/dev/null | head -n 1 | tr -d '[:space:]')"
if [ -z "$CURRENT_VER" ]; then
    log "ERROR: failed to read agy --version"
    exit 1
fi

LAST_VER=""
if [ -f "$VERSION_FILE" ]; then
    LAST_VER="$(tr -d '[:space:]' < "$VERSION_FILE")"
fi

log "Detected agy v${CURRENT_VER} (last recorded: ${LAST_VER:-none})"

# ---------------------------------------------------------------------------
# Phase 1: Restart antigravity-cli-daemon.service if running on a stale binary
# ---------------------------------------------------------------------------
restart_daemon_if_stale() {
    if ! command -v systemctl >/dev/null 2>&1; then
        log "systemctl unavailable; skipping daemon check."
        return 0
    fi

    if ! systemctl --user is-active --quiet "$DAEMON_UNIT" 2>/dev/null; then
        log "${DAEMON_UNIT} is not active; nothing to restart."
        return 0
    fi

    local main_pid exe_link reason=""
    main_pid="$(systemctl --user show -p MainPID --value "$DAEMON_UNIT" 2>/dev/null || echo 0)"
    exe_link=""
    if [ -n "$main_pid" ] && [ "$main_pid" -gt 0 ] 2>/dev/null; then
        exe_link="$(readlink "/proc/${main_pid}/exe" 2>/dev/null || true)"
    fi

    if [[ "$exe_link" == *"(deleted)"* ]]; then
        reason="daemon PID ${main_pid} is executing deleted binary (${exe_link})"
    elif [ -n "$LAST_VER" ] && [ "$LAST_VER" != "$CURRENT_VER" ]; then
        reason="agy version shifted (${LAST_VER} -> ${CURRENT_VER})"
    elif [ "$FORCE" = true ]; then
        reason="--force requested"
    fi

    if [ -n "$reason" ]; then
        if [ "$DRY_RUN" = true ]; then
            log "[dry-run] Would restart ${DAEMON_UNIT} (${reason})"
        else
            log "Restarting ${DAEMON_UNIT} (${reason})..."
            systemctl --user restart "$DAEMON_UNIT"
            log "Restarted ${DAEMON_UNIT} successfully."
        fi
    else
        log "${DAEMON_UNIT} (PID ${main_pid}) is already running current binary (${exe_link:-unknown})."
    fi
}

restart_daemon_if_stale

if [ "$DAEMON_ONLY" = true ]; then
    log "Daemon-only mode active; skipping repository sync."
    [ "$DRY_RUN" = false ] && printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
    exit 0
fi

# ---------------------------------------------------------------------------
# Phase 2: Check whether antigravity-agents needs a rolling PR sync
# ---------------------------------------------------------------------------
if [ -z "$AGY_AGENTS_REPO" ] || [ ! -d "${AGY_AGENTS_REPO}/.git" ]; then
    log "AGY_AGENTS_REPO (${AGY_AGENTS_REPO:-unset}) is not a valid git repo; skipping PR sync."
    [ "$DRY_RUN" = false ] && printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
    exit 0
fi

for req in git gh python3 jq; do
    if ! command -v "$req" >/dev/null 2>&1; then
        log "ERROR: required tool '$req' not found in PATH."
        exit 1
    fi
done

parse_readme_ver() {
    local ref="$1"
    git -C "$AGY_AGENTS_REPO" show "${ref}:README.md" 2>/dev/null | \
        python3 -c 'import re, sys; m = re.search(r"agy v(\d+\.\d+\.\d+)", sys.stdin.read()); print(m.group(1) if m else "")'
}

log "Fetching origin in ${AGY_AGENTS_REPO}..."
git -C "$AGY_AGENTS_REPO" fetch --prune origin

MAIN_VER="$(parse_readme_ver "origin/main")"
log "origin/main baseline: v${MAIN_VER:-unknown}"

if [ "$FORCE" = false ] && [ "$MAIN_VER" = "$CURRENT_VER" ]; then
    log "origin/main is already synced to v${CURRENT_VER}; nothing to do."
    [ "$DRY_RUN" = false ] && printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
    exit 0
fi

OPEN_ROLLING_PR="$(cd "$AGY_AGENTS_REPO" && gh pr list --head "$AGY_SYNC_BRANCH" --state open --json number --jq '.[0].number // empty')"
if [ -n "$OPEN_ROLLING_PR" ]; then
    ROLLING_VER="$(parse_readme_ver "origin/${AGY_SYNC_BRANCH}")"
    log "Found open rolling PR #${OPEN_ROLLING_PR} on ${AGY_SYNC_BRANCH} (v${ROLLING_VER:-unknown})"
    if [ "$FORCE" = false ] && [ "$ROLLING_VER" = "$CURRENT_VER" ]; then
        log "Rolling PR #${OPEN_ROLLING_PR} is already at v${CURRENT_VER}; nothing to do."
        [ "$DRY_RUN" = false ] && printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
        exit 0
    fi
fi

# Avoid duplicating an already-open manual sync PR for this exact version
OTHER_PR="$(cd "$AGY_AGENTS_REPO" && gh pr list --state open --search "v${CURRENT_VER} in:title" --json number,headRefName --jq ".[] | select(.headRefName != \"${AGY_SYNC_BRANCH}\") | .number" | head -n 1)"
if [ "$FORCE" = false ] && [ -n "$OTHER_PR" ]; then
    log "Open PR #${OTHER_PR} already covers v${CURRENT_VER}; skipping duplicate rolling PR."
    [ "$DRY_RUN" = false ] && printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
    exit 0
fi

if [ "$DRY_RUN" = true ]; then
    if [ -n "$OPEN_ROLLING_PR" ]; then
        log "[dry-run] Would run headless /agent-maintenance in temp worktree (v${MAIN_VER:-unknown} -> v${CURRENT_VER}) and update rolling PR #${OPEN_ROLLING_PR} (${AGY_SYNC_BRANCH})."
    else
        log "[dry-run] Would run headless /agent-maintenance in temp worktree (v${MAIN_VER:-unknown} -> v${CURRENT_VER}) and open rolling PR on ${AGY_SYNC_BRANCH}."
    fi
    exit 0
fi

# ---------------------------------------------------------------------------
# Phase 3: Isolated worktree + headless Default agy /agent-maintenance run
# ---------------------------------------------------------------------------
WT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agy-sync-XXXXXX")"
SUMMARY_FILE="${WT_DIR}/.agy-sync-summary.json"
AGENT_LOG="${STATE_DIR}/last-agent-run.json"

cleanup() {
    if [ -n "${WT_DIR:-}" ] && [ -d "$WT_DIR" ]; then
        git -C "$AGY_AGENTS_REPO" worktree remove --force "$WT_DIR" >/dev/null 2>&1 || rm -rf "$WT_DIR"
    fi
}
trap cleanup EXIT

log "Creating isolated worktree at ${WT_DIR} from origin/main..."
git -C "$AGY_AGENTS_REPO" worktree add --detach "$WT_DIR" origin/main >/dev/null
git -C "$WT_DIR" checkout -B "$AGY_SYNC_BRANCH" >/dev/null

PROMPT="$(cat <<EOF
You are running an automated /agent-maintenance sync inside an isolated git worktree for agy v${CURRENT_VER} (origin/main is at v${MAIN_VER:-unknown}).

Follow .agents/skills/agent-maintenance/SKILL.md and docs/decisions.md strictly:
1. Read docs/decisions.md and .agents/skills/agent-maintenance/SKILL.md.
2. Inspect agy changelog (v${MAIN_VER:-unknown} -> v${CURRENT_VER}), agy --help, built-in ~/.gemini/antigravity-cli/builtin/skills/run-workflow/SKILL.md, and your own live tool declarations in this Default session.
3. Audit agents/clean/agent.md, agents/clean/worker.md, agents/bare.md, agents/clean/skills/run-workflow/SKILL.md, and agents/clean/skills/agy-subagents/SKILL.md. Update only what changed or triggered a DR-* revisit trigger (plus the version header in agy-subagents/SKILL.md).
4. Run ./scripts/install.sh --local, verify agy agents, run the clean run_workflow smoke test (type_name="worker"), and run the 3 Turn-0 JSON benchmarks (default, clean, bare).
5. Sync docs/turn-zero-context.md, docs/index.html, README.md, and (only if a DR-* trigger fired) docs/decisions.md.
6. Write a JSON summary file to ${SUMMARY_FILE} with this exact shape:
{
  "severity": "structural" or "patch-only",
  "summary_bullets": ["concise bullet 1", "concise bullet 2"],
  "dr_triggers_fired": [],
  "smoke_test_passed": true,
  "tokens": { "default": 0, "clean": 0, "bare": 0 }
}
Use "structural" if any tool schema, built-in skill/workflow primitive, call_tool availability, CLI flag, frontmatter capability, DR-* trigger, or bare Turn-0 token count changed; otherwise use "patch-only".
7. Do NOT run git commit, git push, or gh pr — leave edits unstaged/staged in the worktree for the caller script.
EOF
)"

AGY_ARGS=(
    --mode accept-edits
    --output-format json
    --print-timeout "$AGY_SYNC_TIMEOUT"
)
if [ -n "$AGY_SYNC_MODEL" ]; then
    AGY_ARGS+=(--model "$AGY_SYNC_MODEL")
fi

log "Running headless Default agy maintenance audit (timeout: ${AGY_SYNC_TIMEOUT})..."
(
    cd "$WT_DIR"
    agy "${AGY_ARGS[@]}" -p "$PROMPT" > "$AGENT_LOG"
)
log "Headless agy run finished."

# Parse summary JSON (if written) and remove it before staging git changes
SEVERITY="patch-only"
SUMMARY_BULLETS="- Synced agents and baseline docs for agy v${CURRENT_VER}."
DR_TRIGGERS="None"
SMOKE_STATUS="unknown"
TOK_DEF="n/a"
TOK_CLEAN="n/a"
TOK_BARE="n/a"

if [ -f "$SUMMARY_FILE" ] && jq empty "$SUMMARY_FILE" >/dev/null 2>&1; then
    SEVERITY="$(jq -r '.severity // "patch-only"' "$SUMMARY_FILE")"
    if [ "$SEVERITY" != "structural" ] && [ "$SEVERITY" != "patch-only" ]; then
        SEVERITY="patch-only"
    fi
    BULLETS_RAW="$(jq -r '(.summary_bullets // [])[] | "- " + .' "$SUMMARY_FILE")"
    [ -n "$BULLETS_RAW" ] && SUMMARY_BULLETS="$BULLETS_RAW"
    DR_RAW="$(jq -r 'if (.dr_triggers_fired // [] | length) == 0 then "None" else (.dr_triggers_fired | join(", ")) end' "$SUMMARY_FILE")"
    [ -n "$DR_RAW" ] && DR_TRIGGERS="$DR_RAW"
    SMOKE_STATUS="$(jq -r 'if .smoke_test_passed == true then "Passed" elif .smoke_test_passed == false then "Failed" else "Unknown" end' "$SUMMARY_FILE")"
    TOK_DEF="$(jq -r '.tokens.default // "n/a"' "$SUMMARY_FILE")"
    TOK_CLEAN="$(jq -r '.tokens.clean // "n/a"' "$SUMMARY_FILE")"
    TOK_BARE="$(jq -r '.tokens.bare // "n/a"' "$SUMMARY_FILE")"
fi
rm -f "$SUMMARY_FILE"

if [ -z "$(git -C "$WT_DIR" status --porcelain)" ]; then
    log "No tracked file changes produced; skipping commit/PR."
    printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
    exit 0
fi

# Commit and force-update rolling branch
git -C "$WT_DIR" add -A
git -C "$WT_DIR" commit -m "chore: sync agents and baseline docs for agy v${CURRENT_VER}" >/dev/null

if git -C "$AGY_AGENTS_REPO" show-ref --verify --quiet "refs/remotes/origin/${AGY_SYNC_BRANCH}"; then
    git -C "$WT_DIR" push --force-with-lease origin "HEAD:${AGY_SYNC_BRANCH}"
else
    git -C "$WT_DIR" push -u origin "HEAD:${AGY_SYNC_BRANCH}"
fi

PR_TITLE="chore: sync agents and baseline docs for agy v${CURRENT_VER} [${SEVERITY}]"
PR_BODY="$(cat <<EOF
Automated rolling sync triggered by \`agy v${MAIN_VER:-unknown}\` → \`v${CURRENT_VER}\`.

## Change Classification
- **Severity**: \`${SEVERITY}\` $([ "$SEVERITY" = "structural" ] && echo "— tool schema, CLI, or token shift detected (review soon)" || echo "— patch/baseline refresh only (merge whenever convenient)")
- **DR Revisit Triggers Fired**: ${DR_TRIGGERS}
- **\`clean\` \`run_workflow\` Smoke Test**: ${SMOKE_STATUS}

## Summary
${SUMMARY_BULLETS}

## Turn-0 Baseline (\`agy v${CURRENT_VER}\`)
| Profile | Turn-0 Tokens |
| :--- | :---: |
| **Default** | \`${TOK_DEF}\` |
| **\`clean\`** | \`${TOK_CLEAN}\` |
| **\`bare\`** | \`${TOK_BARE}\` |

*(Rolling branch \`${AGY_SYNC_BRANCH}\` is force-updated on subsequent \`agy\` releases until merged.)*
EOF
)"

if [ -n "$OPEN_ROLLING_PR" ]; then
    log "Updating existing rolling PR #${OPEN_ROLLING_PR}..."
    (cd "$WT_DIR" && gh pr edit "$OPEN_ROLLING_PR" --title "$PR_TITLE" --body "$PR_BODY")
else
    log "Opening new rolling PR on ${AGY_SYNC_BRANCH}..."
    (cd "$WT_DIR" && gh pr create --base main --head "$AGY_SYNC_BRANCH" --title "$PR_TITLE" --body "$PR_BODY")
fi

# Sync local agents from the updated worktree so host immediately runs latest
"${WT_DIR}/scripts/install.sh" --local >/dev/null
printf '%s\n' "$CURRENT_VER" > "$VERSION_FILE"
log "Sync complete for agy v${CURRENT_VER}."
