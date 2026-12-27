# Configuration

Variables, config files, gates, and secrets. No secret values appear here. For the apply flow
see [`deployment.md`](deployment.md).

## Config files

| File | Purpose |
|---|---|
| `ansible.cfg` | inventory path, `roles_path`, no host-key prompt, passwordless sudo, YAML output |
| `inventory/hosts.ini` | hosts and connection vars (`ansible_host`, `ansible_user`) |
| `inventory/group_vars/all.yml` | all non-secret tunables (see below) |
| `requirements.yml` | collections (`ansible.posix`) |
| `.ansible-lint` | lint profile + the two accepted `command-instead-of-module` warnings |
| `roles/<role>/defaults/main.yml` | per-role defaults, overridable in `group_vars` |

## Phase / safety gates

| Variable | Default | Effect |
|---|---|---|
| `enable_phase1` | `true` | runs the non-disruptive roles |
| `enable_phase2` | `false` | gates the risky roles (firewall/docker/cron_glue/cloudflared); a pre-task asserts opt-in |
| `enable_ai_devops_toolkit_deploy` | `false` | default-off maintenance gate; the exact manual toolkit dispatch opens it for one run |
| `firewall_lock_ipv6` | `true` | also lock down IPv6 port 22 (closes the live v6 gap) |
| `ssh_trusted_root_password` | `true` | allow root password login from trusted sources (Tailscale) — no-key break-glass |
| `docker_auto_restart` | `false` | MUST stay false — Ansible never restarts Docker |
| `ENABLE_AUTO_APPLY` | `true` | GitHub repo variable; real apply (vs `--check`) for a gated `apply.yml` dispatch |

## Key non-secret variables (`group_vars/all.yml`)

