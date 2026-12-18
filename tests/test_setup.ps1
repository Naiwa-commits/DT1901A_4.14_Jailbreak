# Black-box tests for scripts/setup-device.ps1 and setup-device.cmd.
# Works under Windows PowerShell 5.1 and PowerShell 7+.
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$Root = Split-Path -Parent $PSScriptRoot
$Script = Join-Path $Root 'scripts\setup-device.ps1'
$Mock = Join-Path $Root 'tests\mock_adb\mock_adb.ps1'
$Launcher = Join-Path $Root 'scripts\setup-device.cmd'
$Tmp = Join-Path $Root '.test-tmp\setup-ps'
if (Test-Path -LiteralPath $Tmp) { Remove-Item -LiteralPath $Tmp -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $Tmp 'fixtures') | Out-Null

function New-FixtureApk {
    param([string]$Path, [string]$Missing = '')
    $entries = @(
        'lib/arm64-v8a/libmagisk.so', 'lib/arm64-v8a/libbusybox.so',
        'lib/arm64-v8a/libmagiskboot.so', 'lib/arm64-v8a/libmagiskinit.so',
        'lib/arm64-v8a/libmagiskpolicy.so',
        'assets/util_functions.sh', 'assets/boot_patch.sh', 'assets/addon.d.sh'
    )
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $zip = [System.IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        foreach ($e in $entries) {
            if ($e -eq $Missing) { continue }
            $entry = $zip.CreateEntry($e)
            $s = $entry.Open()
            try {
                $bytes = [Text.Encoding]::ASCII.GetBytes("#!/bin/sh`necho mock $e`n")
                $s.Write($bytes, 0, $bytes.Length)
            } finally { $s.Dispose() }
        }
    } finally { $zip.Dispose() }
}

$Fixture = Join-Path $Tmp 'fixtures\Magisk v31.1.apk'
$FixtureMissing = Join-Path $Tmp 'fixtures\Magisk-missing.apk'
New-FixtureApk -Path $Fixture
New-FixtureApk -Path $FixtureMissing -Missing 'lib/arm64-v8a/libmagisk.so'

$HostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
$script:Pass = 0
$script:Fail = 0

function Check {
    param([string]$Name, [bool]$Cond)
    if ($Cond) { $script:Pass++ } else { $script:Fail++; Write-Host "FAIL: $Name" }
}

$EnvNames = @('SERIAL', 'ADB', 'DIR', 'MANAGER', 'MAGISK_APK', 'MOCK_ADB_SCENARIO', 'MOCK_ADB_STATE', 'MOCK_ADB_PULL_FIXTURE', 'NOPAUSE', 'TMP', 'TEMP')

function Run-Setup {
    param(
        [string]$Name,
        [string]$Scenario,
        [hashtable]$Env = @{},
        [string[]]$ExtraArgs = @()
    )
    $state = Join-Path $Tmp $Name
    $tmpdir = Join-Path $state 'tmpdir'
    New-Item -ItemType Directory -Force -Path $tmpdir | Out-Null
    $saved = @{}
    foreach ($n in $EnvNames) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
    try {
        foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $null) }
        [Environment]::SetEnvironmentVariable('MOCK_ADB_SCENARIO', $Scenario)
        [Environment]::SetEnvironmentVariable('MOCK_ADB_STATE', $state)
        [Environment]::SetEnvironmentVariable('MOCK_ADB_PULL_FIXTURE', $Fixture)
        [Environment]::SetEnvironmentVariable('TMP', $tmpdir)
        [Environment]::SetEnvironmentVariable('TEMP', $tmpdir)
        foreach ($k in $Env.Keys) { [Environment]::SetEnvironmentVariable($k, [string]$Env[$k]) }
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script, '-Adb', $Mock)
        $argList += $ExtraArgs
        $out = & $HostExe @argList 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally {
        foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
    }
    $calls = ''
    $cp = Join-Path $state 'calls.log'
    if (Test-Path -LiteralPath $cp) { $calls = Get-Content -LiteralPath $cp -Raw }
    $leftover = @()
    if (Test-Path -LiteralPath $tmpdir) { $leftover = @(Get-ChildItem -LiteralPath $tmpdir -Force) }
    return [pscustomobject]@{ Code = $code; Output = $out; Calls = $calls; Leftover = $leftover.Count }
}

function Has-Push {
    param($Result, [string]$RemoteRelative)
    $pattern = 'push .+ /data/local/tmp/lspriv-delta/' + [regex]::Escape($RemoteRelative) + '(\r?\n|$)'
    return ($Result.Calls -match $pattern)
}

function No-Push {
    param($Result)
    return ($Result.Calls -notmatch ' push ')
}

# --- success via pulled APK, auto single device ---
$r = Run-Setup -Name 'setup_success' -Scenario 'success'
Check 'setup_success rc=0' ($r.Code -eq 0)
Check 'setup_success output staged' ($r.Output -match 'staged payload')
Check 'setup_success pulled apk' ($r.Calls -match ' pull ')
foreach ($rel in @('lsprivilege', 'profile.bin', 'session.sh', 'magisk/magisk',
        'magisk/libs/libmagisk.so', 'magisk/libs/libbusybox.so', 'magisk/libs/libmagiskboot.so',
        'magisk/libs/libmagiskinit.so', 'magisk/libs/libmagiskpolicy.so',
        'magisk/assets/util_functions.sh', 'magisk/assets/boot_patch.sh', 'magisk/assets/addon.d.sh')) {
    Check "setup_success pushed $rel" (Has-Push $r $rel)
}
Check 'setup_success chmod ran' ($r.Calls -match 'chmod 755')
Check 'setup_success temp cleanup' ($r.Leftover -eq 0)

