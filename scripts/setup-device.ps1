# setup-device.ps1 — one-time payload staging for SMARTISAN DT1901A (4.14.117)
#
# Stages everything restore-root.ps1 needs into /data/local/tmp/lspriv-delta:
#   - payload/lsprivilege, profiles/dt1901a/profile-delta-4.14.117.bin (as
#     profile.bin), scripts/device/session.sh
#   - the Magisk v31.1 runtime files, extracted from the Magisk APK that is
#     installed on the phone (or from a local APK path you provide)
#
# Requirements: DT1901A on the exact build fingerprint below, Magisk v31.1 app
# installed on the phone, USB debugging enabled, adb on this host.
# The repository does NOT bundle Magisk; only the user's own APK is used.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup-device.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup-device.ps1 -Serial <serial>
#   or run scripts\setup-device.cmd (same folder; double-clickable).
#
# Parameters (environment variables SERIAL, ADB, DIR, MANAGER, MAGISK_APK are
# used when the matching parameter is omitted):
#   -Serial      adb serial (default: auto-select when exactly one device)
#   -Adb         adb.exe path or command name (default: adb from PATH)
#   -DeviceDir   staged payload directory on device (default /data/local/tmp/lspriv-delta)
#   -Manager     Magisk manager package (default com.topjohnwu.magisk)
#   -MagiskApk   optional local Magisk v31.1 APK path (else pulled from device)
#
# Compatible with Windows PowerShell 5.1 and PowerShell 7+.

param(
    [string]$Serial = '',
    [string]$Adb = '',
    [string]$DeviceDir = '',
    [string]$Manager = '',
    [string]$MagiskApk = ''
)

if ([string]::IsNullOrWhiteSpace($Serial))    { $Serial    = if ($env:SERIAL)     { $env:SERIAL }     else { '' } }
if ([string]::IsNullOrWhiteSpace($Adb))       { $Adb       = if ($env:ADB)        { $env:ADB }        else { 'adb' } }
if ([string]::IsNullOrWhiteSpace($DeviceDir)) { $DeviceDir = if ($env:DIR)        { $env:DIR }        else { '/data/local/tmp/lspriv-delta' } }
if ([string]::IsNullOrWhiteSpace($Manager))   { $Manager   = if ($env:MANAGER)    { $env:MANAGER }    else { 'com.topjohnwu.magisk' } }
if ([string]::IsNullOrWhiteSpace($MagiskApk)) { $MagiskApk = if ($env:MAGISK_APK) { $env:MAGISK_APK } else { '' } }

$ExpectedModel = 'DT1901A'
$ExpectedKernel = '4.14.117-perf+'
$ExpectedFingerprint = 'SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys'

$Root = Split-Path -Parent $PSScriptRoot
$Payload = Join-Path $Root 'payload\lsprivilege'
$Profile = Join-Path $Root 'profiles\dt1901a\profile-delta-4.14.117.bin'
$Session = Join-Path $Root 'scripts\device\session.sh'

function Die {
    param([string]$Message)
    [Console]::Error.WriteLine("ERROR: $Message")
    exit 1
}

$script:AdbPath = $null
$script:Serial = $Serial

if (Test-Path -LiteralPath $Adb -PathType Leaf) {
    $script:AdbPath = (Resolve-Path -LiteralPath $Adb).Path
} else {
    $adbCmd = Get-Command -Name $Adb -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($adbCmd) { $script:AdbPath = $adbCmd.Source } else { Die "adb not found: $Adb" }
}

function Invoke-Adb {
    param([string[]]$Arguments)
    $output = & $script:AdbPath -s $script:Serial @Arguments 2>$null
    $code = $LASTEXITCODE
    $text = (@($output) -join "`n").Trim()
    return [pscustomobject]@{ Output = @($output); Text = $text; Code = $code }
}

if ([string]::IsNullOrWhiteSpace($script:Serial)) {
    $devOut = (@(& $script:AdbPath devices 2>$null) -join "`n")
    $matches = [regex]::Matches($devOut, '(?m)^([^\s]+)[ \t]+device[ \t]*\r?$')
    if ($matches.Count -ne 1) {
        Die "expected exactly one device; pass -Serial <serial> (found $($matches.Count))"
    }
    $script:Serial = $matches[0].Groups[1].Value
    Write-Host "[*] auto-selected device $($script:Serial)"
}

