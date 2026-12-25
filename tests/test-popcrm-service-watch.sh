#!/usr/bin/env bash
# Exercise popcrm-service-watch and its log reader with the real mailer script and
# stand-ins for curl and docker. Every name and address here is invented.
# The parts do not depend on each other: each has its own folder, and they run
# side by side.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FILES="$ROOT/roles/popcrm_service_watch/files"
ALL="$(mktemp -d)"; trap 'rm -rf "$ALL"' EXIT

prepare() {
T="$ALL/$1"
mkdir -p "$T/bin"
export T PATH="$T/bin:$PATH" STATE_DIRECTORY="$T/state" RUNTIME_DIRECTORY="$T/run" BREVO_API_KEY=fake
export POPCRM_WATCH_URL=https://service.example/health POPCRM_WATCH_RETRY_WAIT=0
export POPCRM_WATCH_CONTAINERS='name=^old$ label=app=new'
export POPCRM_WATCH_MAILER="$ROOT/roles/popcrm_worker_notify/files/popcrm-worker-failure-notify.sh"
printf '#!/usr/bin/env bash\n' > "$T/bin/logger"
# Health answers come from $T/health, one line a try; the last line repeats.
cat > "$T/bin/curl" <<'EOS'
#!/usr/bin/env bash
data=""; for ((i = 1; i <= $#; i++)); do [ "${!i}" = --data ] && { j=$((i + 1)); data="${!j}"; }; done
case "${!#}" in
  */health)
    answer="$(head -n 1 "$T/health")"
    [ "$(wc -l < "$T/health")" -le 1 ] || sed -i 1d "$T/health"
    [ "$answer" != down ] || exit 22; printf '%s' "$answer" ;;
  */smtp/email) printf '%s\n' "$data" >> "$T/sent"; [ ! -e "$T/kill" ] || kill -9 "$(cat "$T/pid")"; exit "$(cat "$T/mailrc")" ;;
  https://api.brevo.com/) exit "$(cat "$T/relayrc")" ;;
  *) exit 22 ;;
