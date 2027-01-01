#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

for script in roles/oracle_pgbackrest/files/*.sh; do
    bash -n "$script"
done

python3 - <<'PY'
import ipaddress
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

role_paths = [Path("roles") / name for name in ("oracle_postgres", "oracle_db_firewall", "oracle_pgbackrest")]
paths = [p for role in role_paths for p in role.rglob("*") if p.is_file()]
paths += [Path(p) for p in ("inventory/group_vars/oracle_db.yml", "playbooks/oracle-db.yml", "tests/test-oracle-db-roles.sh")]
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


def render(role, file):
    return jinja.from_string(read(f"roles/{role}/templates/{file}.j2")).render(variables)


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
    "repo1-type": "s3",
    "repo1-s3-region": "nyc3",
    "repo1-s3-endpoint": "nyc3.digitaloceanspaces.com",
    "repo1-cipher-type": "aes-256-cbc",
    "repo2-cipher-type": "aes-256-cbc",
    "repo2-host-type": "ssh",
}.items() <= backup.items()
assert backup["repo1-cipher-pass"] == backup["repo2-cipher-pass"] == defaults["pgbackrest_cipher_pass"]
archive = settings(render("oracle_pgbackrest", "oracle-archive.conf"))
assert archive["archive_mode"] == "on" and "archive-push" in archive["archive_command"]
drill = read("roles/oracle_pgbackrest/files/oracle-pgbackrest-restore-drill.sh")
for required in ("--type=time", "--target-action=promote", "pg_is_in_recovery()", "pg_checksums", "listen_addresses = ''"):
    assert required in drill, required
print("PASS: Oracle database inventory, network isolation, PostgreSQL settings and encrypted backup invariants")
PY
