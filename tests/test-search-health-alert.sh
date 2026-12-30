#!/usr/bin/env bash
# Exercise search-health-check with the real mailer script and a fake curl.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$ROOT/roles/search_health_alert/files/search-health-check.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/state"
export T PATH="$T/bin:$PATH" STATE_DIRECTORY="$T/state" BREVO_API_KEY=fake
export SEARCH_HEALTH_MAILER="$ROOT/roles/popcrm_worker_notify/files/popcrm-worker-failure-notify.sh"
printf '#!/usr/bin/env bash\n' > "$T/bin/logger"
cat > "$T/bin/curl" <<'EOS'
#!/usr/bin/env bash
data=""; for ((i = 1; i <= $#; i++)); do [ "${!i}" = --data ] && { j=$((i + 1)); data="${!j}"; }; done
case "${!#}" in
  */health/search) [ -s "$T/health" ] || exit 22; cat "$T/health" ;;
  */smtp/email) printf '%s\n' "$data" >> "$T/sent"; [ ! -e "$T/kill" ] || kill -9 "$(cat "$T/pid")"; exit "$(cat "$T/mailrc")" ;;
  *) exit "$(cat "$T/relayrc")" ;;
esac
EOS
chmod +x "$T/bin/"*
good='{"ok":true,"model":"a","text_model":"b"}'
reset() { rm -rf "$T/state" "$T/sent" "$T/kill"; mkdir "$T/state"; : > "$T/sent"; echo 0 > "$T/mailrc"; echo 0 > "$T/relayrc"; : > "$T/health"; }
run() { bash "$CHECK" "$@" > "$T/out" 2>&1 || true; }
fail() { echo "FAIL: $1"; cat "$T/out"; exit 1; }
sent() { local n; n="$(wc -l < "$T/sent")"; [ "$n" -eq "$1" ] || fail "$2 (sent $n, expected $1)"; echo "PASS: $2"; }

reset; run; sent 0 "one failed check sends nothing"
run; sent 1 "the second failed check in a row sends one email"
jq -e '.subject == "PopDAM search is not working normally" and .sender.name == "PopDAM search check" and (.textContent | contains("did not answer"))' "$T/sent" >/dev/null || fail "email content"
echo "PASS: the email is valid and says what failed"
run; run; sent 1 "no more email while the outage lasts, including after a restart"
echo "$good" > "$T/health"; run; sent 1 "no email when it works again"
: > "$T/health"; run; run; sent 2 "a new outage sends its own email"

reset; run; echo "$good" > "$T/health"; run; : > "$T/health"; run; sent 0 "a good check between two failures sends nothing"

for bad in '{"ok":true,"model":"a","text_model":null}' '{"ok":true,"model":"a"}' '{"ok":true,"model":"","text_model":"b"}' '{"ok":true,"text_model":"b"}' '{"ok":false,"model":"a","text_model":"b"}' 'not json'; do
  reset; echo "$bad" > "$T/health"; run; run; sent 1 "treated as an outage: $bad"
done
reset; echo "$good" > "$T/health"; bash "$CHECK" >/dev/null; run; sent 0 "a healthy service sends nothing and exits 0"

reset; echo 22 > "$T/mailrc"; run; run; sent 1 "a refused send was attempted"
[ ! -e "$T/state/reported" ] || fail "refused send left the outage marked as reported"
echo 0 > "$T/mailrc"; run; sent 2 "a refused send is not marked as reported and is sent at the next check"
run; sent 2 "and only once"
for rc in 28 18; do
  reset; echo "$rc" > "$T/mailrc"; run; run; run; sent 1 "a send with an unknown outcome (exit $rc) is never repeated"
done
reset; echo 7 > "$T/relayrc"; run; run; sent 0 "mail relay unreachable: nothing sent"
echo 0 > "$T/relayrc"; run; sent 1 "sent once the mail relay is reachable"

reset; run; : > "$T/kill"
{ bash -c 'echo $$ > "$T/pid"; exec bash "$0"' "$CHECK" > "$T/out" 2>&1; } 2>/dev/null || true
rm "$T/kill"; sent 1 "a check killed while sending had sent one"
run; sent 1 "the next check after that does not send again"

reset; run --test-email; sent 1 "the test email is sent"
jq -e '.subject | startswith("TEST")' "$T/sent" >/dev/null || fail "test email subject"
[ -z "$(ls "$T/state")" ] || fail "test email touched the outage state"
echo "PASS: it is marked TEST and leaves the outage state alone"

reset; printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/logger"; run; run; run
printf '#!/usr/bin/env bash\n' > "$T/bin/logger"; sent 1 "a log fault after a sent email does not send it again"
if bash "$CHECK" > "$T/out" 2>&1; then fail "a failed check must exit non-zero"; fi

# The POP CRM alerts keep their wording.
reset; bash "$SEARCH_HEALTH_MAILER" popcrm-reroute.service
jq -e '.sender.name == "POP CRM workers (hetz)" and .subject == "POP CRM worker failed: popcrm-reroute.service" and (.textContent | startswith("A POP CRM background worker failed on host hetz.\n\nFailed unit: popcrm-reroute.service\nFailed at: "))' "$T/sent" >/dev/null || fail "POP CRM wording"
echo "PASS: POP CRM alert wording is unchanged"
