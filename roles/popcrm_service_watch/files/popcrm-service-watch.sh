#!/usr/bin/env bash
# popcrm-service-watch — tell the owner when the POP CRM meeting service stops or
# staff screens report errors (u2giants/popcrm-web#138).
#
# Run every 5 minutes by popcrm-service-watch.timer, after popcrm-client-error-read.
#   Service: one email when it goes down and one when it works again.
#   Errors:  the first is emailed at once, later ones together.
# Each kind sends at most one email every 30 minutes, through the existing
# popcrm_worker_notify mailer.
#
#   popcrm-service-watch           check, and email if due
#   popcrm-service-watch --drill   three emails marked TEST; needs its own state folder
set -uo pipefail

url="${POPCRM_WATCH_URL:?run through popcrm-service-watch.service}"
mailer="${POPCRM_WATCH_MAILER:-/usr/local/bin/popcrm-worker-failure-notify}"
retry_wait="${POPCRM_WATCH_RETRY_WAIT:-20}"
state="${STATE_DIRECTORY:?run through popcrm-service-watch.service}/state.json"
batch="${RUNTIME_DIRECTORY:?run through popcrm-service-watch.service}/batch.json"
gap=1800            # seconds between two emails of one kind
unreadable_limit=6  # failed log reads in a row, about 30 minutes
max_failures=50     # different failures kept while waiting
prefix=""
status=0
now="${POPCRM_WATCH_NOW:-$(date +%s)}"
shown="$(TZ=America/New_York date -d "@$now" '+%Y-%m-%d %I:%M %p %Z')"
help='\n\nStart a Claude chat on POP CRM and paste this email.'

get() { jq -r "$1" "$state"; }
save() { cat > "$state.new" && jq -e 'type == "object"' "$state.new" >/dev/null && mv -f "$state.new" "$state"; }
# Change the state in one move. Arguments are those of jq.
change() { jq "$@" "$state" | save || { echo "The state could not be saved"; exit 1; }; }

# send SUBJECT TEXT MARK — email once. MARK is the change that records it.
# The mailer puts the texts into JSON as they are: no quotes, literal \n.
send() {
  local before rc
  # Mail relay unreachable: nothing was sent, so leave it for the next check.
  if ! curl -sS --max-time 10 -o /dev/null https://api.brevo.com/; then
    echo "Mail relay unreachable; trying again at the next check"
    status=1
    return 1
  fi
  before="$(cat "$state")"
  # Marked before sending, so a restart in the middle can never send twice.
  change --argjson now "$now" "$3"
  NOTIFY_SENDER_NAME="POP CRM watch" NOTIFY_SUBJECT="${prefix}$1" NOTIFY_TEXT="${prefix}$2" \
    "$mailer" popcrm-service-watch.service
  rc=$?
  case "$rc" in
    0) echo "Sent: ${prefix}$1" ;;
    # Certainly not sent: no key (1), no connection (6, 7, 35, 60), refused (22), no mailer (126, 127).
    1 | 6 | 7 | 22 | 35 | 60 | 126 | 127)
      save <<<"$before"
      echo "Email refused (exit $rc); trying again at the next check"
      status=1
      return 1
      ;;
    # Anything else may have gone out, so never resend.
    *) echo "Email outcome unknown (exit $rc); not resending"; status=1 ;;
  esac
}

due() { [ $((now - $(get "$1 // 0"))) -ge "$gap" ]; }

# Three tries, so a restart for a release is not an outage.
service_works() {
  local try
  for try in 1 2 3; do
    [ "$try" -eq 1 ] || sleep "$retry_wait"
    curl -fsS --max-time 20 "$url" 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1 && return 0
  done
  return 1
}

check_service() {
  local reported
  reported="$(get '.down // false')"
  if service_works; then
    echo "OK: the meeting service answered"
    [ "$reported" = true ] || return 0
    due .service_mail || { echo "Working again; the email waits, one was sent less than 30 minutes ago"; return 0; }
    send "POP CRM meeting service is working again" \
      "The meeting service answers again. Checked: ${shown}\n\nNothing to do." \
      '.down = false | .service_mail = $now'
  else
    echo "FAILED: the meeting service did not answer correctly, three times"
    status=1
    [ "$reported" = false ] || { echo "This outage was already reported; no email"; return 0; }
    due .service_mail || { echo "The email waits, one was sent less than 30 minutes ago"; return 0; }
    send "POP CRM meeting service is not working" \
      "The always-on POP CRM service did not answer correctly, three times in a row. Last check: ${shown}\n\nNew meetings may not arrive and Ask AI may not answer. You get one more email when it works again.${help}" \
      '.down = true | .service_mail = $now'
  fi
}

# Add what the reader found, and record how far it read, in one move. The start
# must be where we stopped, or lines would be counted twice.
collect_errors() {
  if [ -s "$batch" ] && jq -e --slurpfile state "$state" '.since == ($state[0].cursor // .since)' "$batch" >/dev/null; then
    change --slurpfile batch "$batch" --argjson max "$max_failures" '
      .cursor = $batch[0].until | .unread = 0 | .unread_reported = false
      | reduce ($batch[0].counts | to_entries[]) as $new (.;
          (if (.waiting // {}) | has($new.key) or length < $max then $new.key else "other" end) as $key
          | .waiting[$key] += $new.value)'
    return
  fi
  change '.unread += 1'
  echo "Error reports could not be read, $(get .unread) time(s) in a row"
  status=1
  [ "$(get .unread)" -ge "$unreadable_limit" ] && [ "$(get '.unread_reported // false')" = false ] || return 0
  send "POP CRM error reports cannot be read" \
    "The log of the POP CRM service could not be found or read for about 30 minutes, so errors on staff screens reach nobody. Its container may have a new name. Last try: ${shown}\n\nThis is the only email until it can be read again.${help}" \
    '.unread_reported = true'
}

report_errors() {
  local total list
  total="$(get '[.waiting // {} | .[]] | add // 0')"
  [ "$total" -gt 0 ] || return 0
  due .errors_mail || { echo "$total error report(s) wait for the next email"; return 0; }
  list="$(get '
    (.waiting | to_entries | sort_by(-.value)) as $all
    | ($all[:10] | map("\(.value) x \(.key)")) + (if ($all | length) > 10 then ["and \(($all | length) - 10) other kinds"] else [] end)
    | join("\\n")')"
  send "POP CRM: ${total} error report(s) from staff screens" \
    "Staff screens reported errors. Found: ${shown}\n\n${list}\n\nThe details are in the log of the POP CRM service, in the lines with client_error. More reports are sent together, at most every 30 minutes.${help}" \
    '.waiting = {} | .errors_mail = $now'
}

jq -e 'type == "object"' "$state" >/dev/null 2>&1 || {
  [ ! -e "$state" ] || echo "The saved state was damaged; starting again"
  echo '{}' > "$state" || exit 1
}

if [ "${1:-}" = "--drill" ]; then
  prefix="TEST - "
  gap=0
  retry_wait=1
  real="$url"
  echo '{}' > "$state"
  url="${real}-drill-no-such-page" && check_service
  url="$real" && status=0 && check_service
  moment="$(date -u +%Y-%m-%dT%H:%M:%S.%NZ)"
  jq -n --arg at "$moment" '{since: $at, until: $at, counts: {"Drill.example (Error)": 1}}' > "$batch"
  collect_errors
  report_errors
  rm -f "$state"
  exit "$status"
fi

check_service
collect_errors
report_errors
exit "$status"
