import pathlib, unittest
ROOT = pathlib.Path(__file__).resolve().parents[1]
class WindowsStartupContract(unittest.TestCase):
    def test_transport_is_isolated(self):
        cfg = (ROOT/'ansible-windows.cfg').read_text()
        self.assertIn('host_key_checking = True', cfg)
        inv = (ROOT/'inventory/windows.ini').read_text()
        self.assertIn('100.112.207.98', inv)
        self.assertIn('ansible_become=false', inv)
        self.assertNotIn('edge_alien', (ROOT/'inventory/hosts.ini').read_text())
    def test_cutover_fails_closed_before_mutation(self):
        tasks = (ROOT/'roles/windows_render_agent/tasks/main.yml').read_text()
        self.assertLess(tasks.index('windows_render_recovery_verified'), tasks.index('win_user:'))
        self.assertLess(tasks.index('Active render task; cutover refused'), tasks.index('win_user:'))
        self.assertLess(tasks.index('Export-ScheduledTask'), tasks.index('win_user:'))
        self.assertIn('logon_type: password', tasks)
        self.assertIn('run_level: limited', tasks)
        self.assertIn('type: boot', tasks)
        self.assertIn('multiple_instances: 2', tasks)
        self.assertIn('restart_interval: PT1M', tasks)
        self.assertIn('update_password: on_create', tasks)
        self.assertNotIn('win_reboot', tasks)
    def test_no_live_apply_or_secret_fetch_before_recovery_review(self):
        workflow = (ROOT/'.github/workflows/windows-render-agent.yml').read_text()
        self.assertIn('--syntax-check', workflow)
        self.assertNotIn('load-secrets-action', workflow)
        self.assertNotIn('ci-deploy-ssh', workflow)
        self.assertIn('reviewed_sha', workflow)
if __name__ == '__main__': unittest.main()
