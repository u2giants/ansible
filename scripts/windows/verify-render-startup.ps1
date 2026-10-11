#Requires -RunAsAdministrator
param([Parameter(Mandatory)][string]$Nonce)
$ErrorActionPreference='Stop'
if ($env:COMPUTERNAME -ne 'EDGE-ALIEN' -or $Nonce -notmatch '^[a-f0-9]{32}$') { throw 'Invalid verification target' }
$root='C:\ProgramData\PopDAM-host-recovery'
if(Test-Path "$root\rolled-back.marker"){throw 'Recovery already ran'}
$user=Get-LocalUser -Name 'popdam-render'
if(-not $user.Enabled){throw 'Account disabled'}
if(Get-LocalGroupMember -SID 'S-1-5-32-544'|Where-Object {$_.SID -eq $user.SID}){throw 'Render account is administrative'}
$probe=Join-Path $root ('probe-'+$Nonce)
New-Item -ItemType Directory -Path $probe|Out-Null
$acl=Get-Acl -LiteralPath $probe
$acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($user.SID,'Modify','ContainerInherit,ObjectInherit','None','Allow')))
Set-Acl -LiteralPath $probe -AclObject $acl
$probeScript=@'
$ErrorActionPreference='Stop'
$who=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
Add-Type -AssemblyName System.Security
$b=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes('C:\ProgramData\PopDAM-host-recovery\nas-config.dpapi'),$null,[Security.Cryptography.DataProtectionScope]::LocalMachine)
$cfg=[Text.Encoding]::UTF8.GetString($b)|ConvertFrom-Json
[Array]::Clear($b,0,$b.Length)
foreach($prefix in 'WINDOWS_AGENT','WINDOWS_AGENT_SG') {
 $hostName=$cfg.("${prefix}_NAS_HOST");$share=$cfg.("${prefix}_NAS_SHARE")
 $mount=$cfg.("${prefix}_NAS_MOUNT_PATH")
 if($mount -notmatch '^[A-Za-z]:\\?$'){throw 'Unsupported reviewed mount path'}
 $unc='\\'+$hostName+'\'+$share
 $existing=Get-SmbMapping -LocalPath $mount.TrimEnd('\') -ErrorAction SilentlyContinue
 if($existing -and $existing.RemotePath -ne $unc){throw 'Mapping collision; no disconnect performed'}
 if(-not $existing){New-SmbMapping -LocalPath $mount.TrimEnd('\') -RemotePath $unc -UserName $cfg.("${prefix}_NAS_USER") -Password $cfg.("${prefix}_NAS_PASS") -Persistent $false -ErrorAction Stop|Out-Null}
 if(-not(Test-Path -LiteralPath ($mount.TrimEnd('\')+'\'))){throw 'NAS read proof failed'}
 if($prefix -eq 'WINDOWS_AGENT'){
  if($hostName -eq 'edgesynology1' -and -not(Resolve-DnsName -Name $hostName -Type A -ErrorAction Stop|Where-Object {$_.IPAddress -eq '192.168.3.100'})){throw 'Write host does not resolve to primary NAS'}
  if($share -ne 'mac' -or $hostName -notin @('edgesynology1','192.168.3.100')){throw 'Write proof requires reviewed primary mac share target'}
  $test=Join-Path ($mount.TrimEnd('\')+'\') '.popdam-startup-probe-NONCE'
  try{
   [IO.File]::WriteAllBytes($test,[byte[]]@(1))
   $stamp=(Get-Item -LiteralPath $test).LastWriteTimeUtc
   (Get-Item -LiteralPath $test).LastWriteTimeUtc=$stamp.AddSeconds(-1)
   (Get-Item -LiteralPath $test).LastWriteTimeUtc=$stamp
   if((Get-Item -LiteralPath $test).LastWriteTimeUtc -ne $stamp){throw 'Timestamp restore proof failed'}
  }finally{if(Test-Path -LiteralPath $test){Remove-Item -LiteralPath $test -Force}}
 }
}
$cfg=$null
& schtasks.exe /Run /TN 'PopDAM Windows Render Agent' >$null 2>&1
if($LASTEXITCODE -ne 0){exit 7}
[pscustomobject]@{sid=$who;task_run_exit=0;nas_read_proven=$true;nas_write_timestamp_proven=$true;nonce='NONCE'}|ConvertTo-Json|Set-Content 'PROBE\receipt.json'
'@
$probeScript.Replace('NONCE',$Nonce).Replace('PROBE',$probe)|Set-Content "$probe\probe.ps1"
Add-Type -AssemblyName System.Security
$bytes=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes("$root\account-password.dpapi"),$null,[Security.Cryptography.DataProtectionScope]::LocalMachine)
$password=[Text.Encoding]::UTF8.GetString($bytes)
[Array]::Clear($bytes,0,$bytes.Length)
$name='PopDAM Verify '+$Nonce
try {
 $action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -File "'+$probe+'\probe.ps1"')
 Register-ScheduledTask -TaskName $name -Action $action -User 'popdam-render' -Password $password -RunLevel Limited|Out-Null
 $password=$null
 Start-ScheduledTask -TaskName $name
 $deadline=(Get-Date).AddSeconds(90)
 while(-not(Test-Path "$probe\receipt.json") -and (Get-Date)-lt $deadline){Start-Sleep -Milliseconds 500}
 if(-not(Test-Path "$probe\receipt.json")){throw 'Service-account task permission proof missing'}
 $receipt=Get-Content "$probe\receipt.json" -Raw|ConvertFrom-Json
 if($receipt.nonce -ne $Nonce -or $receipt.sid -ne $user.SID.Value -or $receipt.task_run_exit -ne 0 -or -not $receipt.nas_read_proven -or -not $receipt.nas_write_timestamp_proven){throw 'Invalid service-account task receipt'}
 $task=Get-ScheduledTask -TaskName 'PopDAM Windows Render Agent'
 if($task.State -ne 'Running' -or $task.Principal.LogonType -ne 'Password' -or $task.Principal.RunLevel -ne 'Limited'){throw 'Agent task is not running under supported principal'}
 $path='C:\Program Files\PopDAM\WindowsAgent\node.exe'
 $processes=@(Get-CimInstance Win32_Process -Filter "Name='node.exe'"|Where-Object {$_.ExecutablePath -eq $path})
 if($processes.Count -ne 1){throw 'Agent process count is not one'}
 $process=$processes[0]
 if((Invoke-CimMethod -InputObject $process -MethodName GetOwnerSid).Sid -ne $user.SID.Value){throw 'Wrong process principal'}
 Start-Sleep -Seconds 5
 if(-not(Get-CimInstance Win32_Process -Filter "ProcessId=$($process.ProcessId)")){throw 'Process unstable'}
 $config=Get-Content 'C:\ProgramData\PopDAM\agent-config.json' -Raw|ConvertFrom-Json
 [pscustomobject]@{host='EDGE-ALIEN';nonce=$Nonce;agent_id=$config.agent_id;account_enabled=$true;account_nonadmin=$true;batch_logon_proven=$true;task_run_proven=$true;nas_read_proven=$true;nas_write_timestamp_proven=$true;process_sid=$user.SID.Value;process_id=$process.ProcessId;verified_at=(Get-Date).ToUniversalTime().ToString('o')}|ConvertTo-Json -Compress
} finally {
 $password=$null
 Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
}
