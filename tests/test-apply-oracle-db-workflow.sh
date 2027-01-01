#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
import ipaddress
import os
import re
import subprocess
from pathlib import Path

import yaml

path = Path('.github/workflows/apply-oracle-db.yml')
source = path.read_text(encoding='utf-8')
workflow = yaml.safe_load(source)
triggers = workflow.get('on', workflow.get(True))
assert set(triggers) == {'workflow_dispatch'}, 'Only manual dispatch may trigger an apply'
inputs = triggers['workflow_dispatch']['inputs']
assert set(inputs) == {'tags', 'sha', 'check_only'}
assert inputs['tags']['default'] == 'phase1'
assert inputs['sha']['required'] is True
assert inputs['check_only']['type'] == 'boolean' and inputs['check_only']['default'] is False
assert workflow['concurrency'] == {'group': 'apply-oracle-db', 'cancel-in-progress': False}
assert workflow['permissions'] == {'contents': 'read'}
assert set(workflow['jobs']) == {'apply'}
job = workflow['jobs']['apply']
assert job['environment'] == 'production' and 'permissions' not in job
steps = job['steps']
ref_guard, sha_guard, tag_guard, reference_guard, checkout, checkout_guard = steps[:6]
assert ref_guard['if'] == "github.ref != 'refs/heads/main'"
assert checkout['uses'] == 'actions/checkout@v4'
assert checkout['with'] == {'ref': '${{ inputs.sha }}', 'persist-credentials': False}
assert sha_guard['env'] == {'SHA': '${{ inputs.sha }}', 'GH_TOKEN': '${{ github.token }}'}
assert checkout_guard['env']['SHA'] == '${{ inputs.sha }}'

tailscale, = (step for step in steps if step.get('uses') == 'tailscale/github-action@v3')
assert tailscale['with']['tags'] == 'tag:ci'
assert tailscale['with']['oauth-client-id'] == '${{ secrets.TS_OAUTH_CLIENT_ID }}'
assert tailscale['with']['oauth-secret'] == '${{ secrets.TS_OAUTH_SECRET }}'
secrets, = (step for step in steps if step.get('uses') == '1password/load-secrets-action@v2')
assert secrets['with']['export-env'] is True
runtime = Path('inventory/group_vars/oracle_db.yml').read_text(encoding='utf-8')
required = set(re.findall(r"lookup\('ansible\.builtin\.env', '([A-Z0-9_]+)'\)", runtime))
required.add('ORACLE_DB_KNOWN_HOSTS')
assert 'PGBACKREST_SYNOLOGY_SSH_PUBKEY' in required
assert set(reference_guard['env']['REFERENCES'].splitlines()) == {
    name + '_REF=${{ vars.' + name + '_REF }}' for name in required
}
assert secrets['env'] == {
    **{name: '${{ vars.' + name + '_REF }}' for name in required},
    'OP_SERVICE_ACCOUNT_TOKEN': '${{ secrets.OP_SERVICE_ACCOUNT_TOKEN }}',
    'SSH_PRIVATE_KEY': 'op://vibe_coding/ci-deploy-ssh/private_key',
}
ssh_step = steps[steps.index(secrets) + 1]['run']
assert 'umask 077' in ssh_step and 'chmod 600 ~/.ssh/id_ed25519' in ssh_step
assert 'ssh-keygen -y -f ~/.ssh/id_ed25519' in ssh_step
assert 'ssh-keygen -F "$ORACLE_DB_TAILSCALE_HOST" -f ~/.ssh/known_hosts' in ssh_step
assert 'ssh-keyscan' not in source

apply = steps[-1]
tags_input = "${{ inputs.tags || 'phase1' }}"
assert tag_guard['env']['DEPLOY_TAGS'] == tags_input
assert apply['env'] == {
    'DEPLOY_TAGS': tags_input,
    'CHECK_ONLY': "${{ inputs.check_only || vars.ENABLE_AUTO_APPLY != 'true' }}",
}
assert source.count('ansible-playbook ') == 1, 'Every apply must use the checked execution path'
for forbidden in ('ansible-galaxy', 'hetzner', 'site.yml'):
    assert forbidden not in source.lower(), f'Unexpected {forbidden} reference'
