#!/usr/bin/env python3
"""Collect genuine service-account + authenticated cloud receipts before disarming recovery."""
import base64,contextlib,datetime,importlib.util,io,json,os,pathlib,re,secrets,subprocess,sys,time,urllib.request
ROOT=pathlib.Path(__file__).resolve().parent
TARGET='https://qsllyeztdwjgirsysgai.supabase.co'
def remote(key,source):
 result=subprocess.run(['ssh','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-i',key,'ahazan@100.112.207.98',
  'powershell -NoProfile -NonInteractive -Command -'],input=source.encode(),capture_output=True)
 if result.returncode:raise RuntimeError('Protected host verification failed')
 return result.stdout.decode().strip()
def valid_heartbeat(row,agent,build,after,now):
 if row.get('id')!=agent:return False
 if (row.get('version_info') or {}).get('build_sha')!=build:return False
 try:stamp=datetime.datetime.fromisoformat(row['last_heartbeat'].replace('Z','+00:00'))
 except (KeyError,ValueError,TypeError):return False
 return after <= stamp <= now and (now-stamp).total_seconds()<=60

def main(key,build):
 if not re.fullmatch('[a-f0-9]{40}',build):raise RuntimeError('Exact full build SHA required')
 if os.environ.get('SUPABASE_URL')!=TARGET:raise RuntimeError('Wrong production database target')
 token=os.environ['SUPABASE_SERVICE_ROLE_KEY']
 spec=importlib.util.spec_from_file_location('escrow',ROOT/'escrow-render-account.py');escrow=importlib.util.module_from_spec(spec);spec.loader.exec_module(escrow)
 captured=io.StringIO()
 with contextlib.redirect_stdout(captured),contextlib.redirect_stderr(io.StringIO()):
  saved=sys.argv;sys.argv=['escrow',key]
  try:escrow.main()
  finally:sys.argv=saved
 vault=json.loads(captured.getvalue())
 if vault.get('escrow_verified') is not True:raise RuntimeError('Missing verified vault readback')
 nonce=secrets.token_hex(16)
 source=(ROOT/'verify-render-startup.ps1').read_text()
 receipt=json.loads(remote(key,'& {\n'+source+'\n} -Nonce '+nonce+'\n'))
 for field in ('account_enabled','account_nonadmin','batch_logon_proven','task_run_proven','nas_read_proven','nas_write_timestamp_proven'):
  if receipt.get(field) is not True:raise RuntimeError('Missing account/runtime proof')
 if receipt.get('nonce')!=nonce or receipt.get('host')!='EDGE-ALIEN':raise RuntimeError('Receipt target mismatch')
 agent=receipt['agent_id']
 if not re.fullmatch('[a-fA-F0-9-]{36}',agent):raise RuntimeError('Invalid exact agent identity')
 after=datetime.datetime.fromisoformat(receipt['verified_at'])
 deadline=time.monotonic()+120
 heartbeat=None
 while time.monotonic()<deadline:
  req=urllib.request.Request(TARGET+'/rest/v1/agent_registrations?id=eq.'+agent+'&select=id,last_heartbeat,version_info:metadata-%3Eversion_info',headers={'apikey':token,'Authorization':'Bearer '+token})
  with urllib.request.urlopen(req,timeout=15) as response:rows=json.load(response)
  now=datetime.datetime.now(datetime.timezone.utc)
  if len(rows)==1 and valid_heartbeat(rows[0],agent,build,after,now):heartbeat=rows[0]['last_heartbeat'];break
  time.sleep(5)
 if not heartbeat:raise RuntimeError('Fresh exact-build heartbeat not observed')
 accepted={'schema_version':1,'host':'EDGE-ALIEN','nonce':nonce,'agent_id':agent,'build_sha':build,'heartbeat':heartbeat,'vault_item_id':vault['item_id'],'process_id':receipt['process_id']}
 encoded=base64.b64encode(json.dumps(accepted).encode()).decode()
 commit="$ErrorActionPreference='Stop'; $mutex=New-Object Threading.Mutex($false,'Global\\PopDAMManagedRenderRecovery'); $held=$false; try {$held=$mutex.WaitOne(30000)} catch [Threading.AbandonedMutexException] {$held=$true}; if(-not $held){throw 'Recovery lock busy'}; try { $r='C:\\ProgramData\\PopDAM-host-recovery'; if(Test-Path \"$r\\rolled-back.marker\"){throw 'Recovery already ran'}; $task=Get-ScheduledTask -TaskName 'PopDAM Windows Render Agent'; if($task.State -ne 'Running'){throw 'Task stopped'}; $u=Get-LocalUser -Name 'popdam-render'; if(-not $u.Enabled){throw 'Account disabled'}; $p=Get-CimInstance Win32_Process -Filter 'ProcessId="+str(receipt['process_id'])+"'; if(-not $p -or (Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid).Sid -ne $u.SID.Value){throw 'Process changed'}; [IO.File]::WriteAllBytes(\"$r\\accepted.new\",[Convert]::FromBase64String('"+encoded+"')); Move-Item \"$r\\accepted.new\" \"$r\\accepted.json\"; 'Startup recovery disarmed after verified escrow and authenticated heartbeat' } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }\n"
 remote(key,commit)
 print(json.dumps({'startup_verified':True,'host':'EDGE-ALIEN','build_sha':build,'vault_item_id':vault['item_id'],'ordinary_render_acceptance_pending':True}))
if __name__=='__main__':
 try:
  if len(sys.argv)!=3:raise RuntimeError('Protected key path and exact build SHA required')
  main(sys.argv[1],sys.argv[2])
 except Exception:print('Startup verification failed; installation incomplete; recovery retained',file=sys.stderr);sys.exit(1)