esac
EOS
# A container is a file $T/docker/<id> whose first line is the filter it matches.
cat > "$T/bin/docker" <<'EOS'
#!/usr/bin/env bash
[ ! -e "$T/dockerdown" ] || exit 1
case "$1" in
  ps) for f in "$T"/docker/*; do [ -e "$f" ] && [ "$(head -n 1 "$f")" = "${!#}" ] && basename "$f"; done; exit 0 ;;
  logs) [ "$(cat "$T/logfail")" != "${!#}" ] || { sed 1d "$T/docker/${!#}"; exit 1; }; sed 1d "$T/docker/${!#}" ;;
esac
EOS
chmod +x "$T/bin/"*
}

up='{"ok":true,"git_sha":"abc1234"}'
at() { printf '2026-12-25T12:%02d:00.000000000Z' "$1"; }
reset() {
  rm -rf "$T/state" "$T/run" "$T/docker" "$T/kill" "$T/dockerdown"; mkdir "$T/state" "$T/run" "$T/docker"
  : > "$T/sent"; : > "$T/out"; echo 0 > "$T/mailrc"; echo 0 > "$T/relayrc"; echo none > "$T/logfail"; echo "$up" > "$T/health"
  echo 'name=^old$' > "$T/docker/c-old"
}
# One 5-minute run at the given minute past the hour: reader first, as in the unit.
read_log() { rm -rf "$T/run"; mkdir "$T/run"; POPCRM_WATCH_UNTIL="$(at "$1")" bash "$FILES/popcrm-client-error-read.sh" >> "$T/out" 2>&1 || true; }
watch() { POPCRM_WATCH_NOW=$((1798200000 + $1 * 60)) bash "$FILES/popcrm-service-watch.sh" >> "$T/out" 2>&1 || true; }
run() { read_log "$1"; watch "$1"; }
# line MINUTE [CONTAINER] [AREA] [COUNT] — reports in a container's log
line() {
  local entry i
  entry="$(at "$1") $(jq -cn --arg area "${3:-query.notes}" '{level: "error", job: "fireflies-server", event: "client_error", profileId: "secret-person", area: $area, name: "PostgrestError", code: "57014", message: "secret message", path: "/secret-page"}')"
  for ((i = 0; i < ${4:-1}; i++)); do printf '%s\n' "$entry"; done >> "$T/docker/${2:-c-old}"
}
fail() { echo "FAIL: $1"; cat "$T/out" "$T/sent"; exit 1; }
sent() { local n; n="$(wc -l < "$T/sent")"; [ "$n" -eq "$1" ] || fail "$2 (sent $n, expected $1)"; echo "PASS: $2"; }
last() { tail -n 1 "$T/sent" | jq -e "$1" >/dev/null || fail "$2"; echo "PASS: $2"; }

# The service
test_service() {
reset; run 0; run 5; sent 0 "a working service sends nothing"
printf 'down\ndown\n%s\n' "$up" > "$T/health"; run 10; sent 0 "a restart covered by the three tries sends nothing"
echo down > "$T/health"; run 15; sent 1 "an outage is emailed at the first check"
last '.sender.name == "POP CRM watch" and .subject == "POP CRM meeting service is not working"' "it says what is wrong"
run 20; run 50; sent 1 "nothing more while the outage lasts"
echo "$up" > "$T/health"; run 55; sent 2 "one email when it works again"
last '.subject == "POP CRM meeting service is working again"' "it says the service is back"
run 59; sent 2 "and only one"
for bad in '{"ok":false}' 'not json' '' '{"ok":"true"}'; do
  reset; echo "$bad" > "$T/health"; run 0; sent 1 "treated as an outage: '$bad'"
done
reset; echo down > "$T/health"; run 0; echo "$up" > "$T/health"; run 5; echo down > "$T/health"; run 10
echo "$up" > "$T/health"; run 15; echo down > "$T/health"; run 20; sent 1 "a service that flips sends one email in 30 minutes"
run 35; sent 1 "and none later when the last email is still true"
echo "$up" > "$T/health"; run 40; sent 2 "the next change is emailed"
}

# Error reports
test_reports() {
reset; line 0; run 1; sent 0 "reports from before the first run are not sent"
line 3; run 5; sent 1 "the first report is emailed at once"
last '.subject == "POP CRM: 1 error report(s) from staff screens" and (.textContent | contains("1 x query.notes (PostgrestError 57014)"))' "it names the screen and the error"
! grep -q secret "$T/sent" || fail "the email carries the message, page or person"
echo "PASS: the message, page and person stay in the log"
line 6 c-old query.notes 100
run 10; run 15; run 30; sent 1 "a hundred more within 30 minutes wait"
run 35; sent 2 "and go out together"
last '.textContent | contains("100 x query.notes")' "with the right count"
run 40; sent 2 "each report is counted once"

reset; run 1; line 3 c-old 'jane@shop.example'; line 3 c-old 'Acme "Stores"'; line 3 c-old $'two\nlines'; line 3 c-old $'query.notes\n'
printf '%s not json "event":"client_error"\n' "$(at 3)" >> "$T/docker/c-old"
run 5; last '.textContent | contains("4 x other")' "a report with an unexpected area is counted without its text"
! grep -qi 'jane\|acme\|two' "$T/sent" || fail "unexpected text reached the email"

reset; run 1; line 3 c-old area.x0
for ((i = 1; i < 70; i++)); do sed -n '2s/area\.x0/area.x'"$i"'/p' "$T/docker/c-old"; done > "$T/more"
cat "$T/more" >> "$T/docker/c-old"; run 5
last '.subject | contains("70 error")' "many different errors are all counted"
last '.textContent | contains("and 41 other kinds")' "but at most 50 kinds are kept and 10 are listed"
}

# A release with another container name
test_release() {
reset; run 1; echo 'label=app=new' > "$T/docker/c-new-1"
line 3 c-old; line 4 c-new-1; run 5; sent 1 "two containers at once are both read"
last '.subject | contains("2 error")' "and both counted"
line 6 c-new-1; rm "$T/docker/c-old"; mv "$T/docker/c-new-1" "$T/docker/c-new-2"; line 8 c-new-2
run 40; last '.subject | contains("2 error")' "a new container name goes on where the last one stopped"

reset; run 1; echo 'label=app=new' > "$T/docker/c-new"; line 3 c-old; line 3 c-new
echo c-old > "$T/logfail"; run 5; sent 0 "nothing is counted when one of the logs cannot be read"
echo none > "$T/logfail"; run 10; sent 1 "the next run reads both again"
last '.subject | contains("2 error")' "without counting anything twice"

reset; run 1; rm "$T/docker/c-old"; for m in 5 10 15 20 25; do run "$m"; done
sent 0 "a container that is briefly missing sends nothing"
run 30; sent 1 "one that stays missing is emailed"
last '.subject == "POP CRM error reports cannot be read"' "it says that reports reach nobody"
run 35; run 59; sent 1 "once"
reset; run 1; : > "$T/dockerdown"; for m in 5 10 15 20 25 30; do run "$m"; done; sent 1 "the same when Docker does not answer"
}

# Crashes and mail trouble
test_trouble() {
reset; run 1; line 3; read_log 5; read_log 10; watch 10; sent 1 "a crash after reading loses nothing"
last '.subject | contains("1 error")' "and doubles nothing"
watch 45; sent 1 "a file that was already counted is not counted again"

reset; run 1; line 3; echo 22 > "$T/mailrc"; run 5; echo 0 > "$T/mailrc"; line 7; run 10
last '.subject | contains("2 error")' "a refused email is sent at the next check, with what is new"
reset; echo down > "$T/health"; echo 22 > "$T/mailrc"; run 0; echo 0 > "$T/mailrc"; run 5; run 10; sent 2 "a refused outage email is tried again once"
reset; echo down > "$T/health"; echo 28 > "$T/mailrc"; run 0; run 5; run 40; sent 1 "an email with an unknown outcome is never repeated"
reset; echo down > "$T/health"; echo 7 > "$T/relayrc"; run 0; sent 0 "mail relay unreachable: nothing sent"
echo 0 > "$T/relayrc"; run 5; sent 1 "sent once the mail relay is reachable"

reset; echo down > "$T/health"; : > "$T/kill"
{ POPCRM_WATCH_NOW=1798200000 bash -c 'echo $$ > "$T/pid"; exec bash "$0"' "$FILES/popcrm-service-watch.sh" >> "$T/out" 2>&1; } 2>/dev/null || true
rm "$T/kill"; sent 1 "a check killed while sending had sent one"
run 5; sent 1 "the next check does not send it again"

reset; echo 'damaged' > "$T/state/state.json"; run 1; line 3; run 5; sent 1 "a damaged state starts again instead of stopping the watch"
reset; echo down > "$T/health"; if bash "$FILES/popcrm-service-watch.sh" >> "$T/out" 2>&1; then fail "a failed check must exit non-zero"; fi
}

# The drill
test_drill() {
reset; bash "$FILES/popcrm-service-watch.sh" --drill >> "$T/out" 2>&1 || fail "the drill failed"
sent 3 "the drill sends three emails"
jq -se 'all(.[]; (.subject | startswith("TEST - ")) and (.textContent | startswith("TEST - ")))
  and (map(.subject) | (.[0] | contains("not working")) and (.[1] | contains("working again")) and (.[2] | contains("1 error")))' "$T/sent" >/dev/null || fail "drill emails"
echo "PASS: down, working again and one report, each marked TEST"
}

# Name parts to run only those.
parts="${*:-service reports release trouble drill}"
for part in $parts; do
  (set -e; prepare "$part"; "test_$part") > "$ALL/$part.log" 2>&1 &
  eval "pid_$part=$!"
done
result=0
for part in $parts; do
  pid="pid_$part"
  wait "${!pid}" || result=1
  cat "$ALL/$part.log"
done
[ "$result" -eq 0 ] && echo "All POP CRM service watch tests passed"
exit "$result"
