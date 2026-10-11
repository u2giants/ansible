import datetime,importlib.util,pathlib,unittest
root=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('acceptance',root/'scripts/windows/accept-render-startup.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
class Acceptance(unittest.TestCase):
 def test_heartbeat_must_match_exact_identity_build_and_be_after_proof(self):
  now=datetime.datetime.now(datetime.timezone.utc);after=now-datetime.timedelta(seconds=30)
  row={'id':'agent','version_info':{'build_sha':'a'*40},'last_heartbeat':now.isoformat()}
  self.assertTrue(m.valid_heartbeat(row,'agent','a'*40,after,now))
  self.assertFalse(m.valid_heartbeat(row,'other','a'*40,after,now))
  self.assertFalse(m.valid_heartbeat(row,'agent','b'*40,after,now))
  row['last_heartbeat']=(after-datetime.timedelta(seconds=1)).isoformat()
  self.assertFalse(m.valid_heartbeat(row,'agent','a'*40,after,now))
  row['last_heartbeat']=(now+datetime.timedelta(seconds=1)).isoformat()
  self.assertFalse(m.valid_heartbeat(row,'agent','a'*40,after,now))
 def test_acceptance_is_after_verified_escrow_and_authenticated_cloud_receipt(self):
  script=(root/'scripts/windows/accept-render-startup.py').read_text()
  self.assertLess(script.index('escrow.main()'),script.index('verify-render-startup.ps1'))
  self.assertLess(script.index('if not heartbeat:'),script.index('accepted.json'))
  self.assertIn("'Authorization':'Bearer '+token",script)
  self.assertNotIn('select=id,last_heartbeat,metadata',script)
  self.assertIn('rolled-back.marker',script)
if __name__=='__main__':unittest.main()
