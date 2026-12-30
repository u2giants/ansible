#!/usr/bin/env bash
# Run one POP CRM timer job from the image that the live Coolify app
# `popcrm-worker` is running (popcrm-web#102). Called only by systemd:
#   ExecStart=popcrm-worker-job run <job>
#   ExecStopPost=popcrm-worker-job stop
# See roles/popcrm_worker_jobs/README.md.
set -euo pipefail

APP_UUID=q22em1knlyspwejtaylgwnc8
SETTINGS=${POPCRM_WORKER_SETTINGS:-/home/ai/.crm-worker.env}
STATE=/home/ai/.crm-worker-state

# Killing the docker client at the time limit can leave its container running.
# Stop only the container this run started: a refused second copy has none.
if [ "${1:-}" = stop ]; then
  cid_file="${RUNTIME_DIRECTORY:-/nonexistent}/cid"
  [ -s "$cid_file" ] || exit 0
  cid="$(cat "$cid_file")"
  [ -n "$(docker ps -q --no-trunc --filter "id=$cid")" ] || exit 0
  echo "popcrm-worker-job: stopping the container this run left behind"
  exec docker stop --timeout 20 "$cid"
fi

[ "${1:-}" = run ] || { echo "usage: popcrm-worker-job run <job> | stop" >&2; exit 2; }
job="${2:-}"
case "$job" in
  apply-ignore-rules|contact-sync|outlook-ingest|reroute|summarize) ;;
  *) echo "popcrm-worker-job: unknown job '$job'" >&2; exit 2 ;;
esac

# Newest first, so during a release the new healthy container wins.
ids="$(docker ps -q --no-trunc --filter "label=coolify.name=$APP_UUID" --filter status=running --filter health=healthy)"
app="${ids%%$'\n'*}"
if [ -z "$app" ]; then
  echo "popcrm-worker-job: no healthy popcrm-worker container; not guessing a version" >&2
  exit 1
fi
image="$(docker inspect --format '{{.Image}}' "$app")"
echo "popcrm-worker-job: $job from $(docker inspect --format '{{.Config.Image}}' "$app")"

# systemd has read the settings file already (EnvironmentFile=). Pass the
# settings on by name: no value is on a command line, and quoting has one reader.
args=()
while IFS= read -r name; do
  args+=(--env "$name")
done < <(sed -nE 's/^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p' "$SETTINGS")
[ "${#args[@]}" -gt 0 ] || { echo "popcrm-worker-job: no settings found in $SETTINGS" >&2; exit 1; }
if [ "$job" = outlook-ingest ]; then
  args+=(--volume "$STATE:/state" --env OUTLOOK_QUARANTINE_FILE=/state/outlook-quarantine.json)
fi

# The output reaches the journal through this process; --log-driver none only
# avoids a second copy. The fixed name makes Docker refuse a second copy.
exec docker run --rm --init --pull=never --log-driver none \
  --name "popcrm-job-$job" --cidfile "$RUNTIME_DIRECTORY/cid" \
  "${args[@]}" "$image" node workers/crm-worker-supabase.mjs "$job"
