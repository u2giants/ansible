#!/usr/bin/env bash
# popcrm_worker_jobs: the previous unit files, the job script against a fake
# docker and, on a throwaway CI runner only, the real switch and the way back.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ROLE="$ROOT/roles/popcrm_worker_jobs"
SCRIPT="$ROLE/files/popcrm-worker-job.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $1"; [ ! -f "$T/out" ] || cat "$T/out"; exit 1; }
pass() { echo "PASS: $1"; }

# Checksums read from the server on 2026-12-25, before the role existed.
(cd "$ROLE/files/previous" && sha256sum -c --quiet) <<'EOS' || fail "a previous unit file differs from the one that was installed"
d84941b023efcea0614c4c74ab04273a109b78eb341fc5f0850641b48ed3fd19  popcrm-apply-ignore-rules.service
5db7724e9131524d0dd696c187e2abad90ac0f3d6534b6cf71dcbe379a03c1d3  popcrm-contact-sync.service
60109d42295ed23acebe803b86ef9add67d5c75c844553e3bfc01fa48d2aa5cc  popcrm-outlook-ingest.service
121078e481453faeddf46fe64472ea775696612c3b2fed5963e7965996b6a79b  popcrm-reroute.service
c62c99c0e99bc00632ad19f2d3e0cc298fa101ea6cf0023981b1390a68cf906c  popcrm-summarize.service
EOS
pass "the previous unit files are exact"

if grep -Eq "^[[:space:]-]*(name|notify):[[:space:]]+['\"]?Reload systemd['\"]?([[:space:]]+#.*)?[[:space:]]*$" \
  "$ROLE/handlers/main.yml" "$ROLE/tasks/main.yml"; then
  fail "the worker role must not use the shared Reload systemd handler name"
fi
pass "the worker role avoids the shared Reload systemd handler name"

# --- the script against a fake docker ---
mkdir "$T/bin" "$T/run"
cat > "$T/bin/docker" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$T/calls"
case "$1" in
  ps) cat "$T/ps" ;;
  inspect) [ "$3" = '{{.Image}}' ] && echo "sha256:image-of-$4" || echo "ghcr.io/example:sha-of-$4" ;;
  run) exit "$(cat "$T/rc")" ;;
esac
EOS
chmod +x "$T/bin/docker"
printf '# note\nSUPABASE_URL=https://example.invalid\n\nSECRET_ONE=do-not-show\n' > "$T/settings"
export T
script() { : > "$T/calls"; rc=0; PATH="$T/bin:$PATH" RUNTIME_DIRECTORY="$T/run" POPCRM_WORKER_SETTINGS="$T/settings" bash "$SCRIPT" "$@" > "$T/out" 2>&1 || rc=$?; }
echo 0 > "$T/rc"

: > "$T/ps"; script run reroute
[ "$rc" -eq 1 ] && ! grep -q '^run' "$T/calls" || fail "without a healthy app the job must fail and start nothing"
grep -q 'health=healthy' "$T/calls" || fail "only a healthy app may be used"
pass "no healthy app: fails, starts nothing"

printf 'newer\nolder\n' > "$T/ps"; script run reroute
[ "$rc" -eq 0 ] && grep -q '^run .*--pull=never.*--name popcrm-job-reroute .*sha256:image-of-newer node workers/crm-worker-supabase.mjs reroute$' "$T/calls" || fail "two healthy containers: the newer image must run"
pass "during a release the newer image runs, never pulled"
grep -q -- '--env SUPABASE_URL --env SECRET_ONE ' "$T/calls" && ! grep -q 'do-not-show' "$T/calls" "$T/out" || fail "settings must be passed by name only"
printf 'SUPABASE_SECRET_KEY=later\n' >> "$T/settings"; script run reroute
grep -q -- '--env SUPABASE_SECRET_KEY ' "$T/calls" || fail "a new setting must be passed without a change here"
pass "settings go by name, no value is shown, a new one is included"
! grep -q -- '--volume' "$T/calls" || fail "only Outlook gets the state folder"
script run outlook-ingest
grep -q -- '--volume /home/ai/.crm-worker-state:/state --env OUTLOOK_QUARANTINE_FILE=/state/outlook-quarantine.json' "$T/calls" || fail "Outlook needs its state folder"
pass "only Outlook gets the state folder"

