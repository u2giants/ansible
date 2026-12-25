#!/usr/bin/env bash
# popcrm-client-error-read — count new browser error reports in the worker's log.
#
# Runs as root, before popcrm-service-watch, because only root may read container
# logs. It saves nothing itself: it leaves one small file for the unprivileged
# script, which records how far the log was read. So a crash in between neither
# loses nor doubles a report.
#
# Only area, error name, code and a count leave this script, each checked again.
# The message, the page and the person stay in the log.
set -uo pipefail

state="${STATE_DIRECTORY:?run through popcrm-service-watch.service}/state.json"
run="${RUNTIME_DIRECTORY:?run through popcrm-service-watch.service}"
# Space-separated `docker ps` filters. A container matching any of them is read.
selectors="${POPCRM_WATCH_CONTAINERS:?}"

time_shape='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{9}Z$'
# Two seconds back, so a line that is still being written is read next time.
until="${POPCRM_WATCH_UNTIL:-$(date -u -d '2 seconds ago' +%Y-%m-%dT%H:%M:%S.%NZ)}"
since="$(jq -r '.cursor // empty' "$state" 2>/dev/null)"
[[ "$since" =~ $time_shape ]] || since="$until" # first run: only what is new from now on

# Stopped containers count too: during a release the old one may hold new lines.
ids=""
for selector in $selectors; do
  found="$(docker ps -aq --filter "$selector")" || { echo "Docker did not answer"; exit 1; }
  ids+=" $found"
done
ids="$(tr -s ' \n' '\n' <<<"$ids" | sort -u)"
[ -n "${ids//[[:space:]]/}" ] || { echo "No container matches: $selectors"; exit 1; }

: > "$run/lines" || exit 1
for id in $ids; do
  docker logs --timestamps --since "$since" --until "$until" "$id" 2>/dev/null \
    | { grep -F '"event":"client_error"' || true; } >> "$run/lines"
  # All or nothing: reading half and trying again would count that half twice.
  [ "${PIPESTATUS[0]}" -eq 0 ] || { echo "The log of container $id could not be read"; exit 1; }
done

jq -Rn --arg since "$since" --arg until "$until" '
  def safe($shape): type == "string" and test($shape);
  reduce (inputs
    | select(.[0:30] >= $since and .[0:30] < $until)
    | (.[31:] | try fromjson catch null)
    | select(type == "object" and .event == "client_error")
    | if (.area | safe("\\A[A-Za-z][A-Za-z0-9_.:-]{0,79}\\z"))
         and (.name | safe("\\A[A-Za-z][A-Za-z0-9_.:-]{0,79}\\z"))
         and (.code == null or (.code | safe("\\A[A-Za-z0-9_]{1,40}\\z")))
      then "\(.area) (\([.name, .code // empty] | join(" ")))" else "other" end
  ) as $failure ({since: $since, until: $until, counts: {}}; .counts[$failure] += 1)
' "$run/lines" > "$run/batch.new" && mv -f "$run/batch.new" "$run/batch.json"