Write-Host "[*] waiting for device $($script:Serial) ..."
$wait = Invoke-Adb -Arguments @('wait-for-device')
if ($wait.Code -ne 0) { Die 'device not connected' }

$booted = ''
for ($i = 0; $i -lt 90; $i++) {
    $booted = (Invoke-Adb -Arguments @('shell', 'getprop sys.boot_completed')).Text
    if ($booted -eq '1') { break }
    Start-Sleep -Seconds 1
}
if ($booted -ne '1') { Die 'sys.boot_completed is not 1' }

$model = (Invoke-Adb -Arguments @('shell', 'getprop ro.product.model')).Text
$release = (Invoke-Adb -Arguments @('shell', 'uname -r')).Text
$fingerprint = (Invoke-Adb -Arguments @('shell', 'getprop ro.build.fingerprint')).Text
Write-Host "[*] device: model=$model kernel=$release"
Write-Host "[*] fingerprint: $fingerprint"
if ($model -ne $ExpectedModel -or $release -ne $ExpectedKernel -or $fingerprint -ne $ExpectedFingerprint) {
    Die "unsupported device/build: model=$model kernel=$release fingerprint=$fingerprint (expected $ExpectedModel / $ExpectedKernel / $ExpectedFingerprint)"
}

foreach ($f in @($Payload, $Profile, $Session)) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Die "local payload file missing: $f" }
}

$ShaLspr = 'e38922a854d2267d6b99bafb718ee29a3e3fa6d417d638f1204b24bfc276382d'
$ShaProfile = '3af12191bc7dedacb7cd68e72afa94954db766cf753140a4e03c264ff149bd73'
$ShaSession = '7d3c5a3a824c657afe2fadae95acc4658b4d9f163e289a9d26598daa8a0f15c3'
function Get-Sha256Lower {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        try { $hash = $sha.ComputeHash($stream) } finally { $stream.Dispose() }
    } finally {
        $sha.Dispose()
    }
    return ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
}
function Assert-LocalHash {
    param([string]$Path, [string]$Expected, [string]$Label)
    $actual = Get-Sha256Lower $Path
    if ($actual -ne $Expected) {
        Die "local file hash mismatch: $Label ($Path) got $actual, expected $Expected. Re-clone the repo or check line endings."
    }
}
Assert-LocalHash $Payload $ShaLspr 'lsprivilege'
Assert-LocalHash $Profile $ShaProfile 'profile-delta-4.14.117.bin'
Assert-LocalHash $Session $ShaSession 'session.sh'
Write-Host "[+] local sha256 ok: lsprivilege=$ShaLspr profile=$ShaProfile session=$ShaSession"