assert not re.search(r'BEGIN [A-Z ]*PRIVATE KEY', source), 'Private key header in public source'
assert b'\r' not in Path('tests/test-apply-oracle-db-workflow.sh').read_bytes()
ip_like = re.compile(
    r'(?<![\w.:])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])'
    r'|(?<![\w.:])[\da-fA-F:]*:[\da-fA-F:]*:[\da-fA-F:.]*(?![\w.:])'
)
for candidate in ip_like.findall(source):
    try:
        ipaddress.ip_address(candidate)
    except ValueError:
        continue
    raise AssertionError('Concrete IP address in public workflow')


def run(step, *, env=None, stub='', succeeds=True):
    result = subprocess.run(
        ['bash', '-e', '-c', stub + '\n' + step['run']],
        env=os.environ | (env or {}), capture_output=True, text=True,
    )
    assert (result.returncode == 0) == succeeds, (step['name'], result.stdout, result.stderr)
    return result.stdout.splitlines()


run(ref_guard, succeeds=False)
sha = 'a' * 40
sha_env = {'SHA': sha, 'GITHUB_REPOSITORY': 'example/repo'}
github = 'gh() { [[ "$*" == "api repos/example/repo/git/ref/heads/main --jq .object.sha" ]] && printf "%s\\n" "$TIP"; }'
run(sha_guard, env=sha_env | {'TIP': sha}, stub=github)
run(sha_guard, env=sha_env | {'TIP': 'b' * 40}, stub=github, succeeds=False)
run(sha_guard, env=sha_env | {'SHA': 'bad', 'TIP': 'bad'}, stub=github, succeeds=False)
git = 'git() { [[ "$*" == "rev-parse HEAD" ]] && printf "%s\\n" "$TIP"; }'
run(checkout_guard, env=sha_env | {'TIP': sha}, stub=git)
run(checkout_guard, env=sha_env | {'TIP': 'b' * 40}, stub=git, succeeds=False)

references = {f'{name}_REF': 'op://vibe_coding/example/field' for name in required}


def reference_env(values):
    return {'REFERENCES': ''.join(f'{name}={value}\n' for name, value in values.items())}


run(reference_guard, env=reference_env(references))
for bad_reference in ('', 'op://another_vault/item/field', 'plaintext'):
    for name in ('ORACLE_DB_SSH_USER_REF', 'PGBACKREST_SYNOLOGY_SSH_PUBKEY_REF'):
        run(reference_guard, env=reference_env(references | {name: bad_reference}), succeeds=False)

for tags in ('phase1', 'oracle_postgres', 'oracle_pgbackrest', 'oracle_postgres,oracle_pgbackrest', 'oracle_db_firewall'):
    tag_env = {'DEPLOY_TAGS': tags}
    run(tag_guard, env=tag_env)
    for check_only in ('true', 'false', ''):
        args = ['-i', 'inventory/oracle_db.ini', 'playbooks/oracle-db.yml', '-l', 'oracle_db', '--tags', tags]
        if tags == 'oracle_db_firewall':
            args += ['-e', 'enable_phase2=true', '-e', 'oracle_db_firewall_apply=true']
        if check_only != 'false':
            args += ['--check', '--diff']
        assert run(
            apply, env=tag_env | {'CHECK_ONLY': check_only},
            stub='ansible-playbook() { printf "%s\\n" "$@"; }',
        ) == args

for tags in ('oracle_db_firewall,phase1', 'phase1,oracle_db_firewall', 'phase2', 'all', 'phase1,', 'phase1; exit 0'):
    run(tag_guard, env={'DEPLOY_TAGS': tags}, succeeds=False)

check = yaml.safe_load(Path('.github/workflows/check.yml').read_text(encoding='utf-8'))
lint_commands = {step.get('run') for step in check['jobs']['lint']['steps']}
assert 'bash tests/test-apply-oracle-db-workflow.sh' in lint_commands
assert 'ansible-playbook -i inventory/oracle_db.ini playbooks/oracle-db-bootstrap.yml --syntax-check' in lint_commands
PY

echo "PASS: Oracle database apply workflow invariants"
