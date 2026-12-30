# AGENTS.md — canonical operating guide for `u2giants/ansible`

Repository-local task routing is declared in `.ai-devops/task-gates.json` and
verified by `tests/test-task-gates.sh`. Every path remains infrastructure-classed;
acknowledgement and owner-request flags cannot bypass mutation or production
refusals. Required proof is read-only. Exact resource and action authorization
must be followed by a separately reviewed policy change before mutation can run.
The repository declares `reviewed-production-dispatch` (owner ruling 2026-10-20,
issue #17, central popcre/ai-devops#1898): a production dispatch runs only with the owner's
authorization of that exact change, given with `--acknowledge`. No AI reviewer approval is needed
(owner ruling 2026-10-29, popcre/ai-devops#2041), and no policy change for a dispatch by this route.

> Read this file first. It is the single source of truth for working in this repo. Load other
> docs only when the **Documentation map** below says you need them — do **not** ingest every
> `.md` file.

**Ask staff only in a shared group chat (owner rule, 2026-12-22).** An AI never messages a staff member privately. It asks in the Teams group with that person, Albert and Albert's Claude, named `<Name>+Claude+Albert`. This grants no permission to send. [Full rule](https://github.com/popcre/shared-db/blob/main/docs/business-rules/company-operations-and-systems-of-record.md#ops-10-ai-asks-staff-only-in-a-shared-group-chat).

## 1. Project summary

This repo manages the **host/OS layer** of one Hetzner VPS (`hetz`) as code, using **Ansible**
plus a **GitHub Actions apply pipeline**. It turns a hand-built "pet" server into something
rebuildable from code: packages, users, firewall, DNS hardening, the Docker *engine* config,
system cron, host systemd units (Cloudflare Tunnel 1, the backup watchdog), and glue scripts.

- **Who uses it:** a solo "vibe-coder" owner who drives changes through AI sessions and approves
  diffs, plus any AI session (Claude Code, Codex) that might touch the server.
- **Key moving parts:** `roles/` (one role per host concern), `playbooks/site.yml` (entrypoint,
  phase-gated), `inventory/` (hosts + non-secret vars), `.github/workflows/` (check / apply /
  drift / task gates), secrets from **1Password** at apply time.
- **Outcome that matters — THE MISSION (read [`docs/DISASTER-RECOVERY.md`](docs/DISASTER-RECOVERY.md)):**
  the owner is not a sysadmin and must remember NOTHING. Success = they say **"rebuild everything"**
  and the whole `hetz` environment is reconstructed from GitHub + backrest backups + 1Password +
  this repo, authenticating only when prompted. So **every piece of software on the box must be
  reproducible from Ansible (host) or Coolify+GitHub (apps)** — closing that gap is the active work
  ([`docs/RECOVERY-GAP-PLAN.md`](docs/RECOVERY-GAP-PLAN.md)). Also: the serialized apply path stops
  ~7 concurrent AI sessions from causing conflicting drift.

**Scope boundary (the most important rule): Ansible owns the host. Coolify owns the apps.**
Never manage application containers or Coolify-owned resources here — it causes reconcile loops.

## Multi-model AI note

There is no universal ignore-file standard across AI coding tools.

`.claudeignore` works for Claude Code.

When using any other AI tool, paste this file as your first message and follow the instructions in the "What to ignore" section.

## 2. Documentation map: what to read for each task

Always start with:

- `AGENTS.md`

Then load additional docs only when relevant:

| Task / question | Read these docs | Usually do not need |
|---|---|---|
| Understand WHY this project exists (the mission) | `docs/DISASTER-RECOVERY.md`, `docs/RECOVERY-GAP-PLAN.md` | role internals until needed |
| Actually rebuild the server from scratch | `docs/RUNBOOK-REBUILD.md`, `docs/DISASTER-RECOVERY.md` | individual role READMEs |
| Bring the DO backup-wiz droplet under this pipeline | `docs/DROPLET-ADOPTION-PLAN.md`, [issue #10](https://github.com/u2giants/ansible/issues/10) | Hetz-only role internals |
| Quick repo orientation | `README.md`, `AGENTS.md` | `docs/ANSIBLE-IMPLEMENTATION-PLAN.md` (long); role READMEs |
| Modify a host role's behavior | `AGENTS.md`, the relevant `roles/<role>/README.md`, `docs/architecture.md` | `docs/deployment.md` unless the apply flow changes |
| Add/change config, vars, secrets, runtime settings | `AGENTS.md`, `docs/configuration.md`, `docs/deployment.md` if CI/runtime is affected | unrelated role READMEs |
| Change local setup / how to run, lint, test, apply | `AGENTS.md`, `docs/development.md`, `ansible.cfg`, `requirements.yml` | `docs/deployment.md` unless CI changes |
| Manage Windows/Ubuntu developer computers | `AGENTS.md`, `docs/dev-computers.md`, `playbooks/dev-computers.yml`, `roles/dev_windows/`, `roles/dev_ubuntu/` | Production Hetz roles |
| Change deployment, CI/CD, the apply pipeline, rollback | `AGENTS.md`, `docs/deployment.md`, `.github/workflows/*`, `docs/configuration.md` | `docs/development.md` unless local flow changes |
| Change firewall / docker / cloudflared (risky roles) | `AGENTS.md`, `docs/architecture.md`, that role's README, `docs/ANSIBLE-IMPLEMENTATION-PLAN.md` §4a | unrelated roles |
| Investigate an incident or breakage | `AGENTS.md` (Critical incidents §13), `docs/incidents/*`, `HANDOFF.md` if present, `docs/DISCOVERY-2026-06-23.md` | unrelated role READMEs |
| Continue unfinished work | `AGENTS.md`, **`HANDOFF.md`**, docs named inside it | docs unrelated to the handoff scope |
| Understand the full original brief / rationale | `docs/ANSIBLE-IMPLEMENTATION-PLAN.md` | everything else until you need it |
| Claude Code session | `CLAUDE.md`, then `AGENTS.md` | other docs unless the task needs them |
| Documentation-only cleanup | `AGENTS.md`, `README.md`, affected `docs/*`, role READMEs only where relevant | role source except to verify accuracy |
| Change task routing or protected-action gates | `AGENTS.md`, `.ai-devops/task-gates.json`, `docs/phase-4-task-gates-rollout.md` | role source unless its classification changes |

If `HANDOFF.md` exists, it is **required reading** for any continuation work.

## 3. Repository structure

| Path | What it is | Category |
|---|---|---|
| `playbooks/site.yml` | The only entrypoint; applies roles, phase-tagged (`phase1`/`phase2`) | project-owned |
| `roles/<name>/` | One role per host concern (tasks/handlers/defaults/files/templates + README) | project-owned |
| `inventory/hosts.ini` | Hosts: `[hetzner]`, `[scratch]` (placeholder), `[do_backup_wiz]` (placeholder) | project-owned |
| `inventory/group_vars/all.yml` | Non-secret vars; reconciled with live state | project-owned |
| `.ai-devops/task-gates.json` | repository-wide infrastructure classification and protected-action refusals | project-owned |
| `.github/workflows/` | `check.yml`, `apply.yml`, `drift.yml`, `task-gates.yml` | project-owned |
| `tests/` | recovery, policy, and idempotency checks used by CI | project-owned |
| `files/cloud-init/` | First-boot bootstrap template (`user-data.yaml.j2`) | project-owned |
| `bin/discover.sh` | Read-only live-state capture script (run on the box) | project-owned (script) |
| `docs/` | Plan, discovery report, status, and topic docs | docs |
| `ansible.cfg`, `requirements.yml`, `.ansible-lint`, `.gitattributes`, `.gitignore` | Tooling/config | project-owned |
| `discovery/` | Local output of `bin/discover.sh` (host internals) | **gitignored, not in repo** |

There is **no** vendored/third-party/generated code and **no** build artifacts in this repo —
everything is project-owned Ansible/YAML/Markdown. `roles/backrest_watchdog/files/*` are vendored
**verbatim from the live box** (canonical source: the `backrest-wiz` repo) — see quirks §11.

## 4. Prime Directive: custom-code boundary

Project-owned code lives here (edit freely, with care):

- `roles/` — all host configuration logic
- `playbooks/`
- `inventory/`
- `files/`, `bin/`
- `.github/workflows/`
- `docs/`

**The harder boundary is operational, not just paths:** this repo manages the **host/glue layer
only**. Everything Coolify manages (the ~20 app containers, the Traefik/`coolify-proxy` dynamic
config, Cloudflare Tunnels 2 & 3) is **off-limits** — do not add roles that touch it. When in
doubt, see `docs/architecture.md` and `docs/ANSIBLE-IMPLEMENTATION-PLAN.md` §2–§3.

## 5. Core modification inventory

This repo does not modify any files outside its own project-owned areas — it is a standalone
Ansible project with no vendored/framework code to patch. **There are no out-of-boundary
modifications.** (Ansible *applies* changes to the live host's `/etc`, systemd, etc., but those
are managed declaratively by roles, not source files in this repo.)

## 6. Task-to-file navigation: what to edit for common changes

| Task | Files to touch | Files NOT to touch |
|---|---|---|
| Add/remove an apt package or base setting | `inventory/group_vars/all.yml` (`base_packages`), `roles/base/` | role files for unrelated concerns |
| Change DNS fallback servers | `inventory/group_vars/all.yml` (`dns_fallback_servers`), `roles/dns_hardening/` | `roles/docker/` (separate DNS concern) |
| Change Docker daemon config | `roles/docker/files/daemon.json` (verbatim), `roles/docker/` | anything that restarts Docker automatically |
| Change firewall (SSH) rules | `roles/firewall/` + `firewall_ssh_trusted_v4/v6`, `firewall_ssh_public_ports` in defaults | Docker/Tailscale/fail2ban chains; never a full-table capture |
| Add/change a cron entry | `inventory/group_vars/all.yml` (`cron_glue_entries`), `roles/cron_glue/` | the keeper scripts under `/worksp/hiclaw/` (owned by HiClaw repo) |
| Remove an exact retired host file | `roles/retired_platform_cleanup/` | Coolify apps, containers, proxy state, certificates, or volumes |
| Contain the retired public memory publisher | `roles/memory_sync_containment/`, `cron_glue_entries` | private memory contents or application data |
| Install or update the AI workflow toolkit | `roles/ai_devops_toolkit/`, its pinned vars, the one toolkit 1Password SA token file (#17) | Coolify apps, containers, or other machine-local secrets |
| Manage Cloudflare Tunnel 1 | `roles/cloudflared_coolify/` | Tunnels 2 & 3 (Coolify-managed) |
| Add an SSH public key for `ai` | `inventory/group_vars/all.yml` (`users_authorized_keys`) | private keys (never commit) |
| Change the apply/CI flow | `.github/workflows/apply.yml` / `check.yml` / `drift.yml` / `task-gates.yml` | the `concurrency: apply-hetzner` guard (serialization) |
| Add a new host concern | new `roles/<name>/`, wire into `playbooks/site.yml` with a phase tag | existing roles unless related |

## 7. Data model and external identifiers

This repo has no database. The "identifiers" are host/infra facts (non-secret) that must not be
casually changed:

| Entity/System | Identifier | Where defined | Notes |
|---|---|---|---|
| Managed host | `hetz` | `inventory/hosts.ini`, live | Ubuntu 24.04.4, kernel 6.8, tz `America/New_York` |
| Host public IP | `178.156.180.212` | live / docs | Hetzner VPS |
| Host Tailscale IP | `100.66.37.58` | `inventory/hosts.ini` | preferred connection path; SSH lifeline |
| Domain | `designflow.app` | docs / Cloudflare | DNS on Cloudflare |
| Docker engine | pinned `5:29.6.0-1~ubuntu.24.04~noble` | `group_vars` / `roles/docker/defaults` | held; never auto-upgraded |
| Cloudflare Tunnel 1 | `cloudflared-coolify.service` | `roles/cloudflared_coolify/` | host systemd unit; token in 1Password |
| 1Password vault | `vibe_coding` | `docs/*`, workflows | all secrets live here; injected at apply time |
| Phase gates | `enable_phase1` (true), `enable_phase2` (false), `ENABLE_AUTO_APPLY` (GH repo var, true) | `group_vars`, `apply.yml` | control what runs/applies |

## 8. Container and service inventory

**This repo does not own any long-running containers.** (The `popcrm-*` timer jobs may start a
container that ends with the job: `roles/popcrm_worker_jobs`.) The ~20 application containers and the
`coolify-proxy` (Traefik) are owned by **Coolify** and are out of scope — do not manage them
here. See `docs/ANSIBLE-IMPLEMENTATION-PLAN.md` §2.1.

Host-level systemd services/units that **this repo manages or relies on**:

| Service/unit | Purpose | Managed by | Notes |
|---|---|---|---|
| `cloudflared-coolify.service` | Cloudflare Tunnel 1 (`coolify.designflow.app`) | `roles/cloudflared_coolify` (Phase 2, gated) | Tunnels 2/3 are Coolify's — never touch |
| `backrest-dump-watchdog.timer` + `.service` | Self-heal backrest backup agent after docker.sock staleness | `roles/backrest_watchdog` (Phase 1, applied) | units vendored verbatim from `backrest-wiz` |
| `popcrm-worker-failure-notify@.service` | OnFailure email notifier for the five POP CRM worker units (popcrm-web #64); alerts to u2giants@gmail.com via Brevo | `roles/popcrm_worker_notify` (Phase 1) | adds `OnFailure=` drop-ins only; worker units are owned by `popcrm_worker_jobs`; needs one-time `/etc/popcrm-worker-notify.env` (0600) |
| `popcrm-outlook-ingest`, `-reroute`, `-contact-sync`, `-summarize`, `-apply-ignore-rules` `.service` | The five POP CRM timer jobs (popcrm-web#102) | `roles/popcrm_worker_jobs` (exact tag only, not in Phase 1) | per job: a short container from the live `popcrm-worker` image, or the previous server folder; timers stay owned by popcrm-web |
| `search-health-check.timer` + `.service` | Checks the PopDAM text search service every 5 minutes; one email per outage (popdam3#2190) | `roles/search_health_alert` (Phase 1) | sends through the `popcrm_worker_notify` mailer and its env file; `search-health-test-email.service` runs only on an explicit tag |
| `popcrm-service-watch.timer` + `.service` | Checks the always-on POP CRM service and its error reports every 5 minutes; emails when it stops, works again or staff screens fail (popcrm-web#138) | `roles/popcrm_service_watch` (Phase 1) | reads container logs only, never changes a container; same mailer and env file; the `-drill` service runs only on an explicit tag |
| `dns-watchdog.timer` + `.service` | Self-heal host DNS (restart `systemd-resolved`) if external resolution breaks | `roles/dns_watchdog` (Phase 1) | script in `/usr/local/sbin`; vendored verbatim; counterpart to `dns_hardening` |
| `headroom.service`, `headroom-zcode.service`, `zcode-headroom-tls.service` + PERF cron | Headroom AI proxies (:8787 Claude, :8788 Z.ai) and ZCode TLS front (:8443) | `roles/headroom_proxy` (Phase 1) | vendored verbatim 2026-10-20; TLS CA regenerated if absent |
| `gemini-mcp.service` | Retired Gemini MCP bridge — disabled/inactive since 2026-03, referenced nowhere | not managed (intentionally not restored) | left on disk untouched; see issue #17 |
| `systemd-resolved` | Host DNS; fallback-dns drop-in | `roles/dns_hardening` (Phase 1, applied) | restarted by the role on change |
| `systemd-journald` | Logs; size cap drop-in | `roles/base` (Phase 1, applied) | restarted by the role on change |
| `docker.service` | Engine; `daemon.json` only | `roles/docker` (Phase 2, gated) | **never auto-restarted** by Ansible |
| `fail2ban`, `netfilter-persistent` | Firewall/ban persistence | `roles/firewall` (Phase 2, gated) | enabled/ensured running |

## 9. What to ignore

These exist (or are produced locally) but should not consume AI context:

- `discovery/` — local output of `bin/discover.sh` (host ports/iptables/config dumps); gitignored.
- `.ansible/`, `fact_cache/`, `*.retry`, `*.log` — Ansible runtime cruft.
- `.git/`
- `.ai/` — ignored local independent-review reports and lifecycle evidence.
- `docs/ANSIBLE-IMPLEMENTATION-PLAN.md` is **long (480+ lines)** — read it only when you need the
  full original rationale/landmines, not for routine edits.

This matches `.claudeignore` / `.cursorignore`.

## 10. Intentional quirks and non-obvious decisions

### daemon.json contains a `dns` key

Looks like: a violation of "no dns key in daemon.json" from the original plan §3.3.

Actually: the live, working file has `"dns": ["1.1.1.1","8.8.8.8"]` (public resolvers) plus
`log-opts` and `default-address-pools`. The `docker` role deploys it verbatim.

Why: the real landmine is narrower than first written — DNS must never point at `127.0.0.53`
(the host resolver stub, unreachable from containers). Public resolvers are correct.

Do not change because: stripping the dns/log-opts/address-pools keys would break container DNS and
networking. The role asserts `127.0.0.53` never appears; keep that, keep the rest.

### Firewall default policy is ACCEPT, not DROP

Looks like: the host firewall is wide open.

Actually: INPUT policy is ACCEPT but SSH (port 22) is allowed **only** from Tailscale
(`100.64.0.0/10`), localhost, and `10.0.1.0/24`, then dropped for everyone else. Public SSH is closed.

Why: Tailscale is the single SSH path and the firewall lifeline; Docker also manages its own
chains in this table.

Do not change because: a naive default-DROP rewrite would wipe Docker's chains (killing all
container networking) and/or lock out SSH. The `firewall` role manages **only the host-owned
`filter INPUT` SSH rules** declaratively (`ansible.builtin.iptables`) and leaves Docker's chains
alone — never reintroduce a full-`iptables-save` capture (it drifts daily as Docker rewrites nat).

### The `docker` role never restarts Docker

Looks like: an incomplete role — it changes `daemon.json` but doesn't apply it.

Actually: a `daemon.json` change only prints "restart required in a maintenance window"; the
handler is manual-gated.

Why: a Docker restart hits Coolify + ~20 containers and causes docker.sock staleness (June 2026
outage). Restarts must be deliberate and human-timed.

Do not change because: auto-restarting on apply would risk a production outage from a routine CI run.

### Risky roles do nothing unless `enable_phase2=true`

Looks like: `firewall`, `docker`, `cron_glue`, `cloudflared_coolify` are wired up but "don't run."

Actually: they are gated behind `enable_phase2` (default false) and a pre-task assertion, so they
cannot reach prod until proven on a scratch host.

Why: these can take the box down; the plan (§9) requires a hard gate.

Do not change because: removing the gate lets an unproven risky role apply to prod.

### `roles/backrest_watchdog/files/*` look duplicated from another repo

Looks like: copies of files that belong in `backrest-wiz`.

Actually: they are vendored **verbatim** so a rebuild reproduces the exact watchdog; their
canonical home is the `backrest-wiz` repo.

Why: byte-for-byte reproduction keeps re-applies idempotent and avoids regressing the real
3-condition self-heal (an earlier "improved" scaffold version was caught regressing it).

Do not change because: editing them here diverges from prod. Update only to track `backrest-wiz`.

### `.gitattributes` forces LF; local WSL runs need `ANSIBLE_CONFIG`

Looks like: odd line-ending config and an env var requirement.

Actually: files are authored on Windows but run on Ubuntu (CRLF breaks shell scripts), and the
`/mnt/c` mount is world-writable so Ansible ignores `ansible.cfg` unless `ANSIBLE_CONFIG` points
at it explicitly. See `docs/development.md`.

Why: cross-platform authoring.

Do not change because: removing LF enforcement breaks scripts on the host; without the env var,
local runs silently lose `roles_path`/inventory.

### The `packages` role skips unavailable packages; never re-add `google-chrome.list`

Looks like: `packages` doesn't plainly `apt install` the 202-package list — it pre-filters to
repo-resolvable packages and reports the rest. And `roles/apt_repos/files/sources/` has
`google-chrome.sources` but no `google-chrome.list`.

Actually: both are deliberate, learned from the R7 bare-box rebuild test (2026-06-24):
- The box's `google-chrome.list` was **keyless** (no `signed-by=`) and broke `apt update` on a fresh
  box with `NO_PUBKEY`. It was removed — the keyed `google-chrome.sources` installs Chrome, and the
  chrome package recreates the `.list` post-install.
- The full manual list includes provider/boot packages (e.g. `hc-utils` (Hetzner-only), grub/kernel)
  that don't resolve or can't configure on a different provider/box. The role installs only what apt
  can resolve and **loudly reports the rest** so a rebuild doesn't hard-fail on one bad package.

Do not change because: re-adding the keyless `google-chrome.list` re-breaks `apt update` on every
rebuild; switching to a plain `apt: name=<full list>` makes a rebuild hard-fail on the first
provider-specific package. (Also: small rebuild boxes need swap + ≥25 GB disk — Chrome OOM'd / npm
hit ENOSPC on a 458 MB/8.7 GB box; not a role bug. See `docs/RECOVERY-GAP-PLAN.md` R7.)

## 11. Credentials and environment

No secret values are stored in this repo. Secrets live in **1Password** (vault `vibe_coding`) and
are injected at apply time. See `docs/configuration.md` for the full table.

| Variable / reference | Purpose | Stored where | Required (local apply) | Required (CI) |
|---|---|---|---|---|
| `op://vibe_coding/ci-deploy-ssh/private_key` | SSH to the host | 1Password | no (uses owner's key today) | yes (active) |
| `op://vibe_coding/cloudflare-tunnel-tokens/coolify_tunnel_token` | Cloudflare Tunnel 1 token | 1Password | only for `cloudflared_coolify` | yes |
| `OP_SERVICE_ACCOUNT_TOKEN` | 1Password access in CI | **GitHub secret (active)** | no | yes |
| `TS_OAUTH_CLIENT_ID` / `TS_OAUTH_SECRET` | Tailscale `tag:ci` ephemeral node | **GitHub secrets (active)** | no | yes |
| `ENABLE_AUTO_APPLY` | GH repo variable gating real applies | **GitHub repo variable (`true`)** | n/a | yes |

The CI secrets and `ENABLE_AUTO_APPLY=true` were re-verified on 2026-08-22. Verify names and the
non-secret variable value with `gh secret list -R u2giants/ansible` and
`gh variable list -R u2giants/ansible`; never print secret values.

## 12. Deployment

See `docs/deployment.md` for full detail. Summary of the **real, current** state:

- **Pipeline:** GitHub Actions — `check.yml` (PR/manual: `ansible-lint` + `--check --diff`, posts to the PR or manual run summary),
  `apply.yml` (manual dispatch from `main` only; merge does not apply: serialized via `concurrency: apply-hetzner`; real apply **enabled by
  the `ENABLE_AUTO_APPLY=true` repo variable**), `drift.yml` (daily
  `--check`, alerts on drift, never applies), and `task-gates.yml` (PR/push/manual:
  repository classification and refusal fixtures only).
- **Current reality:** a merge to `main` does **not** apply. Production runs only by `gh workflow run apply.yml --ref main -f sha=<reviewed main SHA>` (the run refuses unless that SHA is still the main tip, and checks out exactly it)
  after `ai-task-gates check --before production --acknowledge "<the owner's authorization of this exact change>"` (the `reviewed-production-dispatch` release) passes
  in a clean checkout, on Linux, whose HEAD equals live GitHub `main`. Merging is never itself a production action. Phase 2 remains
  gated and is not part of the default apply.
- **Connection / SSH:** `ssh vps` (alias in the owner's `~/.ssh/config`) reaches the host over
  Tailscale. SSH is exceptional and is used for verification or recovery, not routine changes.
- **Rollback:** re-apply the playbook from a previous commit; the `firewall` role additionally
  arms a 60s auto-revert timer. There is no separate release/versioning system.
- **Image/package names:** none — this deploys configuration, not images.

## 13. Critical incidents

### 2026-05 — DNS cascade outage

What happened: host `systemd-resolved` broke; Docker's DNS relay (`127.0.0.11`) broke; every
tunnel/oauth2-proxy container crashed at once.

Impact: widespread container outage.

Root cause: containers can't reach the host stub `127.0.0.53`; no resilient fallback.

Recovery: added `resolved` `FallbackDNS`, kept `daemon.json` `live-restore: true`, per-container
DNS for oauth2-proxy.

Rule added: `dns_hardening` role encodes the fallback; `docker` role asserts dns never points at
`127.0.0.53`.

### 2026-06 — docker.sock staleness (silent backup failure)

What happened: a host Docker restart left the `backrest` container holding a stale
`/var/run/docker.sock`; DB backups silently failed for 4 days.

Impact: 4 days of missed database backups; `coolify-proxy` route discovery also broke.

Root cause: long-running containers bind-mounting docker.sock lose it on daemon restart.

Recovery: `backrest-dump-watchdog.timer` restarts the wedged container.

Rule added: `backrest_watchdog` role (Phase 1, applied); `docker` role never auto-restarts.

### 2026-06-23 — daemon.json near-miss (caught before any harm)

What happened: the initial `docker` role scaffold would have overwritten the real `daemon.json`
down to only `live-restore: true`, dropping `dns`, `log-opts`, `default-address-pools`.

Impact: none — caught during read-only discovery before any apply.

Root cause: the role followed the plan's "no dns key" literally instead of the live file.

Recovery: capture `daemon.json` verbatim; assert the narrow real invariant (no `127.0.0.53`).

Rule added: reconcile risky roles against live state before trusting them (discovery is mandatory).

### 2026-06-23 — journald.conf.d missing dir (real apply failure)

What happened: Phase 1 apply failed because `roles/base` wrote a journald drop-in into a
non-existent `/etc/systemd/journald.conf.d`; `--check` hadn't surfaced it.

Impact: one failed apply; partial Phase 1 (no host damage).

Root cause: the `copy` module doesn't create parent dirs; check mode masked it.

Recovery: added a `file: state=directory` task before the copy; re-applied cleanly.

Rule added: ensure parent dirs explicitly; don't fully trust `--check` for filesystem layout.

### 2026-07-14 — SSH hardening broke ALL Coolify app deploys

What happened: after the `ssh_hardening` apply on 2026-07-14 16:32, every Coolify app deploy on
`hetz` (popcrm-web, poppim-web, popdam, monitor, hiclaw, …) failed silently — GitHub Actions
returned "deployment queued", the container was never replaced, and the live site kept serving the
old bundle.

Impact: all app deploys on the host blocked; Coolify marked its localhost server
`is_reachable=false, is_usable=false`. No host damage.

Root cause: Coolify deploys by SSHing **as root** from the Docker bridge `10.0.1.0/24` to
`host.docker.internal`; that network was not in `ssh_trusted_sources`, so root fell into the
public-internet `AllowUsers ai` bucket and was refused (`auth.log`: `User root from 10.0.1.15 not
allowed because not listed in AllowUsers`). Not a key problem — Coolify's key was still present.

Recovery/fix: add `10.0.1.0/24` to `ssh_trusted_sources` in `roles/ssh_hardening/defaults/main.yml`
(key-only root from the Docker bridge), applied via the Ansible pipeline.

Rule added: never tighten `ssh_hardening` `ssh_trusted_sources` / `AllowUsers` / `PermitRootLogin`
without preserving key-only root from `10.0.1.0/24` — see
[`docs/incidents/2026-07-15-coolify-ssh-deploy-breakage.md`](docs/incidents/2026-07-15-coolify-ssh-deploy-breakage.md)
and `roles/ssh_hardening/README.md`.

### 2026-08-21 — retired memory sync exposed private workflow memory

What happened: a retired `ai-memory-sync` schedule could publish Claude project memory through
the public `ai-devops` checkout, and the public repository required a history rewrite.

Impact: private workflow memory entered public Git history; recovery required preserved local
evidence, a rewritten public history, and a controlled checkout replacement on each machine.

Recovery design: `memory_sync_containment` creates an owner-only memory and crontab backup, removes
both marked and unmarked forms of the retired schedule, verifies absence, and removes its
declarative source from `cron_glue_entries`. The rewritten toolkit checkout deploys separately
through the explicitly gated `ai_devops_toolkit` maintenance role. The pending-work table below is
the authority for whether that governed rollout has completed.

Rule added: public repositories never receive private memory; memory schedules stay disabled until
the private two-run union canary passes; history-rewrite cutovers preserve the complete predecessor
checkout before replacement.

## 14. Pending work

See `HANDOFF.md` for the detailed continuation state. Summary:

| Status | Item | Owner / next action |
|---|---|---|
| done | Phase 0 scaffold + live discovery/reconciliation | committed (`docs/DISCOVERY-2026-06-23.md`) |
| done | Phase 1 applied to prod, idempotency gate passed | applied 2026-06-23 from WSL |
| done | Agent governance rolled out (global memories + 12 repos + on-box motd) | merged/committed |
| done | Phase 2 risky roles **proven on a scratch box** (2026-06-24) — firewall lockout/auto-revert mechanics, docker no-restart+idempotent, cloudflared deploy idempotent | see `HANDOFF.md` |
| done | Phase 2 `docker` **applied to prod** (2026-06-24) — package hold only, no restart, 27 containers stayed up, idempotent | — |
| done | `ssh_hardening` **applied to prod** (2026-06-24) — root off the public internet; `ai` on (key/password, in 1Password); idempotent | — |
| done | `firewall` **reworked + applied to prod** (2026-06-24) — declarative SSH lockdown only (no full-table drift); no-op on IPv4, closed an IPv6 gap; idempotent | — |
| done | `cloudflared` applied to prod (2026-06-24) — unit verbatim (no restart); token reconciled into `op://vibe_coding/cloudflare-tunnel-tokens/coolify_tunnel_token` (no-op verified) | — |
| done | **Phase 2 complete** — firewall, docker, ssh_hardening, cloudflared all live on prod | — |
| done | Phase 3 (host-layer scope) — secrets in 1Password; app-layer secrets out of scope (their repos) | — |
| done | Phase 4 CI **pipeline working** (2026-06-24) — Tailscale tag:ci + 1Password + CI key; **drift detection LIVE** (daily); PR diffs via check.yml | — |
| done | **Phase 4 COMPLETE (2026-06-24)** — `ENABLE_AUTO_APPLY=true`; self-test passed (pushed a motd line to main → apply.yml auto-applied it to hetz, verified live). (Superseded 2026-10-21: merge no longer applies; see §12.) |
| note | Applies run only by gated manual dispatch from `main` (§12); pushes never apply. Drift detection runs daily. `cloudflared` token management remains manual (`cloudflared_manage_token: false`). |
| done | 2026-08-21 incident: reviewed successor `d24884fd073081bb2eb43ce6880ba8714fdd6e17` installed; live doctor passed; second tagged run clean; temporary upgrade allowlist emptied | governed rollout completed 2026-08-22 |
| done | Reviewed AI DevOps release `82697a8f07fe50338606c4f4b11d3bbf5e90e1cc` installed by governed dispatch `32624619860`; live doctor passed; exact tagged rerun `32625017742` reported `changed=0`, `unreachable=0`, `failed=0`; temporary upgrade allowlist emptied | governed rollout completed 2026-08-23 |
| done | Final linear memory-index release `3c34bb0785db0a9f1ab548885af279391b196871` installed by governed dispatch `32639239500`; live checkout, owner-only manifest, completion marker, and doctor passed; exact tagged rerun `32639412554` reported `changed=0`, `unreachable=0`, `failed=0`; temporary predecessor exception emptied | governed rollout completed 2026-08-23 |
| done | Exact reviewed release `3e252bcae2b1890a8ca0d00dc11dc0d210e91e0f` installed by governed dispatch `32674373667`; live checkout, manifest, completion marker, doctor, and retired-schedule check passed; exact tagged rerun `32674548896` reported `changed=0`, `unreachable=0`, `failed=0`; no predecessor exception retained | governed rollout completed 2026-08-23 |
| done | Exact reviewed linear project-lookup release `8435f7938d9865158975c2a4dbd7e43a3c3bde97` installed by governed dispatch `32680766203`; live checkout, manifest, completion marker, doctor, and retired-schedule check passed; exact tagged rerun `32680940940` reported `changed=0`, `unreachable=0`, `failed=0`; no predecessor exception was required or retained | governed rollout completed 2026-08-24 |
| done | Preserve evidence of the unexplained production checkout activity after governed release `3e252bcae2b1890a8ca0d00dc11dc0d210e91e0f`: read-only preflight at `2026-08-24T01:43Z` found the checkout clean on `main` at target `8435f7938d9865158975c2a4dbd7e43a3c3bde97`, with the target completion marker absent; the live reflog records an intervening local commit `32fe573` and a `pull --ff-only` to the target at `2026-08-23T20:28:10-04:00`, but no governed Ansible dispatch established that checkout transition | historical evidence preserved; direct non-sudo recurrence contained by `root:ai` `0750` ownership in dispatch `32687426166`; exact idempotent deployments `32689410687` and `32689623813` both reported zero changes |
| done | Preserve evidence of the unexplained production transition from governed release `3c34bb0785db0a9f1ab548885af279391b196871` to `3e252bcae2b1890a8ca0d00dc11dc0d210e91e0f`: read-only preflight at `2026-08-23T23:40Z` found the checkout clean on `main`, the manifest matching, and the completion marker absent; live reflog records `pull --ff-only` at `2026-08-23T18:44:46-04:00`, but no governed Ansible dispatch established the transition | historical evidence preserved; same governed ownership containment verified 2026-08-24 |
| done | Preserve evidence of the unexplained production transition after governed release `82697a8f07fe50338606c4f4b11d3bbf5e90e1cc`: read-only SSH evidence at `2026-08-23T12:16:51Z` captured the checkout and install manifest clean at published ancestor `3fdc87c4502758545373da540b84c77827b49fb0`, with its completion marker absent, but no governed dispatch establishing that transition has been found | historical evidence preserved; same governed ownership containment verified 2026-08-24 |
| done | Preserve evidence of the unexplained production transition after governed release `d24884fd073081bb2eb43ce6880ba8714fdd6e17`: read-only SSH evidence at `2026-08-23T06:23:51Z` captured the checkout and install manifest clean at `d80f468fbf8e7f98c73f9798e0e1de59e2759e01`, but no governed dispatch establishing that transition has been found | historical evidence preserved; same governed ownership containment verified 2026-08-24 |
| done | Preserve evidence of the fifth out-of-band checkout transition: live reflog shows fast-forwards `0b46c7a`→`b1668dc` (2026-10-20 7:38 AM EDT), →`b100981` (11:16 AM EDT), →`b3a8d60` (11:46 AM EDT), all ai-devops `main` merges; toolkit dispatch `39453604644` refused it with zero changes; pin moved to `b3a8d60` (PR #20); live clean at `b3a8d60` at 12:05 PM EDT | issue #17 |
| done | Toolkit dispatch `39572578986` (success) and `changed=0` rerun `39573115881` on 2026-10-21; ai-devops at `53a7c0d` via its reviewed `update.sh`; reviewer keys restored; real reviews APPROVE from deepseek, muse, stepfun, glm | issue #17 |
| done | hetz ai-devops checkout ownership moved from `root:ai` to `ai:ai` by dispatch `39566924504` (issue #17): ai-devops' reviewed `update.sh` runs as `ai` and failed on the root-owned `.git`; non-sudo containment is intentionally reduced to drift detection (clean-tree and revision checks) | issue #17 |
| open | Identify the actor or automation responsible for the five preserved historical checkout transitions. The direct non-sudo recurrence path is contained, but `ai` retains intentional host-management sudo and the shared `/worksp` parent still permits deliberate directory replacement. | needs trustworthy command provenance, audit logging, or operator evidence; do not infer an actor from Git reflog alone |
| open | Phase 3: migrate secrets into 1Password one at a time | needs 1Password vault access |

## 15. How to make a change (the supported path)

1. Edit the relevant role/var in this repo (on `main` — this project works main-only).
2. Validate locally: `ansible-lint` and `ansible-playbook playbooks/site.yml --syntax-check`
   (see `docs/development.md`).
3. For host-affecting changes, run a read-only `--check --diff` against `hetz` before applying.
4. Merge to `main`, pass the production gate on that exact clean `main` HEAD with reviewer APPROVE,
   then dispatch `apply.yml` from `main`. Re-run the read-only check to
   confirm 0 changes.

**Never** SSH in and `apt install` / `crontab -e` / edit `/etc` by hand. Manual changes are drift
and get reverted by the next apply.