| Variable | Current value | Notes |
|---|---|---|
| `host_timezone` | `America/New_York` | confirmed live 2026-06-23 |
| `managed_user` | `ai` | passwordless sudo user |
| `ai_devops_toolkit_version` | `b3a8d606daa4093f70508da6265d7c3f8265c71f` (issue #17; see release evidence below) | reviewed toolkit floor; self-advanced `main` descendants are accepted |
| `ai_devops_toolkit_checkout_owner` | `ai` (`managed_user`; role default `root`) | ai-devops `update.sh` advances the checkout as `ai`, and its #1836 guard protects HEAD; root ownership made every reviewed toolkit update fail (issue #17) |
| `ai_devops_toolkit_checkout_group` | `ai` | group of the governed checkout (owner is now `ai` too, so runtime sessions can write it; drift is caught by the role's clean-tree and revision checks) |
| `ai_devops_toolkit_backup_path` | `/worksp/ai-devops-pre-rewrite-20260822` | fixed recoverable predecessor checkout |
| `dns_fallback_servers` | `1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4` | resolved FallbackDNS |
| `docker_ce_version` | `5:29.6.0-1~ubuntu.24.04~noble` | pinned/held |
| `users_authorized_keys` | 916-alien public key | installed for `ai`; PUBLIC keys only (never strips keys) |
| `cron_glue_entries` | tailscale keepalive (root, */4), sync-infra-docs (ai, */15) | hiclaw keepers intentionally NOT adopted |
| `firewall_ssh_trusted_v4` | `100.64.0.0/10`, `127.0.0.1/32`, `10.0.1.0/24` | sources allowed to reach port 22 (else dropped) |
| `firewall_ssh_public_ports` | `[1904]` | SSH ports left open to the public (ai only, via ssh_hardening) |

## Key role defaults (`roles/*/defaults/main.yml`)

| Variable | Default | Notes |
|---|---|---|
| `ai_devops_toolkit_runtime_become` | `false` | installer, globals, doctor, and read-only Git stay on the inventory connection user (`ai` in production); privilege integration tests override this |
| `headroom_version` | `0.41.0` | pinned `headroom-ai` pipx version (`headroom_proxy`); reinstalled with `--force` when the installed version differs |
| `headroom_tailnet_ip` | `100.66.37.58` | SAN in the generated TLS cert; the vendored units/script also hardcode this address |
| `headroom_tls_dir` | `/etc/ai-zcode-headroom/tls` | self-signed CA + server cert, generated only when absent |
| `popcrm_worker_jobs_from_image` | `[]` | POP CRM timer jobs that run from the released image; every other one gets its previous unit file (`popcrm_worker_jobs`) |
| `popcrm_worker_notify_units` | the five `popcrm-*` worker unit names | units are owned by the role `popcrm_worker_jobs`; the list only drives `OnFailure=` drop-in paths (`popcrm_worker_notify`) |

The Headroom units set `HEADROOM_ALLOW_UNAUTHENTICATED_BIND=1` and bind to the tailnet address only:
access control is the Tailscale ACL, not the proxy.

## AI DevOps toolkit release evidence

The pin is a floor: a clean `main` checkout whose HEAD is on the real remote
`main` and descends from the pin (ai-devops self-update) is installed in place
without a Git move; see `roles/ai_devops_toolkit/README.md`. Dispatch
`39453604644` below refused under the earlier exact-pin rule.

Current pin `b3a8d606daa4093f70508da6265d7c3f8265c71f` is the ai-devops `main`
merge of PR u2giants/ai-devops#1883 (merged 11:22 AM EDT 2026-10-20), eight commits
after the #19 pin `b1668dc` (`git rev-list --count b1668dc..b3a8d60` = 8, ancestor
verified). It was chosen because live had already reached it outside Ansible: the
live reflog shows fast-forwards to `b1668dc` (7:38 AM EDT), `b100981` (11:16 AM EDT)
and `b3a8d60` (11:46 AM EDT) on 2026-10-20, and toolkit dispatch `39453604644`
correctly refused the unpinned revision with no changes. Live was clean at
`b3a8d60` at 12:05 PM EDT. No predecessor exception is needed (installed == pin), but the `b3a8d60` completion
marker is absent, so the next `tags=ai_devops_toolkit` dispatch runs the full
installer (expected `changed`, then a `changed=0` rerun). Its installer contract
was checked at `b3a8d60`: `install.sh` still accepts `--require-secrets`/`--skip-secrets`,
`bin/ai-install-skills` still accepts `--adopt-globals`, and `bin/setup-secrets.sh`
still reads `~/.config/ai-devops/op-service-account`.

The immediately prior pin `b1668dc523501c5644abeedfc8dec49280ab049e` (PR #19, DeepSeek
APPROVE) introduced automatic reviewer-key restore; it was never dispatched because
live moved past it first.
The pin before that,
`8435f7938d9865158975c2a4dbd7e43a3c3bde97` pin was the reviewed canonical
AI DevOps remediation release for every supported platform. It retains the
production-discovered privilege-boundary and seven-stage workflow repairs,
prevents Windows CRLF memory indexes from creating duplicate union commits and
merges existing duplicate-storm indexes in linear time,
accepts only proven first-party Haiku helper identities alongside the required
canonical Claude Opus 5 reviewer model, and isolates paid Grok turns from
ambient user plugins.
The first cutover attempt safely
stopped at candidate `768186c05abc1f85848210f163e7ec9609fc36d6`: the new
checkout was clean, the original backup was intact, and no completion marker was
written. The one-time in-place recovery from that candidate completed on
2026-08-22. The candidate is
not a history-rewrite predecessor and can no longer be selected as an installed
source revision.

Claude Opus 5 reviewed exact successor `d24884fd073081bb2eb43ce6880ba8714fdd6e17`
read-only and returned `APPROVE` in provider session
`97858f87-dc0e-418f-b490-780f8054c6b0` on 2026-08-22. The temporary upgrade
allowlist permitted only the installed reviewed predecessor
`dde60a90a6acbf60507c6943932894d644826a4c`. Governed dispatch `32583326484`
installed the successor, live doctor checks passed, the original backup remained
at `2daa757268fa825407ec2ae7a62e24da29b4e652`, and exact tagged rerun
`32583852811` completed successfully. That rollout's one-time allowlist was
then emptied.

Claude Opus 5 reviewed exact release `82697a8f07fe50338606c4f4b11d3bbf5e90e1cc`
read-only and returned `APPROVE` in provider session
`5cc80ce8-8ba2-4331-a57a-3c5a4f0c1c9a` on 2026-08-23. Fresh read-only SSH
evidence at `2026-08-23T06:23:51Z` showed `/worksp/ai-devops` was clean on
`main` at predecessor `d80f468fbf8e7f98c73f9798e0e1de59e2759e01`, the install
manifest recorded that same source SHA, and no completion marker existed for it.
The last governed rollout recorded before this investigation ended at
`d24884fd073081bb2eb43ce6880ba8714fdd6e17`;
no governed dispatch establishing the later transition to `d80f468` has been
found. That historical evidence remains preserved rather than being attributed
to this role; the governed ownership boundary closes the direct non-sudo
recurrence action. The exact live revision was allowlisted only for the governed
in-place upgrade; no history cutover or backup replacement was permitted.
Gated dispatch `32624619860` installed the reviewed release, the live checkout
and install manifest both matched `82697a8`, the completion marker was present,
and every required doctor check passed. Exact tagged rerun `32625017742`
reported `changed=0`, `unreachable=0`, and `failed=0`. The temporary upgrade
allowlist is now empty. The completed 2026-08-22 history-cutover predecessor
allowlist is also empty, so no historical revision retains standing deployment
authority.

Claude Opus 5 reviewed exact final release
`3c34bb0785db0a9f1ab548885af279391b196871` read-only and returned `APPROVE` in
provider session `e6fd46aa-338e-48b9-bbe2-48034a3239bf` on 2026-08-23. This
release makes CRLF memory-index union linear and fail-closed after the governed
4837 rollout exposed quadratic work on a 19.9 MB incident index. The required
read-only production preflight found the clean live checkout at
`3fdc87c4502758545373da540b84c77827b49fb0`, a direct ancestor of the fully
gated target, rather than the last governed release. Only that exact observed
revision was temporarily allowlisted for the in-place promotion.
At `2026-08-23T12:16:51Z`, `/worksp/ai-devops` was clean at that SHA, the
owner-only manifest recorded `source_sha` at the same SHA, and its versioned
completion marker was absent. In the canonical public checkout,
`git merge-base --is-ancestor 3fdc87c... 3c34bb0...` returned zero and
`origin/main` contained `3fdc87c...`, proving the predecessor is published and
lies on the fully gated target's direct history. No governed dispatch explains
the transition. That historical evidence remains preserved rather than being
normalized by this promotion; the governed ownership boundary closes the direct
non-sudo recurrence action.

Governed dispatch `32639239500` installed the final release. The live checkout,
owner-only manifest, versioned completion marker, and `ai-devops doctor` all
passed at the exact target SHA. Tagged rerun `32639412554` reported `changed=0`,
`unreachable=0`, and `failed=0`; the temporary predecessor exception is now
empty, so the observed drift revision retains no standing deployment authority.

Claude Opus 5 reviewed exact successor
`3e252bcae2b1890a8ca0d00dc11dc0d210e91e0f` and returned `APPROVE` in provider
session `91ab8c74-b286-47e9-ad57-43769ef23b38` on 2026-08-23. It preserves the
linear memory repair and adds the final Windows Muse installer invocation fix,
deterministic cross-platform interruption proof, a bounded Windows CI budget
with measured headroom, the intervening fail-closed reviewer and
protected-topology fixes, and stable physical review-snapshot identity across
equivalent Windows path spellings. It also makes dynamic reviewer quarantine
use the same explicit warning status contract as built-in quarantines, isolates
Kimi's artifact-worker fixture, and makes Windows reviewer process-tree cleanup
native, bounded, and fail-closed even when termination cannot be confirmed.
Governed dispatch `32674373667` installed `3e252bcae2b1890a8ca0d00dc11dc0d210e91e0f`.
The fresh read-only preflight at `2026-08-23T23:40Z` found the live checkout
already clean on `main` at that target, with the owner-only manifest matching it
but the versioned completion marker absent. Git's live reflog records a
`pull --ff-only` transition at `2026-08-23T18:44:46-04:00`; no governed Ansible
dispatch established that historical transition. Its evidence remains preserved;
the governed ownership containment described below closes the recurrence action.
The live checkout, owner-only manifest, completion marker, retired-schedule check,
and doctor all passed. Exact tagged rerun `32674548896` reported `changed=0`,
`unreachable=0`, and `failed=0`; no predecessor exception was required or retained.

Claude Opus 5 reviewed exact successor
`8435f7938d9865158975c2a4dbd7e43a3c3bde97` and returned `APPROVE` in provider
session `1deadafa-1bf3-4f5e-8889-190c8d4ca192` on 2026-08-23. It makes explicit
memory aliases and hub-to-machine project matching linear, preserves multiple
checkout paths for one project, and pins CRLF, duplicate-alias, and no-final-newline
behavior with a 500-by-500 regression. Hosted source gate `32676734390` is
fully green: Linux passed in 7m50s, focused Windows reviewer safety passed in
10m38s, and the complete Windows matrix passed in 1h2m29s within its 75-minute
bound. The production preflight at `2026-08-24T01:43Z` found the clean checkout
already at the exact target while its target completion marker was absent, so no
predecessor exception was needed.
The live reflog nevertheless records an intervening local commit `32fe573` and a
`pull --ff-only` to the target at `2026-08-23T20:28:10-04:00`; no governed
Ansible dispatch established that historical checkout transition. Its evidence
remains preserved; the governed ownership containment described below closes the
recurrence action. Routine Phase 1 apply `32680605990` passed without touching the
toolkit. Governed dispatch `32680766203` then established the exact manifest and
completion marker and reported `changed=4`, `unreachable=0`, `failed=0`. Live
checkout, manifest, marker, retired-schedule, and doctor checks all passed. Exact
tagged rerun `32680940940` reported `changed=0`, `unreachable=0`, and `failed=0`;
both predecessor allowlists remain empty.

Superseded 2026-10-21 (issue #17): the checkout is now owned by `ai`, because
ai-devops' reviewed `update.sh` advances it as `ai`; the paragraph below is history.

On 2026-08-24, exact Claude-approved Ansible commit
`16c614753c40088e7293b02140dcc8266936f906` made only the toolkit checkout
`root:ai` mode `0750`, retained read/execute access for runtime user `ai`, and
kept Git release transitions behind the default-off toolkit dispatch. Governed
run `32687426166` established that boundary. Direct live verification proved the
checkout and manifest remained at `8435f7938d9865158975c2a4dbd7e43a3c3bde97`,
the completion marker was present, the checkout was clean, non-sudo writes by
`ai` were blocked, `/worksp/hiclaw` remained `ai:ai` mode `0755`, the retired
memory cron entry remained absent, and all required doctor checks passed.

The first repeat correctly exposed an Ansible false-positive change from
unconditional recursive enforcement. Exact Claude-approved successor
`b474a59864b09f53cd6f629dae07cbd8bb9d3751` added a non-following,
same-filesystem ownership audit and skips enforcement only when every
non-symlink entry on that filesystem is already exact. Its root integration
test proves real drift repair,
failed-install recovery, outward-symlink containment, and a zero-change second
symlink release. Drift run `32689224921` passed both Phase 1 and the corrected
software inventory. Governed runs `32689410687` and `32689623813` each passed
the privilege test and reported `changed=0`, `unreachable=0`, `failed=0` on
production. This is an accidental/direct-write guardrail, not a security
boundary against a deliberate sudo command or directory replacement.

Before the first toolkit dispatch, a read-only check on 2026-08-22 confirmed
`/worksp/ai-devops` was clean at
`2daa757268fa825407ec2ae7a62e24da29b4e652`, with no rewrite backup or
completion marker. That is historical pre-dispatch evidence; the later partial
cutover state is recorded above. Candidate
`a9b38c232962ecb936d88283c5c484ab8aa77f99` was pinned temporarily but was
never dispatched to `hetz`, so it is deliberately not an approved installed
predecessor.

## Secrets (1Password vault `vibe_coding`)

Never committed; injected at apply time via `1password/load-secrets-action` (CI) or the `op`
CLI (already installed on the box). Values are **not** recorded here — only in 1Password.

| Secret (1Password item) | Purpose | Consumed by | Status |
|---|---|---|---|
| `ci-deploy-ssh` (private key) | CI → host SSH | CI runner | active |
| `1Password Service Account Token - hetz 'ai' account` (`OP_SERVICE_ACCOUNT_TOKEN`) | lets `install.sh --require-secrets` restore reviewer keys (Muse, StepFun, DeepSeek, GLM) | `ai_devops_toolkit` role → `~/.config/ai-devops/op-service-account` (0600, no_log); loaded only for `tags=ai_devops_toolkit` dispatch | active (#17) |
| `cloudflare-tunnel-tokens` (field `coolify_tunnel_token`) | Cloudflare Tunnel 1 token | `cloudflared_coolify` role | in 1Password (per plan); not yet wired by Ansible |
| `Sendinblue (Brevo) API Key - designflow-backend` | worker-failure alert emails to u2giants@gmail.com (popcrm-web #64) | `popcrm_worker_notify`, `search_health_alert` and `popcrm_service_watch` roles → `/etc/popcrm-worker-notify.env` (0600, read by systemd; one-time manual populate, see role README) | active |
| `github-pat` | git/GitHub | git, MCP | migrated (per plan) |
| `restic-hetzner`, `do-spaces`, `cf-dns-token`, `ghcr-pat`, `oauth2-proxy`, app secrets | backups, certs, image pulls, app | various | **Phase 3, not yet migrated** |

Full migration table and order: `ANSIBLE-IMPLEMENTATION-PLAN.md` §5.2.

## GitHub secrets/variables for CI

| Name | Type | Purpose |
|---|---|---|
| `OP_SERVICE_ACCOUNT_TOKEN` | secret | 1Password access in CI (the only secret stored in GitHub) |
| `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET` | secret | Tailscale `tag:ci` ephemeral node |
| `ENABLE_AUTO_APPLY` | variable | set to `true`; enables real apply for a gated dispatch |

Verify what exists: `gh secret list -R u2giants/ansible` and `gh variable list -R u2giants/ansible`.
Verified active on 2026-08-22: all three secrets are configured and
`ENABLE_AUTO_APPLY=true`. Re-check names and the non-secret variable value with the commands
above; secret values are never printed.
