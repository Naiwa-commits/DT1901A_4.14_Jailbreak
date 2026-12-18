# Black-box tests for scripts/restore-root.ps1 and restore-root.cmd.
# Works under Windows PowerShell 5.1 and PowerShell 7+.
$ErrorActionPreference = 'Continue'

$Root = Split-Path -Parent $PSScriptRoot
$Script = Join-Path $Root 'scripts\restore-root.ps1'
$Mock = Join-Path $Root 'tests\mock_adb\mock_adb.ps1'
$Launcher = Join-Path $Root 'scripts\restore-root.cmd'
$Tmp = Join-Path $Root '.test-tmp\restore-ps'
if (Test-Path -LiteralPath $Tmp) { Remove-Item -LiteralPath $Tmp -Recurse -Force }
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null

$HostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
$script:Pass = 0
$script:Fail = 0

function Check {
    param([string]$Name, [bool]$Cond)
    if ($Cond) { $script:Pass++ } else { $script:Fail++; Write-Host "FAIL: $Name" }
}

$EnvNames = @('SERIAL', 'ADB', 'DIR', 'MANAGER', 'WAIT_SECONDS', 'CPU_WAIT_SECONDS', 'MOCK_ADB_SCENARIO', 'MOCK_ADB_STATE', 'NOPAUSE')

function Run-Restore {
    param(
        [string]$Name,
        [string]$Scenario,
        [hashtable]$Env = @{},
        [string[]]$ExtraArgs = @(),
        [switch]$NoMockAdb,
        [string]$AdbOverride = ''
    )
    $state = Join-Path $Tmp $Name
    New-Item -ItemType Directory -Force -Path $state | Out-Null
    $saved = @{}
    foreach ($n in $EnvNames) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
    try {
        foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $null) }
        [Environment]::SetEnvironmentVariable('MOCK_ADB_SCENARIO', $Scenario)
        [Environment]::SetEnvironmentVariable('MOCK_ADB_STATE', $state)
        foreach ($k in $Env.Keys) { [Environment]::SetEnvironmentVariable($k, [string]$Env[$k]) }
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script)
        if ($AdbOverride) {
            $argList += @('-Adb', $AdbOverride)
        } elseif (-not $NoMockAdb) {
            $argList += @('-Adb', $Mock)
        }
        $argList += $ExtraArgs
        $out = & $HostExe @argList 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally {
        foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
    }
    $calls = ''
    $cp = Join-Path $state 'calls.log'
    if (Test-Path -LiteralPath $cp) { $calls = Get-Content -LiteralPath $cp -Raw }
    $perf = ''
    $pp = Join-Path $state 'perf_harden'
    if (Test-Path -LiteralPath $pp) { $perf = ((Get-Content -LiteralPath $pp -Raw) -replace "`r?`n", '').Trim() }
    return [pscustomobject]@{ Code = $code; Output = $out; Calls = $calls; Perf = $perf; StateDir = $state }
}

# --- success (auto single device via `adb devices`) ---
$r = Run-Restore -Name 'success' -Scenario 'success'
Check 'success rc=0' ($r.Code -eq 0)
Check 'success output mentions session root ready' ($r.Output -match 'session root ready')
Check 'success sets perf_harden 0' ($r.Calls -match 'setprop security\.perf_harden 0')
Check 'success restores perf_harden 1' ($r.Calls -match 'setprop security\.perf_harden 1')
Check 'success final perf state 1' ($r.Perf -eq '1')

# --- already rooted ---
$r = Run-Restore -Name 'already_rooted' -Scenario 'already_rooted' -ExtraArgs @('-Serial', 'MOCK01')
Check 'already_rooted rc=0' ($r.Code -eq 0)
Check 'already_rooted skips setprop 0' ($r.Calls -notmatch 'setprop security\.perf_harden 0')
Check 'already_rooted output' ($r.Output -match 'already active')

# --- identity gate ---
foreach ($c in @('wrong_model', 'wrong_kernel', 'wrong_fingerprint')) {
    $r = Run-Restore -Name $c -Scenario $c -ExtraArgs @('-Serial', 'MOCK01')
    Check "$c rc!=0" ($r.Code -ne 0)
    Check "$c no setprop" ($r.Calls -notmatch 'setprop security\.perf_harden 0')
    Check "$c no lsprivilege launch" ($r.Calls -notmatch 'lsprivilege')
    Check "$c unsupported message" ($r.Output -match 'unsupported device/build')
}

# --- device selection ---
$r = Run-Restore -Name 'multi_device' -Scenario 'multi_device'
Check 'multi_device rc!=0' ($r.Code -ne 0)
Check 'multi_device message' ($r.Output -match 'exactly one device')
Check 'multi_device no setprop' ($r.Calls -notmatch 'setprop security\.perf_harden')

