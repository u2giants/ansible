import importlib.util,json,pathlib,unittest
from unittest.mock import patch
path=pathlib.Path(__file__).resolve().parents[1]/'scripts/windows/escrow-render-account.py'
spec=importlib.util.spec_from_file_location('escrow',path); module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
class Escrow(unittest.TestCase):
 def test_secret_only_flows_in_memory_and_stdin(self):
  secret='a'*68; calls=[]
  def invoke(args,data=None):
   calls.append((args,data))
   self.assertNotIn(secret,' '.join(args))
   if args[:3]==['op','item','list']:return b'[]'
   if args[0]=='ssh':return secret.encode()
   if args[:3]==['op','item','create']:
    parsed=json.loads(data); self.assertEqual(parsed['fields'][0]['value'],secret);return b'{"id":"opaque"}'
   return json.dumps({'fields':[{'id':'password','value':secret}]}).encode()
  with patch.object(module,'invoke',invoke),patch.object(module.sys,'argv',['escrow','/protected/key']),patch('builtins.print') as output:
   module.main();self.assertNotIn(secret,str(output.call_args))
  self.assertIn('StrictHostKeyChecking=yes',calls[1][0])
 def test_existing_item_refuses_before_remote_decryption(self):
  with patch.object(module,'invoke',return_value=json.dumps([{'title':module.TITLE}]).encode()) as call,patch.object(module.sys,'argv',['escrow','/protected/key']):
   with self.assertRaises(RuntimeError):module.main()
   self.assertEqual(call.call_count,1)
if __name__=='__main__':unittest.main()
