"""Validate actual pinned collection schemas, including nested task options."""
import json, pathlib, subprocess, yaml
root=pathlib.Path(__file__).resolve().parents[1]
tasks=yaml.safe_load((root/'roles/windows_render_agent/tasks/main.yml').read_text())
for task in tasks:
    for module,arguments in task.items():
        if not module.startswith(('ansible.windows.','community.windows.')): continue
        docs=json.loads(subprocess.check_output(['ansible-doc',module,'--json']))[module]['doc']['options']
        assert not set(arguments)-set(docs), (module,set(arguments)-set(docs))
        if module=='community.windows.win_scheduled_task':
            for collection in ('actions','triggers'):
                allowed=docs[collection]['suboptions']
                for item in arguments[collection]:
                    assert not set(item)-set(allowed), (collection,set(item)-set(allowed))
            assert arguments['multiple_instances']==2
            assert arguments['logon_type'] in docs['logon_type']['choices']
            assert arguments['run_level'] in docs['run_level']['choices']
print('Pinned module schemas and nested task options validated')
