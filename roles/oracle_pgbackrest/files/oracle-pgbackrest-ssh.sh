#!/usr/bin/env bash
set -euo pipefail

exec /usr/bin/ssh -F /dev/null \
    -o BatchMode=yes -o IdentitiesOnly=yes -o BindInterface=tailscale0 \
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/oracle-pgbackrest/known_hosts \
    -o GlobalKnownHostsFile=/dev/null -o ConnectTimeout=15 \
    -i /etc/oracle-pgbackrest/synology.key "$@"
