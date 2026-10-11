#!/usr/bin/env python3
"""Protected stdin/stdout channels only; never print remote payload or op stderr."""
import base64, json, subprocess, sys
TITLE = 'edge-alien-popdam-render (Windows production local account)'
PS = r'''$ErrorActionPreference='Stop'; if($env:COMPUTERNAME -ne 'EDGE-ALIEN'){throw 'Wrong target'}; Add-Type -AssemblyName System.Security; $p='C:\ProgramData\PopDAM-host-recovery\account-password.dpapi'; $b=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($p),$null,[Security.Cryptography.DataProtectionScope]::LocalMachine); [Console]::Out.Write([Text.Encoding]::UTF8.GetString($b)); [Array]::Clear($b,0,$b.Length)'''
def invoke(argv, data=None):
    result = subprocess.run(argv,input=data,capture_output=True)
    if result.returncode: raise RuntimeError('Protected escrow operation failed; recovery retained')
    return result.stdout

def main():
    # A supplied key FILE path contains no secret; strict known-host validation is mandatory.
    if len(sys.argv)!=2: raise RuntimeError('Protected key file required')
    existing=json.loads(invoke(['op','item','list','--vault','vibe_coding','--format','json']))
    if any(x.get('title')==TITLE for x in existing): raise RuntimeError('Existing escrow item needs reviewed reconciliation')
    password=invoke(['ssh','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-i',sys.argv[1],
        'ahazan@100.112.207.98','powershell -NoProfile -EncodedCommand '+base64.b64encode(PS.encode('utf-16le')).decode()]).decode()
    if len(password)<64 or '\n' in password or '\r' in password: raise RuntimeError('Invalid protected credential receipt')
    template={'title':TITLE,'category':'PASSWORD','tags':['popdam','windows','production','service-account'],
        'fields':[{'id':'password','label':'password','type':'CONCEALED','value':password},
          {'id':'notesPlain','label':'notesPlain','type':'STRING','value':'Purpose: unattended PopDAM Windows rendering on EDGE-ALIEN. Local Windows account popdam-render; distinct from NAS account. Consumer: password-backed boot scheduled task. Recovery: protected machine-DPAPI checkpoint retained until independently reviewed installation acceptance. Do not rotate without consumer review.'}]}
    created=json.loads(invoke(['op','item','create','--vault','vibe_coding','--format','json','-'],json.dumps(template).encode()))
    identifier=created['id']
    verified=json.loads(invoke(['op','item','get',identifier,'--format','json','--reveal']))
    matches=[f for f in verified['fields'] if f.get('id')=='password']
    if len(matches)!=1 or matches[0].get('value')!=password: raise RuntimeError('Vault readback mismatch; recovery retained')
    print(json.dumps({'escrow_verified':True,'item_id':identifier,'title':TITLE}))
if __name__=='__main__':
    try: main()
    except Exception: print('Protected escrow failed; installation is incomplete; recovery retained',file=sys.stderr);sys.exit(1)
