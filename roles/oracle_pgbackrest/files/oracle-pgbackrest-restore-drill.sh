#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# != 4 || ! $1 =~ ^([12])-([0-9]{1,12})$ || ! $2 =~ ^(17|18)$ ]] ||
    [[ $(id -un) != postgres ]]; then
    echo 'Expected repository-epoch, PostgreSQL major, scratch mount and production mount as postgres.' >&2
    exit 2
fi
repo=${1%%-*}
epoch=${1#*-}
target=$(date --utc --date="@$epoch" '+%Y-%m-%d %H:%M:%S+00')
if (( 10#$epoch >= $(date +%s) )); then
    echo 'The recovery target must be in the past.' >&2
    exit 2
fi

mount=$3
if [[ ! $mount =~ ^/[a-zA-Z0-9/_-]+$ || $(realpath -e -- "$mount") != "$mount" ]] ||
    ! findmnt --mountpoint "$mount" >/dev/null ||
    ! production_device=$(stat -c %d -- "$4") ||
    ! scratch_device=$(stat -c %d -- "$mount") ||
    [[ $scratch_device == "$production_device" ]]; then
    echo 'The drill requires a separate mounted scratch filesystem.' >&2
    exit 2
fi

bin=/usr/lib/postgresql/$2/bin
scratch=$(mktemp -d -- "$mount/oracle-pitr.XXXXXXXX")
data=$scratch/data
socket=$scratch/socket

cleanup() {
    local status=$?
    if [[ -f $data/postmaster.pid ]] &&
        ! "$bin/pg_ctl" -D "$data" -m immediate -w -t 30 stop; then
        echo "Could not stop the scratch cluster at $scratch." >&2
        return 1
    fi
    rm -rf -- "$scratch"
    return "$status"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

mkdir -- "$data" "$socket" "$scratch/tablespaces" "$scratch/lock" "$scratch/log"
backup=(/usr/bin/pgbackrest --config=/etc/oracle-pgbackrest/pgbackrest.conf --stanza=oracle
        "--repo=$repo" "--pg1-path=$data" "--lock-path=$scratch/lock" "--log-path=$scratch/log")
"${backup[@]}" --type=time "--target=$target" --target-action=promote \
    "--tablespace-map-all=$scratch/tablespaces" restore

# Never load settings from the backed-up cluster into the drill.
: > "$data/postgresql.auto.conf"
printf '%s\n' 'local all all peer' > "$scratch/pg_hba.conf"
cat > "$scratch/postgresql.conf" <<EOF
listen_addresses = ''
port = 5432
unix_socket_directories = '$socket'
hba_file = '$scratch/pg_hba.conf'
archive_mode = off
restore_command = '${backup[*]} archive-get "%f" "%p"'
recovery_target_time = '$target'
recovery_target_action = promote
EOF
"$bin/pg_ctl" -D "$data" -l "$scratch/postgres.log" -w -t 300 \
    -o "-c config_file=$scratch/postgresql.conf" start

for ((attempt = 0; attempt < 120; attempt++)); do
    if [[ $("$bin/psql" -X -h "$socket" -p 5432 -d postgres -Atq \
        -c 'SELECT pg_is_in_recovery()' 2>/dev/null) == f ]]; then
        "$bin/pg_ctl" -D "$data" -m fast -w -t 60 stop
        "$bin/pg_checksums" --check -D "$data"
        printf 'PASS: repository %s reached PITR target %s and passed page checksums.\n' "$repo" "$target"
        exit 0
    fi
    if ! "$bin/pg_ctl" -D "$data" status >/dev/null; then break; fi
    sleep 5
done
cat "$scratch/postgres.log" >&2
echo 'The scratch cluster did not reach the requested recovery target.' >&2
exit 1