# --- CRLF-terminated `adb devices` output ---
$r = Run-Setup -Name 'setup_crlf_devices' -Scenario 'crlf_devices'
Check 'setup_crlf_devices rc=0' ($r.Code -eq 0)
Check 'setup_crlf_devices auto-selected' ($r.Output -match 'auto-selected device MOCK01')

# --- local APK path with spaces ---
$r = Run-Setup -Name 'setup_local_apk' -Scenario 'success' -ExtraArgs @('-Serial', 'MOCK01', '-MagiskApk', $Fixture)
Check 'setup_local_apk rc=0' ($r.Code -eq 0)
Check 'setup_local_apk no pull' ($r.Calls -notmatch ' pull ')
Check 'setup_local_apk pushed magisk/magisk' (Has-Push $r 'magisk/magisk')

# --- wrong version ---
$r = Run-Setup -Name 'setup_wrong_version' -Scenario 'wrong_version' -ExtraArgs @('-Serial', 'MOCK01')
Check 'setup_wrong_version rc!=0' ($r.Code -ne 0)
Check 'setup_wrong_version message' ($r.Output -match '31\.1')
Check 'setup_wrong_version no push' (No-Push $r)

# --- app not installed ---
$r = Run-Setup -Name 'setup_no_app' -Scenario 'no_app' -ExtraArgs @('-Serial', 'MOCK01')
Check 'setup_no_app rc!=0' ($r.Code -ne 0)
Check 'setup_no_app message' ($r.Output -match 'not installed')
Check 'setup_no_app no push' (No-Push $r)

# --- APK missing entry ---
$r = Run-Setup -Name 'setup_missing_entry' -Scenario 'success' -Env @{ MOCK_ADB_PULL_FIXTURE = $FixtureMissing } -ExtraArgs @('-Serial', 'MOCK01')
Check 'setup_missing_entry rc!=0' ($r.Code -ne 0)
Check 'setup_missing_entry names entry' ($r.Output -match 'libmagisk\.so')
Check 'setup_missing_entry no push' (No-Push $r)

# --- wrong model ---
$r = Run-Setup -Name 'setup_wrong_model' -Scenario 'wrong_model' -ExtraArgs @('-Serial', 'MOCK01')
Check 'setup_wrong_model rc!=0' ($r.Code -ne 0)
Check 'setup_wrong_model message' ($r.Output -match 'unsupported device/build')
Check 'setup_wrong_model no push' (No-Push $r)

# --- multi device without serial ---
$r = Run-Setup -Name 'setup_multi_device' -Scenario 'multi_device'
Check 'setup_multi_device rc!=0' ($r.Code -ne 0)
Check 'setup_multi_device message' ($r.Output -match 'exactly one device')
Check 'setup_multi_device no push' (No-Push $r)

# --- missing local APK ---
$r = Run-Setup -Name 'setup_missing_apk' -Scenario 'success' -ExtraArgs @('-Serial', 'MOCK01', '-MagiskApk', (Join-Path $Tmp 'fixtures\does-not-exist.apk'))
Check 'setup_missing_apk rc!=0' ($r.Code -ne 0)
Check 'setup_missing_apk message' ($r.Output -match 'Magisk APK not found')
Check 'setup_missing_apk no push' (No-Push $r)

# --- cmd launcher (runs Windows PowerShell 5.1) ---
$state = Join-Path $Tmp 'cmd_launcher'
$tmpdir = Join-Path $state 'tmpdir'
New-Item -ItemType Directory -Force -Path $tmpdir | Out-Null
$saved = @{}
foreach ($n in $EnvNames) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
    foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $null) }
    [Environment]::SetEnvironmentVariable('MOCK_ADB_SCENARIO', 'success')
    [Environment]::SetEnvironmentVariable('MOCK_ADB_STATE', $state)
    [Environment]::SetEnvironmentVariable('MOCK_ADB_PULL_FIXTURE', $Fixture)
    [Environment]::SetEnvironmentVariable('TMP', $tmpdir)
    [Environment]::SetEnvironmentVariable('TEMP', $tmpdir)
    [Environment]::SetEnvironmentVariable('NOPAUSE', '1')
    $out = & $Launcher '-Serial' 'MOCK01' '-Adb' $Mock 2>&1 | Out-String
    $code = $LASTEXITCODE
} finally {
    foreach ($n in $EnvNames) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
}
Check 'cmd launcher rc=0' ($code -eq 0)
Check 'cmd launcher output OK' ($out -match '\[setup-device\] OK')

# --- parse check ---
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$null, [ref]$errs)
Check 'parse setup-device.ps1' ($errs.Count -eq 0)

Write-Host "setup-device.ps1 tests: PASS=$script:Pass FAIL=$script:Fail"
if ($script:Fail -ne 0) { exit 1 }
exit 0
