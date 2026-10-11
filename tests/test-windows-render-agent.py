import pathlib,unittest
ROOT=pathlib.Path(__file__).resolve().parents[1]
class ManagedController(unittest.TestCase):
 def test_standalone_and_managed_ownership_are_separate(self):
  role=(ROOT/'roles/windows_render_agent/tasks/main.yml').read_text()
  self.assertIn('windows_render_controller_admitted',role)
  self.assertIn('windows_render_owner_released',role)
  self.assertIn('remote_src: true',role)
  inv=(ROOT/'inventory/windows.ini').read_text()
  self.assertIn('100.112.207.98',inv)
  self.assertNotIn('edge_alien',(ROOT/'inventory/hosts.ini').read_text())
 def test_controller_reuses_authentic_gate_before_mutation_and_invokes_acceptance(self):
  script=(ROOT/'scripts/windows/managed-render-controller.py').read_text()
  self.assertLess(script.index("'ai-task-gates'"),script.index('bootstrap-shell.ps1'))
  self.assertLess(script.index('ansible-playbook'),script.index('acceptance.main('))
  self.assertIn('maintenance-idle.json',script)
  self.assertIn("idle.get('in_flight')==0",script)
  self.assertNotIn('artifact download',script)
 def test_migration_rechecks_idle_and_backup_precedes_stop(self):
  script=(ROOT/'roles/windows_render_agent/files/setup-managed-task.ps1').read_text()
  self.assertLess(script.index('task-security.sddl'),script.index('Stop-ScheduledTask'))
  self.assertLess(script.index('$idle.in_flight -ne 0'),script.index('Stop-ScheduledTask'))
  self.assertIn('GetOwnerSid',script)
  self.assertIn('New-ScheduledTaskTrigger -AtStartup',script)
  self.assertIn('-RunLevel Limited',script)
  rollback=(ROOT/'roles/windows_render_agent/files/rollback-managed-task.ps1').read_text()
  self.assertLess(rollback.index('Recovery could not drain'),rollback.index('Stop-ScheduledTask'))
  self.assertIn('$originalStillRunning',rollback)
  self.assertIn('task-security.sddl',rollback)
 def test_nas_probe_writes_only_primary_mac_own_nonce_file(self):
  script=(ROOT/'scripts/windows/verify-render-startup.ps1').read_text()
  self.assertIn("$share -ne 'mac'",script)
  self.assertIn("@('edgesynology1','192.168.3.100')",script)
  self.assertIn('.popdam-startup-probe-NONCE',script)
  self.assertIn('LastWriteTimeUtc=$stamp',script)
if __name__=='__main__':unittest.main()