echo 7 > "$T/rc"; script run summarize; [ "$rc" -eq 7 ] || fail "the job's exit code must be kept"
pass "a failed job stays failed"
script run fireflies-server; [ "$rc" -eq 2 ] && [ ! -s "$T/calls" ] || fail "an unknown job must be refused"
pass "an unknown job is refused"
script stop; [ "$rc" -eq 0 ] && [ ! -s "$T/calls" ] || fail "nothing started: stop must do nothing"
echo abc > "$T/run/cid"; echo abc > "$T/ps"; script stop
grep -q '^stop --timeout 20 abc$' "$T/calls" || fail "a container left behind must be stopped"
: > "$T/ps"; script stop; [ "$rc" -eq 0 ] && ! grep -q '^stop' "$T/calls" || fail "an ended container must be left alone"
pass "stop touches only the container this run left behind"

# --- the real switch, on a GitHub-hosted throwaway runner only ---
if [ "${GITHUB_ACTIONS:-}" != true ] || [ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]; then
  echo "SKIP: the real switch runs only on a GitHub-hosted runner"; exit 0
fi
if [ "$(uname -s)" != Linux ] || [ ! -d /run/systemd/system ]; then
  echo "SKIP: the real switch requires active systemd on Linux"; exit 0
fi
APP=q22em1knlyspwejtaylgwnc8
UNIT=popcrm-apply-ignore-rules.service
id ai >/dev/null 2>&1 || sudo useradd -m ai
sudo usermod -aG docker ai
printf 'SUPABASE_URL=https://example.invalid\nQUOTED="two words"\n' | sudo tee /home/ai/.crm-worker.env >/dev/null
sudo chown ai:ai /home/ai/.crm-worker.env; sudo chmod 600 /home/ai/.crm-worker.env
sudo mkdir -p /worksp/popcrm-web/workers
echo 'console.log("ran the old way:", process.argv[2])' | sudo tee /worksp/popcrm-web/workers/crm-worker-supabase.mjs >/dev/null
[ -x /usr/bin/node ] || sudo ln -s "$(command -v node)" /usr/bin/node
mkdir "$T/image"
cat > "$T/image/node" <<'EOS'
#!/bin/sh
echo "ran from the image: $2 QUOTED=[$QUOTED]"
[ ! -e /hang ] || exec sleep 300
EOS
chmod +x "$T/image/node"
printf 'FROM alpine:3\nCOPY node /usr/local/bin/node\n' > "$T/image/Dockerfile"
docker build -q -t popcrm-test:good "$T/image" >/dev/null
printf 'FROM popcrm-test:good\nRUN touch /hang\n' | docker build -q -t popcrm-test:hang - >/dev/null
app() {
  docker rm -f fake-app >/dev/null 2>&1 || true
  [ -z "${1:-}" ] || docker run -d --name fake-app --label "coolify.name=$APP" --health-cmd true --health-interval 1s "popcrm-test:$1" sleep 600 >/dev/null
  [ -z "${1:-}" ] || timeout 60 bash -c 'until [ "$(docker inspect -f "{{.State.Health.Status}}" fake-app)" = healthy ]; do sleep 1; done'
}
printf -- '- hosts: localhost\n  connection: local\n  become: true\n  roles:\n    - role: popcrm_worker_jobs\n' > "$T/play.yml"
apply() { ANSIBLE_ROLES_PATH="$ROOT/roles" ansible-playbook -i localhost, "$T/play.yml" -e "{\"popcrm_worker_jobs_from_image\": $1}" > "$T/out" 2>&1; }
same_as_before() { for f in "$ROLE"/files/previous/*.service; do cmp -s "$f" "/etc/systemd/system/$(basename "$f")" || return 1; done; }
run_job() { since="$(date '+%F %T')"; sleep 1; rc=0; sudo systemctl start "$UNIT" || rc=$?; sleep 1; sudo journalctl --sync; sudo journalctl -u "$UNIT" --since "$since" --no-pager > "$T/out"; }

apply '[]' && same_as_before || fail "the empty list must give the previous files"
apply '[]' && grep -q 'changed=0 ' "$T/out" || fail "a second apply must change nothing"
app good; run_job; [ "$rc" -eq 0 ] && grep -q 'ran the old way: apply-ignore-rules' "$T/out" || fail "the previous unit file must work"
pass "empty list: previous files, second apply changes nothing, job runs the old way"

apply '["apply-ignore-rules"]' || fail "switching one job"
for f in "$ROLE"/files/previous/*.service; do
  [ "$(systemctl show -p NeedDaemonReload --value "$(basename "$f")")" = no ] || fail "systemd must load the current worker unit files after apply"
done
[ "$(grep -l popcrm-worker-job /etc/systemd/system/popcrm-*.service)" = "/etc/systemd/system/$UNIT" ] || fail "only the listed job may switch"
sudo systemd-analyze verify "/etc/systemd/system/$UNIT" 2>&1 | tee "$T/out" | grep -q "$UNIT" && fail "systemd reports a problem in the new unit file"
run_job; [ "$rc" -eq 0 ] && grep -q 'ran from the image: apply-ignore-rules QUOTED=\[two words\]' "$T/out" || fail "the job must run from the image with the settings as systemd reads them"
[ -z "$(docker ps -aq --filter name=popcrm-job-)" ] || fail "the job container must be gone"
pass "one job switched: runs from the image, leaves no container"

app; run_job; [ "$rc" -ne 0 ] && grep -q 'not guessing a version' "$T/out" || fail "without the app the unit must fail"
pass "without the app the unit fails"

# The failed unit stays loaded, so changing only its timestamp makes it stale
# without giving the role any file content to update.
sudo touch "/etc/systemd/system/$UNIT"
[ "$(systemctl show -p NeedDaemonReload --value "$UNIT")" = yes ] || fail "the worker unit must be stale before reapplying"
apply '["apply-ignore-rules"]' || fail "reapplying with a stale worker unit"
[ "$(systemctl show -p NeedDaemonReload --value "$UNIT")" = no ] || fail "reapply must reload a stale worker unit"
pass "reapply reloads a stale unit whose file already has the right contents"

app hang
sudo mkdir -p "/run/systemd/system/$UNIT.d"
printf '[Service]\nTimeoutStartSec=8\n' | sudo tee "/run/systemd/system/$UNIT.d/test.conf" >/dev/null; sudo systemctl daemon-reload
sudo systemctl start --no-block "$UNIT"; sleep 4
if apply '[]'; then fail "the role must refuse while a job is running"; fi
grep -q 'A POP CRM job is running' "$T/out" || fail "the role must say why it refused"
sudo -u ai env RUNTIME_DIRECTORY="$T" POPCRM_WORKER_SETTINGS=/home/ai/.crm-worker.env /usr/local/bin/popcrm-worker-job run apply-ignore-rules > "$T/out" 2>&1 && fail "a second copy must be refused"
[ -n "$(docker ps -q --filter name=popcrm-job-apply-ignore-rules)" ] || fail "the refused second copy must not stop the first"
pass "while a job runs: the role and a second copy are refused, the first keeps running"
timeout 60 bash -c "while systemctl is-active '$UNIT' | grep -q activating; do sleep 1; done"
[ "$(systemctl show -p Result --value "$UNIT")" = timeout ] || fail "the time limit must fail the unit"
[ -z "$(docker ps -aq --filter name=popcrm-job-)" ] || fail "the container must stop at the time limit"
pass "at the time limit the unit fails and its container is gone"
sudo rm -r "/run/systemd/system/$UNIT.d"; sudo systemctl daemon-reload

app good; apply '[]' && same_as_before || fail "going back must restore the previous files"
run_job; [ "$rc" -eq 0 ] && grep -q 'ran the old way: apply-ignore-rules' "$T/out" || fail "the job must run the old way again"
pass "going back: previous files restored, job runs the old way"
app