$verText = (Invoke-Adb -Arguments @('shell', "dumpsys package $Manager")).Text
$ver = ''
if ($verText -match 'versionName=([^\s]+)') { $ver = $Matches[1] }
if ([string]::IsNullOrWhiteSpace($ver)) {
    Die "Magisk app ($Manager) is not installed on the device. Install Magisk v31.1 first."
}
if ($ver -ne '31.1') {
    Die "Magisk app versionName must be 31.1 (found '$ver'). Install Magisk v31.1 first."
}

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('dt1901a-setup-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null
try {
    $apk = ''
    if (-not [string]::IsNullOrWhiteSpace($MagiskApk)) {
        if (-not (Test-Path -LiteralPath $MagiskApk -PathType Leaf)) { Die "Magisk APK not found: $MagiskApk" }
        $apk = (Resolve-Path -LiteralPath $MagiskApk).Path
    } else {
        $pmOut = (Invoke-Adb -Arguments @('shell', "pm path $Manager")).Text
        $pkgLine = (($pmOut -split "`n") | Where-Object { $_ -like 'package:*' } | Select-Object -First 1)
        if (-not $pkgLine) {
            Die "Magisk app ($Manager) is not installed on the device. Install Magisk v31.1 first."
        }
        $remote = $pkgLine.Substring(8).Trim()
        $apk = Join-Path $tmpRoot 'Magisk.apk'
        $pull = Invoke-Adb -Arguments @('pull', $remote, $apk)
        if ($pull.Code -ne 0 -or -not (Test-Path -LiteralPath $apk -PathType Leaf)) {
            Die "adb pull failed for $remote"
        }
    }

    Write-Host '[*] extracting Magisk payload from APK ...'
    $entries = @(
        @('lib/arm64-v8a/libmagisk.so', 'magisk\magisk'),
        @('lib/arm64-v8a/libmagisk.so', 'magisk\libs\libmagisk.so'),
        @('lib/arm64-v8a/libbusybox.so', 'magisk\libs\libbusybox.so'),
        @('lib/arm64-v8a/libmagiskboot.so', 'magisk\libs\libmagiskboot.so'),
        @('lib/arm64-v8a/libmagiskinit.so', 'magisk\libs\libmagiskinit.so'),
        @('lib/arm64-v8a/libmagiskpolicy.so', 'magisk\libs\libmagiskpolicy.so'),
        @('assets/util_functions.sh', 'magisk\assets\util_functions.sh'),
        @('assets/boot_patch.sh', 'magisk\assets\boot_patch.sh'),
        @('assets/addon.d.sh', 'magisk\assets\addon.d.sh')
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($apk)
    try {
        foreach ($pair in $entries) {
            $found = $zip.Entries | Where-Object { $_.FullName -eq $pair[0] } | Select-Object -First 1
            if (-not $found) { Die "Magisk APK is missing entry: $($pair[0])" }
        }
        foreach ($pair in $entries) {
            $entry = $zip.Entries | Where-Object { $_.FullName -eq $pair[0] } | Select-Object -First 1
            $dest = Join-Path $tmpRoot $pair[1]
            $destDir = Split-Path -Parent $dest
            if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Force -Path $destDir | Out-Null }
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
        }
    } finally {
        $zip.Dispose()
    }

    Write-Host "[*] pushing payload to $DeviceDir ..."
    $mk = Invoke-Adb -Arguments @('shell', "mkdir -p '$DeviceDir' '$DeviceDir/magisk/libs' '$DeviceDir/magisk/assets'")
    if ($mk.Code -ne 0) { Die "failed to create $DeviceDir on device" }

    $pairs = @()
    $pairs += ,@($Payload, "$DeviceDir/lsprivilege")
    $pairs += ,@($Profile, "$DeviceDir/profile.bin")
    $pairs += ,@($Session, "$DeviceDir/session.sh")
    $pairs += ,@((Join-Path $tmpRoot 'magisk\magisk'), "$DeviceDir/magisk/magisk")
    foreach ($rel in @(
            'magisk\libs\libmagisk.so',
            'magisk\libs\libbusybox.so',
            'magisk\libs\libmagiskboot.so',
            'magisk\libs\libmagiskinit.so',
            'magisk\libs\libmagiskpolicy.so',
            'magisk\assets\util_functions.sh',
            'magisk\assets\boot_patch.sh',
            'magisk\assets\addon.d.sh')) {
        $remoteRel = $rel -replace '\\', '/'
        $pairs += ,@((Join-Path $tmpRoot $rel), ($DeviceDir + '/' + $remoteRel))
    }
    foreach ($p in $pairs) {
        $r = Invoke-Adb -Arguments @('push', $p[0], $p[1])
        if ($r.Code -ne 0) { Die "adb push failed: $($p[0]) -> $($p[1])" }
    }

    $ch = Invoke-Adb -Arguments @('shell', "chmod 755 '$DeviceDir/lsprivilege' '$DeviceDir/session.sh' '$DeviceDir/magisk/magisk'")
    if ($ch.Code -ne 0) { Die 'chmod failed on device' }

    Write-Host "[+] staged payload to $DeviceDir (lsprivilege, profile.bin, session.sh, magisk/{magisk,libs,assets})"
    Write-Host '[+] next: run restore-root (scripts\restore-root.ps1 or restore-root.cmd)'
} finally {
    if (Test-Path -LiteralPath $tmpRoot) { Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
