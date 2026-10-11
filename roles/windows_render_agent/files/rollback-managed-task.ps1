#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$mutex=New-Object Threading.Mutex($false,'Global\PopDAMManagedRenderRecovery')
$held=$false
try {$held=$mutex.WaitOne(30000)} catch [Threading.AbandonedMutexException] {$held=$true}
if(-not $held){throw 'Recovery lock busy'}
try {
$root = Join-Path $env:ProgramData 'PopDAM-host-recovery'
if (Test-Path (Join-Path $root 'accepted.json')) { exit 0 }
# This recovery applies only to the exact captured interactive task migration.
if (-not (Test-Path (Join-Path $root 'managed-migration.marker'))) { throw 'Not an admitted managed migration checkpoint' }
$task = Get-ScheduledTask -TaskName 'PopDAM Windows Render Agent' -ErrorAction SilentlyContinue
$originalStillRunning=$task -and $task.Principal.LogonType -eq 'Interactive' -and $task.State -eq 'Running'
if($task -and $task.Principal.UserId -match '(^|\\)popdam-render$' -and $task.State -eq 'Running') {
 $nonce=[Guid]::NewGuid().ToString('N')
 $request=[pscustomobject]@{host='EDGE-ALIEN';nonce=$nonce;expires_at=([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()+300000)}
 $request|ConvertTo-Json|Set-Content 'C:\ProgramData\PopDAM-managed-controller\maintenance-request.json'
 $deadline=(Get-Date).AddSeconds(120)
 $idle=$null
 while((Get-Date)-lt $deadline) {
  try{$idle=Get-Content 'C:\ProgramData\PopDAM-managed-controller\receipts\maintenance-idle.json' -Raw|ConvertFrom-Json}catch{$idle=$null}
  if($idle -and $idle.nonce -eq $nonce -and $idle.idle -and $idle.active_jobs -eq 0 -and $idle.in_flight -eq 0){break}
  Start-Sleep -Seconds 1
 }
 if(-not $idle -or $idle.nonce -ne $nonce -or -not $idle.idle -or $idle.active_jobs -ne 0 -or $idle.in_flight -ne 0){throw 'Recovery could not drain; no active job killed; retained checkpoint'}
 $now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
 $currentRequest=Get-Content 'C:\ProgramData\PopDAM-managed-controller\maintenance-request.json' -Raw|ConvertFrom-Json
 $idle=Get-Content 'C:\ProgramData\PopDAM-managed-controller\receipts\maintenance-idle.json' -Raw|ConvertFrom-Json
 if($currentRequest.nonce -ne $nonce -or $currentRequest.expires_at -le $now -or $idle.nonce -ne $nonce -or $idle.host -ne 'EDGE-ALIEN' -or $now-$idle.verified_at -gt 5000 -or $idle.verified_at -gt $now -or -not $idle.idle -or $idle.active_jobs -ne 0 -or $idle.in_flight -ne 0){throw 'Recovery idle receipt changed or expired'}
 $process=Get-CimInstance Win32_Process -Filter "ProcessId=$($idle.process_id)"
 $sid=(Get-LocalUser -Name 'popdam-render').SID.Value
 if(-not $process -or $process.ExecutablePath -ne 'C:\Program Files\PopDAM\WindowsAgent\node.exe' -or (Invoke-CimMethod -InputObject $process -MethodName GetOwnerSid).Sid -ne $sid){throw 'Recovery source identity changed'}
 Stop-ScheduledTask -TaskName $task.TaskName
}
if(-not $originalStillRunning){
 $deadline=(Get-Date).AddSeconds(30)
 $agentPath='C:\Program Files\PopDAM\WindowsAgent\node.exe'
 do {
  $remaining=@(Get-CimInstance Win32_Process -Filter "Name='node.exe'"|Where-Object {$_.ExecutablePath -eq $agentPath})
  if($remaining.Count -eq 0){break}
  Start-Sleep -Milliseconds 500
 }while((Get-Date)-lt $deadline)
 if($remaining.Count -ne 0){throw 'Existing agent process survives; original task not restarted; no process killed'}
}
New-Item -ItemType File -Path (Join-Path $root 'rolled-back.marker') -Force | Out-Null
if($task -and -not $originalStillRunning){Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false}
Remove-Item -LiteralPath 'C:\ProgramData\PopDAM-managed-controller\maintenance-request.json' -ErrorAction SilentlyContinue
if (Get-LocalUser -Name 'popdam-render' -ErrorAction SilentlyContinue) { Disable-LocalUser -Name 'popdam-render' }
foreach ($saved in (Get-Content (Join-Path $root 'acls.json') -Raw | ConvertFrom-Json)) {
    $acl = Get-Acl -LiteralPath $saved.Path
    $acl.SetSecurityDescriptorSddlForm($saved.Sddl)
    Set-Acl -LiteralPath $saved.Path -AclObject $acl
}
if(-not $originalStillRunning) {
$xml=Get-Content (Join-Path $root 'task.xml') -Raw
Register-ScheduledTask -TaskName 'PopDAM Windows Render Agent' -Xml $xml -Force | Out-Null
$service=New-Object -ComObject Schedule.Service
$service.Connect()
$service.GetFolder('\').GetTask('PopDAM Windows Render Agent').SetSecurityDescriptor((Get-Content (Join-Path $root 'task-security.sddl') -Raw),0)
Start-ScheduledTask -TaskName 'PopDAM Windows Render Agent'
}
# Keep installed files, protected password and checkpoint recoverable. Never delete.

} finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
