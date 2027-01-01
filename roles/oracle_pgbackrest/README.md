# Ashburn PostgreSQL deployment and restore

[Stage 2.1 decision](https://github.com/u2giants/theoracle/issues/3326#issuecomment-8269302640)

The dedicated play uses the preprovisioned Ashburn Ubuntu host, its local ext4 NVMe disk, the Hetzner private network, and Tailscale. Cloud firewall and private network attachment are provisioned outside this play. Confirm the cloud firewall denies public inbound traffic. Populate the controller environment from approved private configuration and 1Password. The environment variable names are in the dedicated inventory variables. Use the mount source reported by `findmnt`, and preseed the trusted Tailscale SSH host key on the controller.

Apply both firewall switches during the authorized rollout. The firewall requires an existing Tailscale SSH session on port 22. PostgreSQL 18 is the default, and 17 is available for a fresh cluster. The configured certificate must be trusted by the client on the Hetzner private network. PGDG ships `pg_trgm` and `btree_gist` with the PostgreSQL server. The application migration enables extensions in the application database. The optional PGroonga install requires the SHA-256 of the verified Groonga repository bootstrap package in `oracle_postgres_pgroonga_apt_sha256`.

Spaces holds repo1 in NYC3. Repo2 uses the Synology Tailscale hostname and an SSH-only repository account named `pgbackrest`. Before applying, provision the NAS with a matching pgBackRest version available at `/usr/bin/pgbackrest`, a writable repository at the inventory path, and the authorized public half of the injected SSH key. Pin the NAS host key and restrict its repository account to pgBackRest. The NAS repository path must be backed by the intended Synology volume.

Each destination retains four full backup chains. The timers run incremental backups Monday through Saturday and full backups on Sunday in New York time. WAL archiving runs continuously to both repositories. Check the archive logs and local WAL disk usage when either destination is unavailable. The pgBackRest cipher passphrase must remain available for as long as those backup chains are retained.

## Live verification

Run the full backup service and confirm a successful backup in each repository. Verify that a later WAL segment reaches both destinations and select a recovery target within that archived window. Provision a separate scratch filesystem at `pgbackrest_restore_mount` with space for the cluster and grant the `postgres` account write access. Start `oracle-pgbackrest-restore-drill@1-EPOCH.service` for Spaces or `oracle-pgbackrest-restore-drill@2-EPOCH.service` for Synology, substituting the recovery target's Unix epoch seconds. The service logs a pass only after PostgreSQL has reached the requested target and an offline page checksum scan succeeds. A hard service timeout may leave the drill directory for inspection.

Verify the allowed TLS connection from the configured private LAN client, rejected plaintext and unauthorized connections, and a fresh Tailscale SSH session. Record live results on #3326 before cutover.
