$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'EDGE-ALIEN'){throw 'Wrong host'}
$root='C:\ProgramData\PopDAM-managed-controller'
if(-not(Test-Path $root)){New-Item -ItemType Directory -Path $root|Out-Null}
$acl=New-Object Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true,$false)
foreach($identity in 'SYSTEM','BUILTIN\Administrators','BUILTIN\Users'){
 $rights=if($identity -eq 'BUILTIN\Users'){'ReadAndExecute'}else{'FullControl'}
 $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($identity,$rights,'ContainerInherit,ObjectInherit','None','Allow')))
}
Set-Acl -LiteralPath $root -AclObject $acl
New-Item -ItemType Directory -Path "$root\receipts" -Force|Out-Null
$registry='HKLM:\SOFTWARE\OpenSSH'
if(Test-Path "$root\shell-checkpoint.json"){throw 'Existing shell checkpoint needs reconciliation'}
$old=(Get-ItemProperty -Path $registry -ErrorAction SilentlyContinue).DefaultShell
[pscustomobject]@{present=($null -ne $old);value=$old}|ConvertTo-Json|Set-Content "$root\shell-checkpoint.json"
$restore=@'
$ErrorActionPreference='Stop'
if(Test-Path 'C:\ProgramData\PopDAM-host-recovery\accepted.json'){exit 0}
$old=Get-Content 'C:\ProgramData\PopDAM-managed-controller\shell-checkpoint.json' -Raw|ConvertFrom-Json
if($old.present){Set-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -Value $old.value}
else{Remove-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -ErrorAction SilentlyContinue}
'@
$restore|Set-Content "$root\restore-shell.ps1"
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -File "C:\ProgramData\PopDAM-managed-controller\restore-shell.ps1"'
$triggers=@(New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(10);New-ScheduledTaskTrigger -AtStartup)
$settings=New-ScheduledTaskSettingsSet -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew -StartWhenAvailable
Register-ScheduledTask -TaskName 'PopDAM Shell Bootstrap Recovery' -Action $action -Trigger $triggers -Settings $settings -User SYSTEM -RunLevel Highest|Out-Null
New-Item -Path $registry -Force|Out-Null
Set-ItemProperty -Path $registry -Name DefaultShell -Value 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