$r = Run-Restore -Name 'none_device' -Scenario 'none_device'
Check 'none_device rc!=0' ($r.Code -ne 0)
Check 'none_device message' ($r.Output -match 'exactly one device')
Check 'none_device no setprop' ($r.Calls -notmatch 'setprop security\.perf_harden')

# --- CRLF-terminated `adb devices` output ---
$r = Run-Restore -Name 'crlf_devices' -Scenario 'crlf_devices'
Check 'crlf_devices rc=0' ($r.Code -eq 0)
Check 'crlf_devices auto-selected' ($r.Output -match 'auto-selected device MOCK01')

# --- missing staged file ---
$r = Run-Restore -Name 'missing_file' -Scenario 'missing_file' -ExtraArgs @('-Serial', 'MOCK01')
Check 'missing_file rc!=0' ($r.Code -ne 0)
Check 'missing_file hints setup-device' ($r.Output -match 'setup-device')
Check 'missing_file no setprop' ($r.Calls -notmatch 'setprop security\.perf_harden')

# --- timeout restores perf_harden ---
$r = Run-Restore -Name 'timeout' -Scenario 'timeout' -Env @{ WAIT_SECONDS = '2' } -ExtraArgs @('-Serial', 'MOCK01', '-WaitSeconds', '2')
Check 'timeout rc!=0' ($r.Code -ne 0)
Check 'timeout restores perf_harden 1' ($r.Calls -match 'setprop security\.perf_harden 1')
Check 'timeout final perf state 1' ($r.Perf -eq '1')

# --- paranoid did not change ---
$r = Run-Restore -Name 'no_paranoid_change' -Scenario 'no_paranoid_change' -Env @{ WAIT_SECONDS = '2' } -ExtraArgs @('-Serial', 'MOCK01', '-WaitSeconds', '2')
Check 'no_paranoid_change rc!=0' ($r.Code -ne 0)
Check 'no_paranoid_change restores perf_harden 1' ($r.Calls -match 'setprop security\.perf_harden 1')
Check 'no_paranoid_change final perf state 1' ($r.Perf -eq '1')

# --- required CPUs (4/5) not yet in affinity mask after boot ---
$r = Run-Restore -Name 'cpus_late' -Scenario 'cpus_late' -ExtraArgs @('-Serial', 'MOCK01')
Check 'cpus_late rc=0' ($r.Code -eq 0)
Check 'cpus_late output waits' ($r.Output -match 'CPUs 4/5 available')
Check 'cpus_late queries taskset' ($r.Calls -match 'taskset -p')
Check 'cpus_late final perf state 1' ($r.Perf -eq '1')

$r = Run-Restore -Name 'cpus_missing' -Scenario 'cpus_missing' -Env @{ CPU_WAIT_SECONDS = '2' } -ExtraArgs @('-Serial', 'MOCK01', '-CpuWaitSeconds', '2')
Check 'cpus_missing rc!=0' ($r.Code -ne 0)
Check 'cpus_missing message' ($r.Output -match 'not in allowed cpuset')
Check 'cpus_missing no setprop' ($r.Calls -notmatch 'setprop security\.perf_harden')

# --- missing adb ---
$r = Run-Restore -Name 'bad_adb' -Scenario 'success' -NoMockAdb -AdbOverride (Join-Path $Tmp 'no-such-adb\adb.exe')
Check 'bad_adb rc!=0' ($r.Code -ne 0)
Check 'bad_adb message' ($r.Output -match 'adb not found')

# --- cmd launcher ---
$state = Join-Path $Tmp 'cmd_launcher'
New-Item -ItemType Directory -Force -Path $state | Out-Null
$saved = @{}
foreach ($n in $EnvNames) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
    foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $null) }
    [Environment]::SetEnvironmentVariable('MOCK_ADB_SCENARIO', 'success')
    [Environment]::SetEnvironmentVariable('MOCK_ADB_STATE', $state)
    [Environment]::SetEnvironmentVariable('NOPAUSE', '1')
    $out = & $Launcher '-Serial' 'MOCK01' '-Adb' $Mock 2>&1 | Out-String
    $code = $LASTEXITCODE
} finally {
    foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
}
Check 'cmd launcher rc=0' ($code -eq 0)
Check 'cmd launcher output OK' ($out -match '\[restore-root\] OK')

# --- parse check ---
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$null, [ref]$errs)
Check 'parse restore-root.ps1' ($errs.Count -eq 0)

Write-Host "restore-root.ps1 tests: PASS=$script:Pass FAIL=$script:Fail"
if ($script:Fail -ne 0) { exit 1 }
exit 0
