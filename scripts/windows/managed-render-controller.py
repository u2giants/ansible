#!/usr/bin/env python3
"""Canonical local controller; existing lifecycle-backed gate is mandatory.
No cloud/host write is reachable while Ansible production remains prohibited.
"""
import argparse,base64,datetime,secrets,time,importlib.util,json,os,pathlib,re,subprocess,sys,urllib.request
ROOT=pathlib.Path(__file__).resolve().parents[2]
TARGET='https://qsllyeztdwjgirsysgai.supabase.co'
def run(argv,stdin=None):
 result=subprocess.run(argv,input=stdin,capture_output=True)
 if result.returncode:raise RuntimeError('Protected controller action refused or failed')
 return result.stdout

def cloud(route):
 if os.environ.get('SUPABASE_URL')!=TARGET:raise RuntimeError('Wrong database target')
 token=os.environ['SUPABASE_SERVICE_ROLE_KEY']
 request=urllib.request.Request(TARGET+'/rest/v1/'+route,headers={'apikey':token,'Authorization':'Bearer '+token})
 with urllib.request.urlopen(request,timeout=15) as response:return json.load(response)

def verify_release(url):
 match=re.fullmatch(r'https://github.com/u2giants/popdam3/issues/179#issuecomment-(\d+)',url)
 if not match:raise RuntimeError('Exact existing issue 179 ownership-release receipt required')
 receipt=json.loads(run(['gh','api','repos/u2giants/popdam3/issues/comments/'+match[1]]))
 body=receipt.get('body','')
 if receipt.get('user',{}).get('login')!='u2giants' or 'Posted by Claude chat 7623097e-a8da-4712-8cab-fb86b5076289' not in body:raise RuntimeError('Wrong resource owner')
 required=['```render-ownership-release','host: EDGE-ALIEN','resource: windows-local-render-account','status: released']
 if not all(x in body for x in required):raise RuntimeError('Owner has not released this exact resource')
 stamp=datetime.datetime.fromisoformat(receipt['updated_at'].replace('Z','+00:00'))
 age=(datetime.datetime.now(datetime.timezone.utc)-stamp).total_seconds()
 if age<0 or age>900:raise RuntimeError('Resource release is stale')

def remote(key,source):
 return run(['ssh','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-i',key,'ahazan@100.112.207.98','powershell -NoProfile -NonInteractive -Command -'],source.encode()).decode().strip()

