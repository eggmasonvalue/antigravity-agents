# Automated `agy` Upgrade Watcher, Daemon Restart & Rolling PR Sync

Linux `systemd --user` automation that keeps two things permanently in sync whenever Antigravity (`agy`) ships an update:

1. **Remote Control daemon (`antigravity-cli-daemon.service`)** — automatically restarted whenever `~/.local/bin/agy` is replaced (whether by the daily timer, `agy`'s built-in auto-updater, or manual `agy update`), detected cleanly via `/proc/$MAINPID/exe` `(deleted)` and version tracking.
2. **This repository (`antigravity-agents`)** — automatically runs headless `/agent-maintenance` inside an isolated temporary `git worktree` and creates or force-updates a **single rolling PR** (`chore/sync-agy-latest`), tagged `[structural]` (tool schema, CLI, or `bare` token shift) or `[patch-only]`.

---

## Architecture

| Unit / File | Installed Path | Role |
| :--- | :--- | :--- |
| `agy-update.timer` | `~/.config/systemd/user/agy-update.timer` | Daily off-hours check (`04:30` ± 10m, `Persistent=true`). |
| `agy-update.service` | `~/.config/systemd/user/agy-update.service` | Runs `agy update` and invokes `agy-on-upgrade`. |
| `agy-binary-watch.path` | `~/.config/systemd/user/agy-binary-watch.path` | Kernel `inotify` watcher (`PathChanged=%h/.local/bin/agy`) catching manual or auto-updates immediately. |
| `agy-post-update.service` | `~/.config/systemd/user/agy-post-update.service` | Oneshot unit (`TimeoutStartSec=900`) executing `agy-on-upgrade`. |
| `agy-on-upgrade.sh` | `~/.local/bin/agy-on-upgrade` | `flock`-guarded script handling stale daemon restart, drift/idempotency checks, temp worktree, headless Default `agy` run, and rolling PR creation/update. |
| `~/.config/agy-sync.env` | Generated on install | Stores `AGY_AGENTS_REPO`, rolling branch name, timeout, and optional model pin. |

---

## Install

```bash
# Full setup (daily timer + binary watcher + daemon restart + rolling PR sync)
./scripts/sync/install.sh

# Daemon auto-restart only (for hosts without a repo checkout / push access)
./scripts/sync/install.sh --daemon-only

# Uninstall
./scripts/sync/install.sh --uninstall
```

---

## Manual Testing & Observability

```bash
# Preview what would happen without restarting daemon or touching GitHub
agy-on-upgrade --dry-run

# Force a sync run immediately
agy-on-upgrade --force

# Check watcher and timer status
systemctl --user status agy-binary-watch.path
systemctl --user list-timers agy-update.timer

# Tail recent sync and update logs
journalctl --user -u agy-post-update.service -u agy-update.service -n 50
```

> [!NOTE]
> Once `agy-binary-watch.path` is active, any shell alias/wrapper around `agy update` (e.g. in `~/.bash_aliases`) is no longer needed—the `.path` unit automatically catches every binary replacement.
