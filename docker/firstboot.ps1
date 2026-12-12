# PteroConfig - runs at every Windows startup as SYSTEM (scheduled task).
# Reads config.txt from the CD labelled PTEROCFG (made by the egg from the panel
# variables) and applies the Windows user name / password, keeps RDP enabled and
# grows C: to fill the virtual disk. Works on Windows Server 2012 R2 and newer.
$ErrorActionPreference = 'Continue'
$dir = 'C:\ptero'
$log = Join-Path $dir 'firstboot.log'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
function L($m) { Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format s), $m) }

# --- keep Remote Desktop on ---
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
try { Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752' -ErrorAction Stop } catch { L "firewall: $_" }

# --- grow C: if the virtual disk was enlarged ---
try {
  $max = (Get-PartitionSupportedSize -DriveLetter C).SizeMax
  $cur = (Get-Partition -DriveLetter C).Size
  if ($max -gt ($cur + 100MB)) { Resize-Partition -DriveLetter C -Size $max; L "C: resized to $max" }
} catch { L "resize: $_" }

# --- find the config CD (it can take a moment to appear at boot) ---
$cfg = $null
for ($i = 0; $i -lt 30 -and -not $cfg; $i++) {
  $cd = Get-WmiObject Win32_LogicalDisk -Filter 'DriveType=5' | Where-Object { $_.VolumeName -eq 'PTEROCFG' } | Select-Object -First 1
  if ($cd -and (Test-Path ($cd.DeviceID + '\config.txt'))) { $cfg = $cd.DeviceID + '\config.txt' } else { Start-Sleep 2 }
}
if (-not $cfg) { L 'no config CD'; exit 0 }

$raw = Get-Content -Path $cfg -Raw
$hash = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash([Text.Encoding]::UTF8.GetBytes($raw)))
$hashFile = Join-Path $dir 'applied.hash'
if ((Test-Path $hashFile) -and ((Get-Content $hashFile -Raw).Trim() -eq $hash)) { L 'config unchanged'; exit 0 }

$kv = @{}
foreach ($line in ($raw -split "`r?`n")) { if ($line -match '^([A-Z0-9_]+)=(.*)$') { $kv[$matches[1]] = $matches[2] } }
$user = $kv['USERNAME']
$pass = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($kv['PASSWORD_B64']))
if (-not $user -or -not $pass) { L 'config incomplete'; exit 0 }

$computer = [ADSI]("WinNT://" + $env:COMPUTERNAME + ",computer")
function Get-LocalUser2($name) { $computer.Children | Where-Object { $_.SchemaClassName -eq 'User' -and $_.Name -eq $name } | Select-Object -First 1 }

try {
  $u = Get-LocalUser2 $user
  if (-not $u) { $u = $computer.Create('User', $user); $u.SetPassword($pass); $u.SetInfo(); L "user $user created" }
  else { $u.SetPassword($pass); $u.SetInfo(); L "user $user password set" }
  $u.UserFlags.Value = ($u.UserFlags.Value -bor 0x10000) -band (-bnot 0x2)   # password never expires, enabled
  $u.SetInfo()
} catch { L "user: $_" }

# Administrators and Remote Desktop Users, by well-known SID (language independent)
foreach ($sid in 'S-1-5-32-544', 'S-1-5-32-555') {
  try {
    $g = (New-Object Security.Principal.SecurityIdentifier($sid)).Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
    ([ADSI]("WinNT://" + $env:COMPUTERNAME + "/" + $g + ",group")).Add("WinNT://" + $env:COMPUTERNAME + "/" + $user + ",user")
  } catch { }
}

# Built-in Administrator (RID 500) gets the same password (used on Server editions)
try {
  $adm = Get-WmiObject Win32_UserAccount -Filter 'LocalAccount=True' | Where-Object { $_.SID -like '*-500' } | Select-Object -First 1
  if ($adm -and $adm.Name -ne $user) { ([ADSI]("WinNT://" + $env:COMPUTERNAME + "/" + $adm.Name + ",user")).SetPassword($pass); L 'Administrator password set' }
} catch { L "admin: $_" }

# Remove the temporary account used when the prebuilt image was made
if ($user -ne 'ptero-build' -and (Get-LocalUser2 'ptero-build')) {
  try { $computer.Delete('User', 'ptero-build'); L 'ptero-build removed' } catch { L "remove build user: $_" }
}
$wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Set-ItemProperty $wl -Name AutoAdminLogon -Value '0' -ErrorAction SilentlyContinue
Remove-ItemProperty $wl -Name DefaultPassword -ErrorAction SilentlyContinue

Set-Content -Path $hashFile -Value $hash
L 'config applied'