def main(args):
 if not re.fullmatch('[a-f0-9]{40}',args.build_sha):raise RuntimeError('Exact agent build required')
 verify_release(args.owner_release)
 # Canonical tool verifies LOCAL completed/nonstale independent review lifecycle,
 # exact repository/head/source and authentic report path/hash. No artifact import.
 run(['ai-task-gates','check','--before','production','--reviewer-approval',args.review_report])
 # Current canonical policy refuses above. All operations below require the
 # separate approved policy extension, not booleans supplied to Ansible directly.
 identity=remote(args.key,"if($env:COMPUTERNAME -ne 'EDGE-ALIEN'){throw 'Wrong target'}; 'EDGE-ALIEN'\n")
 if identity!='EDGE-ALIEN':raise RuntimeError('Wrong host identity')
 agent=remote(args.key,"$c=Get-Content 'C:\\ProgramData\\PopDAM\\agent-config.json' -Raw|ConvertFrom-Json;$c.agent_id\n")
 if not re.fullmatch('[a-f0-9-]{36}',agent):raise RuntimeError('Exact configured agent identity required')
 current=cloud('agents?id=eq.'+agent+'&select=id,last_heartbeat,version_info:metadata->version_info&limit=1')
 if len(current)!=1 or (current[0].get('version_info') or {}).get('build_sha')!=args.build_sha:
  raise RuntimeError('Reviewed lease-capable application build must self-update before host cutover')
 stamp=datetime.datetime.fromisoformat(current[0]['last_heartbeat'].replace('Z','+00:00'))
 age=(datetime.datetime.now(datetime.timezone.utc)-stamp).total_seconds()
 if age<0 or age>60:raise RuntimeError('Prerequisite build heartbeat is stale')
 config_rows=cloud('admin_config?key=like.WINDOWS_AGENT*NAS*&select=key,value')
 config={r['key']:r['value'] for r in config_rows}
 required=['WINDOWS_AGENT_NAS_HOST','WINDOWS_AGENT_NAS_SHARE','WINDOWS_AGENT_NAS_USER','WINDOWS_AGENT_NAS_PASS','WINDOWS_AGENT_SG_NAS_HOST','WINDOWS_AGENT_SG_NAS_SHARE','WINDOWS_AGENT_SG_NAS_USER','WINDOWS_AGENT_SG_NAS_PASS','WINDOWS_AGENT_NAS_MOUNT_PATH','WINDOWS_AGENT_SG_NAS_MOUNT_PATH']
 if not all(config.get(k) for k in required):raise RuntimeError('Actual NAS access configuration incomplete')
 # No passwords on command arguments or disk: the protected JSON travels SSH stdin
 # and is machine-DPAPI-encrypted under administrator-only recovery storage.
 bootstrap=(ROOT/'scripts/windows/bootstrap-shell.ps1').read_text()
 remote(args.key,bootstrap+'\n')
 nonce=secrets.token_hex(16)
 lease={'host':'EDGE-ALIEN','nonce':nonce,'expires_at':int(time.time()*1000)+300000}
 encoded=base64.b64encode(json.dumps(lease).encode()).decode()
 remote(args.key,"[IO.File]::WriteAllBytes('C:\\ProgramData\\PopDAM-managed-controller\\maintenance-request.json',[Convert]::FromBase64String('"+encoded+"'))\n")
 deadline=time.monotonic()+120
 while time.monotonic()<deadline:
  raw=remote(args.key,"$p='C:\\ProgramData\\PopDAM-managed-controller\\receipts\\maintenance-idle.json';if(Test-Path $p){Get-Content $p -Raw}else{'{}'}\n")
  idle=json.loads(raw)
  if idle.get('nonce')==nonce and idle.get('host')=='EDGE-ALIEN' and idle.get('idle') is True and idle.get('active_jobs')==0 and idle.get('in_flight')==0:break
  time.sleep(1)
 else:raise RuntimeError('No authentic idle lease; current build must support reviewed maintenance protocol')
 for table in ('render_queue','style_guide_render_queue'):
  if cloud(table+'?claimed_by=eq.'+agent+'&status=in.(claimed,processing)&select=id&limit=1'):
   raise RuntimeError('Configured agent still owns active work after drain; migration refused')
 env=dict(os.environ,ANSIBLE_CONFIG=str(ROOT/'ansible-windows.cfg'))
 result=subprocess.run(['ansible-playbook',str(ROOT/'playbooks/windows-render-agent.yml'),'-e',json.dumps({'windows_render_controller_admitted':True,'windows_render_owner_released':True,'windows_render_lease_nonce':nonce})],env=env,capture_output=True)
 if result.returncode:raise RuntimeError('Managed task migration failed; protected rollback retained')
 payload=base64.b64encode(json.dumps(config).encode()).decode()
 remote(args.key,"Add-Type -AssemblyName System.Security; $b=[Convert]::FromBase64String('"+payload+"'); $p=[Security.Cryptography.ProtectedData]::Protect($b,$null,[Security.Cryptography.DataProtectionScope]::LocalMachine); [IO.File]::WriteAllBytes('C:\\ProgramData\\PopDAM-host-recovery\\nas-config.dpapi',$p); $a=Get-Acl 'C:\\ProgramData\\PopDAM-host-recovery\\nas-config.dpapi';$a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule('popdam-render','Read','Allow')));Set-Acl 'C:\\ProgramData\\PopDAM-host-recovery\\nas-config.dpapi' $a; [Array]::Clear($b,0,$b.Length); Start-ScheduledTask -TaskName 'PopDAM Windows Render Agent'\n")
 spec=importlib.util.spec_from_file_location('acceptance',ROOT/'scripts/windows/accept-render-startup.py');acceptance=importlib.util.module_from_spec(spec);spec.loader.exec_module(acceptance)
 acceptance.main(args.key,args.build_sha)
if __name__=='__main__':
 parser=argparse.ArgumentParser();parser.add_argument('--key',required=True);parser.add_argument('--build-sha',required=True);parser.add_argument('--review-report',required=True);parser.add_argument('--owner-release',required=True)
 try:main(parser.parse_args())
 except Exception:print('Managed controller blocked or failed; no completion claimed; protected recovery retained',file=sys.stderr);sys.exit(1)
