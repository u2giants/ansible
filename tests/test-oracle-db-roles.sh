#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

for script in roles/oracle_pgbackrest/files/*.sh; do
    bash -n "$script"
done

python3 - <<'PY'
import ipaddress
import json
import re
from pathlib import Path

import yaml
from jinja2 import Environment, StrictUndefined


def read(path):
    return Path(path).read_text(encoding="utf-8")


def uncomment(text):
    return [line.strip() for line in text.splitlines() if line.strip() and not line.lstrip().startswith("#")]


def settings(text):
    return dict(tuple(field.strip() for field in line.split("=", 1)) for line in uncomment(text) if "=" in line)


inventory = read("inventory/oracle_db.ini")
oracle_inventory = re.search(r"(?m)^\[oracle_db\]\n([^\[]+)", inventory)[1]
assert uncomment(oracle_inventory) == ["oracle-db-ash-1"], oracle_inventory

role_paths = [Path("roles") / name for name in ("oracle_postgres", "oracle_db_firewall", "oracle_pgbackrest", "oracle_bootstrap")]
paths = [p for role in role_paths for p in role.rglob("*") if p.is_file()]
paths += [Path(p) for p in (
    "inventory/group_vars/oracle_db.yml", "playbooks/oracle-db.yml", "playbooks/oracle-db-bootstrap.yml",
    "tests/test-oracle-db-roles.sh",
)]
ip_like = re.compile(r"(?<![\w.:])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])|(?<![\w:])[a-fA-F0-9:]*:[a-fA-F0-9:]*:[a-fA-F0-9:]*(?![\w:])")
for file, content in [(p, read(p)) for p in paths] + [("oracle inventory", oracle_inventory)]:
    for candidate in ip_like.findall(content):
        try:
            ipaddress.ip_address(candidate)
        except ValueError:
            continue
        raise AssertionError(f"{file}: concrete IP address in public source")
    if Path(file).suffix == ".yml":
        yaml.safe_load(content)
    if Path(file).suffix == ".sh":
        assert b"\r" not in Path(file).read_bytes(), f"{file}: shell script must have LF endings"

play, = yaml.safe_load(read("playbooks/oracle-db.yml"))
assert play["hosts"] == "oracle_db"
assert "hetzner" not in read("playbooks/oracle-db.yml")
firewall, = (role for role in play["roles"] if role["role"] == "oracle_db_firewall")
assert firewall["when"] == ["enable_phase2 | bool", "oracle_db_firewall_apply | bool"]
defaults = yaml.safe_load(read("inventory/group_vars/oracle_db.yml"))
assert defaults["enable_phase2"] is defaults["oracle_db_firewall_apply"] is False

# Render with synthetic values constructed in memory, never committed addresses.
oracle_ip = str(ipaddress.IPv4Address((10 << 24) + 20))
hetz_ip = str(ipaddress.IPv4Address((10 << 24) + 21))
variables = defaults | {
    "oracle_db_private_lan_ip": oracle_ip,
    "hetz_private_lan_ip": hetz_ip,
    "oracle_db_private_iface": "test-lan",
}
jinja = Environment(undefined=StrictUndefined)
jinja.filters["from_json"] = json.loads


def render(role, file):
    return jinja.from_string(read(f"roles/{role}/templates/{file}.j2")).render(variables)


bootstrap, = yaml.safe_load(read("playbooks/oracle-db-bootstrap.yml"))
assert bootstrap["hosts"] == "oracle_db" and bootstrap["roles"] == ["oracle_bootstrap"]
assert bootstrap["gather_facts"] is False and bootstrap["become"] is True
bootstrap_env = {"ORACLE_DB_BOOTSTRAP_HOST": "bootstrap.example", "ORACLE_DB_BOOTSTRAP_SSH_ARGS": "-J hetz"}


def env_lookup(plugin, name):
    assert plugin == "ansible.builtin.env"
    return bootstrap_env.get(name, "")


def bootstrap_var(name):
    return jinja.from_string(bootstrap["vars"][name]).render(lookup=env_lookup)


assert bootstrap_var("ansible_host") == "bootstrap.example"
assert bootstrap_var("ansible_user") == "root"
bootstrap_env["ORACLE_DB_BOOTSTRAP_USER"] = "bootstrap"
assert bootstrap_var("ansible_user") == "bootstrap"
assert bootstrap_var("ansible_ssh_common_args") == "-o StrictHostKeyChecking=yes -J hetz"

bootstrap_tasks = yaml.safe_load(read("roles/oracle_bootstrap/tasks/main.yml"))
registration, = (task for task in bootstrap_tasks if "block" in task)


def should_register(state, check=False):
    return all(
        jinja.compile_expression(condition)(
            ansible_check_mode=check,
            oracle_bootstrap_tailscale_status={"stdout": json.dumps({"BackendState": state})},
        )
        for condition in registration["when"]
    )


assert should_register("NeedsLogin")
assert not should_register("Running") and not should_register("NeedsLogin", check=True)
join, = (task for task in registration["block"] if "ansible.builtin.command" in task)
command = join["ansible.builtin.command"]
assert command["argv"][:2] == ["tailscale", "up"]
assert {"--hostname=oracle-db-ash-1", "--advertise-tags=tag:ci", "--auth-key=file:/dev/stdin"} <= set(command["argv"])
assert command["stdin"] == "{{ oracle_bootstrap_tailscale_authkey }}" and join["no_log"] is True
keys, = (task["ansible.builtin.blockinfile"] for task in bootstrap_tasks if "ansible.builtin.blockinfile" in task)
assert keys["path"] == "/home/ai/.ssh/authorized_keys" and keys["mode"] == "0600"
assert all(f"oracle_bootstrap_{key}_pubkey" in keys["block"] for key in ("ci", "admin"))
sudoers, = (task["ansible.builtin.copy"] for task in bootstrap_tasks if "ansible.builtin.copy" in task)
assert sudoers["dest"] == "/etc/sudoers.d/ai"
assert sudoers["validate"] == "visudo -cf %s" and "NOPASSWD:" in sudoers["content"]


hba = render("oracle_postgres", "pg_hba.conf")
assert all(f"{address}/0" not in hba for address in (ipaddress.IPv4Address(0), ipaddress.IPv6Address(0)))
assert [line.split() for line in uncomment(hba) if line.startswith("host")] == [
    ["hostssl", "all", "all", f"{hetz_ip}/32", "scram-sha-256"],
]
postgres = settings(render("oracle_postgres", "postgresql.conf"))
assert {
    "shared_buffers": "4GB",
    "effective_cache_size": "11GB",
    "maintenance_work_mem": "1GB",
    "work_mem": "32MB",
    "random_page_cost": "1.1",
    "password_encryption": "scram-sha-256",
    "ssl": "on",
    "listen_addresses": f"'localhost,{oracle_ip}'",
}.items() <= postgres.items()

rules = uncomment(render("oracle_db_firewall", "oracle-db.nft"))
assert "type filter hook input priority filter; policy drop;" in rules
assert [rule for rule in rules if "tcp dport" in rule] == [
    'iifname "tailscale0" tcp dport 22 accept',
    f'iifname "test-lan" ip saddr {hetz_ip}/32 ip daddr {oracle_ip} tcp dport 5432 accept',
    'tcp dport { 22, 80, 443, 5432 } drop',
]
assert rules.index('tcp dport { 22, 80, 443, 5432 } drop') < rules.index("ct state established,related accept")

backup = settings(render("oracle_pgbackrest", "pgbackrest.conf"))
assert {
    "process-max": "4",
    "repo1-type": "s3",
    "repo1-bundle": "y",
    "repo1-s3-region": "nyc3",
    "repo1-s3-endpoint": "nyc3.digitaloceanspaces.com",
    "repo1-cipher-type": "aes-256-cbc",
    "repo2-cipher-type": "aes-256-cbc",
    "repo2-type": "sftp",
    "repo2-bundle": "y",
    "repo2-path": "/home/oracle-pgbackrest",
    "repo2-sftp-host": defaults["pgbackrest_synology_host"],
    "repo2-sftp-host-user": "ai",
    "repo2-sftp-private-key-file": "/etc/oracle-pgbackrest/synology.key",
    "repo2-sftp-public-key-file": "/etc/oracle-pgbackrest/synology.key.pub",
    "repo2-sftp-known-host": "/etc/oracle-pgbackrest/known_hosts",
    "repo2-sftp-host-key-check-type": "strict",
    "repo2-sftp-host-key-hash-type": "sha256",
    "repo2-retention-full": "4",
}.items() <= backup.items()
assert {"repo2-host", "repo2-host-type", "repo2-host-user", "cmd-ssh"}.isdisjoint(backup)
assert not Path("roles/oracle_pgbackrest/files/oracle-pgbackrest-ssh.sh").exists()
assert backup["repo1-cipher-pass"] == backup["repo2-cipher-pass"] == defaults["pgbackrest_cipher_pass"]
backup_tasks = yaml.safe_load(read("roles/oracle_pgbackrest/tasks/main.yml"))
assert "pgbackrest_synology_ssh_pubkey | trim | length > 0" in backup_tasks[0]["ansible.builtin.assert"]["that"]
identity, = (task for task in backup_tasks if task["name"] == "Install the Synology SSH identity and pinned host key")
assert {entry["filename"]: entry["mode"] for entry in identity["loop"]} == {
    "synology.key": "0640", "synology.key.pub": "0644", "known_hosts": "0640",
}
postgres_tasks = yaml.safe_load(read("roles/oracle_postgres/tasks/main.yml"))
postgres_service, = (task["ansible.builtin.systemd_service"] for task in postgres_tasks if "ansible.builtin.systemd_service" in task)
assert postgres_service["daemon_reload"] is True and postgres_service["state"] == "started"
archive = settings(render("oracle_pgbackrest", "oracle-archive.conf"))
assert archive["archive_mode"] == "on" and "archive-push" in archive["archive_command"]
drill = read("roles/oracle_pgbackrest/files/oracle-pgbackrest-restore-drill.sh")
for required in ("--type=time", "--target-action=promote", "pg_is_in_recovery()", "pg_checksums", "listen_addresses = ''"):
    assert required in drill, required
print("PASS: Oracle bootstrap, database inventory, network isolation, PostgreSQL and encrypted SFTP backups")
PY
