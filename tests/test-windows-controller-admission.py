import argparse,importlib.util,pathlib,unittest
from unittest.mock import patch
root=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('controller',root/'scripts/windows/managed-render-controller.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
class Admission(unittest.TestCase):
 def test_existing_canonical_gate_refusal_prevents_every_host_or_database_action(self):
  args=argparse.Namespace(build_sha='a'*40,key='/protected/key',review_report='/protected/report',owner_release='receipt')
  with patch.object(m,'verify_release'),patch.object(m,'run',side_effect=RuntimeError('policy refuses')),patch.object(m,'remote') as remote,patch.object(m,'cloud') as cloud:
   with self.assertRaises(RuntimeError):m.main(args)
   remote.assert_not_called();cloud.assert_not_called()
 def test_wrong_build_cannot_reach_ownership_or_review_gate(self):
  args=argparse.Namespace(build_sha='short',key='/protected/key',review_report='/protected/report',owner_release='receipt')
  with patch.object(m,'verify_release') as owner,patch.object(m,'run') as gate:
   with self.assertRaises(RuntimeError):m.main(args)
   owner.assert_not_called();gate.assert_not_called()
if __name__=='__main__':unittest.main()
