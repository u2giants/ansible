#!/usr/bin/env bash
# search-health-check — one email per outage of the PopDAM text search service.
#
# Run every 5 minutes by search-health-check.timer (role search_health_alert,
# u2giants/popdam3#2190, owner ruling 2026-12-24). A check fails when the service does not
# answer, either model is missing, or its own test search (one a minute) fails or
# takes over 3 seconds (popdam3#2670). Two failures in a row send one email through
# the existing popcrm_worker_notify mailer; a good check ends the outage.
#
#   search-health-check               check, and alert if due
#   search-health-check --test-email  send one marked test email; state untouched
set -uo pipefail

url="${SEARCH_HEALTH_URL:-https://text-embed.designflow.app/health/search}"
mailer="${SEARCH_HEALTH_MAILER:-/usr/local/bin/popcrm-worker-failure-notify}"
state="${STATE_DIRECTORY:?run through search-health-check.service}"
now="$(TZ=America/New_York date '+%Y-%m-%d %I:%M %p %Z')"

# The mailer puts these into JSON as they are: fixed wording only, literal \n.
send() {
  NOTIFY_SENDER_NAME="PopDAM search check" NOTIFY_SUBJECT="$1" NOTIFY_TEXT="$2" \
    "$mailer" search-health-check.service
}

if [ "${1:-}" = "--test-email" ]; then
  send "TEST - PopDAM search outage email" \
    "This is a test. PopDAM search is not down because of this message.\n\nA real alert uses this same route. Sent: ${now}"
  exit
fi

if ! body="$(curl -fsS --max-time 20 "$url")"; then
  problem="The text search service did not answer, or its own test searches fail or are too slow."
elif ! jq -e '.ok == true and ([.model, .text_model] | all(type == "string" and length > 0))' \
    >/dev/null 2>&1 <<<"$body"; then
  problem="The text search service answered, but not with both of its search models."
else
  rm -f "$state/failures" "$state/reported" || exit 1
  echo "OK: search service answered with both models"
  exit 0
fi

failures="$(cat "$state/failures" 2>/dev/null)"
[[ "$failures" =~ ^[0-9]{1,6}$ ]] || failures=0
failures=$((10#$failures + 1))
echo "$failures" > "$state/failures" || exit 1
echo "FAILED (${failures} in a row): ${problem}"

[ "$failures" -ge 2 ] || exit 1
if [ -e "$state/reported" ]; then
  echo "This outage was already reported; no email"
  exit 1
fi

# Mail relay unreachable: nothing was sent, so leave it for the next check.
if ! curl -sS --max-time 10 -o /dev/null https://api.brevo.com/; then
  echo "Mail relay unreachable; trying again at the next check"
  exit 1
fi

# Marked before sending, so a restart in the middle can never send twice.
: > "$state/reported" || exit 1
send "PopDAM search is not working normally" \
  "${problem}\n\nIt failed two checks in a row, about 5 minutes apart. Last check: ${now}\n\nSearching PopDAM may give poor results or none. Start a Claude chat on PopDAM and paste this email.\n\nThis is the only email for this outage. No email is sent when search works again."
rc=$?
case "$rc" in
  0) echo "Outage email sent" ;;
  # Certainly not sent: no key (1), no connection (6, 7, 35, 60), refused (22), no mailer (126, 127).
  1 | 6 | 7 | 22 | 35 | 60 | 126 | 127)
    rm -f "$state/reported"
    echo "Email refused (exit ${rc}); trying again at the next check"
    ;;
  # Anything else may have gone out, so never resend.
  *) echo "Email outcome unknown (exit ${rc}); not resending" ;;
esac
exit 1
