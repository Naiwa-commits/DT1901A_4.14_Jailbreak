# restore-root.ps1 — Windows PowerShell port of restore-root.sh
#
# Fast session-root recovery for SMARTISAN DT1901A (kernel 4.14.117).
# After a full reboot the GhostLock/Magisk session root is gone. This script:
#   1. verifies the connected device identity and staged files,
#   2. temporarily sets security.perf_harden=0 (perf_event_paranoid 3 -> 1),
#   3. runs the delta-port lsprivilege exploit with Magisk manager handoff,
#   4. waits for the root session script to finish (session.sh restores Enforcing),
#   5. verifies /system/xbin/su + magiskd + Enforcing,
#   6. restores security.perf_harden=1 (paranoid=3) and leaves the session root
#      active until the next reboot.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\restore-root.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\restore-root.ps1 -Serial <serial>
#   or run scripts\restore-root.cmd (same folder; double-clickable).
#
# Parameters (environment variables SERIAL, ADB, DIR, MANAGER, WAIT_SECONDS
# are used when the matching parameter is omitted):
#   -Serial       adb serial (default: auto-select when exactly one device)
#   -Adb          adb.exe path or command name (default: adb from PATH)
#   -DeviceDir    staged payload directory on device (default /data/local/tmp/lspriv-delta)
#   -Manager      Magisk manager package (default com.topjohnwu.magisk)
#   -WaitSeconds  session marker wait seconds (default 90)
#   -CpuWaitSeconds  wait for CPUs 4/5 in the affinity mask (default 60)
#
# Compatible with Windows PowerShell 5.1 and PowerShell 7+.

param(
    [string]$Serial = '',
    [string]$Adb = '',
    [string]$DeviceDir = '',
    [string]$Manager = '',
    [int]$WaitSeconds = 0,
    [int]$CpuWaitSeconds = 0
)

if ([string]::IsNullOrWhiteSpace($Serial))    { $Serial    = if ($env:SERIAL)    { $env:SERIAL }    else { '' } }
if ([string]::IsNullOrWhiteSpace($Adb))       { $Adb       = if ($env:ADB)       { $env:ADB }       else { 'adb' } }
if ([string]::IsNullOrWhiteSpace($DeviceDir)) { $DeviceDir = if ($env:DIR)       { $env:DIR }       else { '/data/local/tmp/lspriv-delta' } }
if ([string]::IsNullOrWhiteSpace($Manager))   { $Manager   = if ($env:MANAGER)   { $env:MANAGER }   else { 'com.topjohnwu.magisk' } }
if ($WaitSeconds -le 0)                       { $WaitSeconds = if ($env:WAIT_SECONDS) { [int]$env:WAIT_SECONDS } else { 90 } }
if ($CpuWaitSeconds -le 0)                    { $CpuWaitSeconds = if ($env:CPU_WAIT_SECONDS) { [int]$env:CPU_WAIT_SECONDS } else { 60 } }

$ExpectedModel = 'DT1901A'
$ExpectedKernel = '4.14.117-perf+'
$ExpectedFingerprint = 'SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys'

function Die {
    param([string]$Message)
    [Console]::Error.WriteLine("ERROR: $Message")
    exit 1
}

$script:AdbPath = $null
$script:Serial = $Serial
$script:PerfTouched = $false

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

function Show-RootState {
    $enforce = (Invoke-Adb -Arguments @('shell', 'getenforce')).Text
    $magiskd = (Invoke-Adb -Arguments @('shell', 'pidof magiskd 2>/dev/null')).Text
    Write-Host "  enforce=$enforce magiskd=$magiskd"
    $suOut = (Invoke-Adb -Arguments @('shell', "/system/xbin/su -c 'id; getenforce; cat /proc/self/attr/current' 2>&1")).Text
    foreach ($line in ($suOut -split "`n")) {
        $trimmed = $line.Trim()
        if ($trimmed) { Write-Host "  $trimmed" }
    }
    $magiskVer = (Invoke-Adb -Arguments @('shell', '/debug_ramdisk/magisk -v 2>&1')).Text
    if ($magiskVer) { Write-Host "  $magiskVer" }
}

function Restore-PerfHarden {
    if ($script:PerfTouched) {
        Invoke-Adb -Arguments @('shell', 'setprop security.perf_harden 1') | Out-Null
        $script:PerfTouched = $false
    }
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

# Right after boot, big cores 4/5 may briefly be missing from the affinity
# mask (lsprivilege validates that the profile's CPUs 4/5 are allowed).
function Wait-RequiredCpus {
    $lastMask = ''
    for ($i = 1; $i -le $CpuWaitSeconds; $i++) {
        $out = (Invoke-Adb -Arguments @('shell', 'taskset -p $$ 2>/dev/null')).Text
        if ($out -match 'mask:\s*([0-9a-fA-F]+)') {
            $lastMask = $Matches[1]
            $val = [Convert]::ToInt64($lastMask, 16)
            if (($val -band 0x30) -eq 0x30) {
                if ($i -gt 1) { Write-Host "[*] required CPUs 4/5 available after ${i}s" }
                return
            }
        } else {
            return
        }
        Start-Sleep -Seconds 1
    }
    Die "required CPUs 4/5 not in allowed cpuset (affinity mask=$lastMask); wait for boot to settle or check CPU hotplug"
}

Write-Host '[*] checking required CPUs 4/5 ...'
Wait-RequiredCpus

$stagedFiles = @(
    'lsprivilege',
    'profile.bin',
    'session.sh',
    'magisk/magisk',
    'magisk/libs/libmagisk.so',
    'magisk/assets/util_functions.sh'
)
foreach ($f in $stagedFiles) {
    $check = Invoke-Adb -Arguments @('shell', "test -f '$DeviceDir/$f'")
    if ($check.Code -ne 0) { Die "missing staged file $DeviceDir/$f (run setup-device first: scripts\setup-device.ps1 or setup-device.cmd)" }
}
Invoke-Adb -Arguments @('shell', "chmod 755 '$DeviceDir/lsprivilege' '$DeviceDir/session.sh' '$DeviceDir/magisk/magisk'") | Out-Null

$enforce0 = (Invoke-Adb -Arguments @('shell', 'getenforce')).Text
$paranoid0 = (Invoke-Adb -Arguments @('shell', 'cat /proc/sys/kernel/perf_event_paranoid')).Text
Write-Host "[*] current state: enforce=$enforce0 paranoid=$paranoid0"

# Already rooted in the current boot: just verify and exit.
$already = Invoke-Adb -Arguments @('shell', "test -x /system/xbin/su && /system/xbin/su -c 'id -u' 2>/dev/null | grep -qx 0")
if ($already.Code -eq 0) {
    Write-Host '[+] session root already active (Magisk su works); nothing to do.'
    Show-RootState
    exit 0
}

try {
    Write-Host '[*] enabling perf sampling (setprop security.perf_harden 0) ...'
    $script:PerfTouched = $true
    $set = Invoke-Adb -Arguments @('shell', 'setprop security.perf_harden 0')
    if ($set.Code -ne 0) { Die 'setprop security.perf_harden 0 failed' }
    Start-Sleep -Seconds 1
    $paranoid = (Invoke-Adb -Arguments @('shell', 'cat /proc/sys/kernel/perf_event_paranoid')).Text
    Write-Host "[*] perf_event_paranoid=$paranoid"
    if ($paranoid -ne '1') { Die "perf_event_paranoid did not become 1 (got '$paranoid')" }

    Write-Host '[*] launching GhostLock delta exploit + Magisk session handoff ...'
    $launch = "cd '$DeviceDir' && rm -f session.log magisk-setup.log magiskd.log run_restore.log && (LSPRIVILEGE_HOME='$DeviceDir' LSPRIVILEGE_KSU_LOG='$DeviceDir/session.log' TMPDIR='$DeviceDir' ./lsprivilege --load-prebuilt-profile ./profile.bin --manager-package '$Manager' > run_restore.log 2>&1 &); echo launched"
    $launchResult = Invoke-Adb -Arguments @('shell', $launch)
    if ($launchResult.Code -ne 0) { Die 'launch failed' }

    Write-Host '[*] waiting for session script markers ...'
    $sessionOk = $false
    for ($i = 1; $i -le $WaitSeconds; $i++) {
        $log = (Invoke-Adb -Arguments @('shell', "cat '$DeviceDir/session.log' 2>/dev/null")).Text
        if ($log.Contains('session: done') -and $log.Contains('enforce=Enforcing')) {
            $sessionOk = $true
            Write-Host "[*] session markers seen after ${i}s"
            break
        }
        Start-Sleep -Seconds 1
    }

    if (-not $sessionOk) {
        [Console]::Error.WriteLine("[-] session markers not found after ${WaitSeconds}s; last logs:")
        $tail = (Invoke-Adb -Arguments @('shell', "tail -40 '$DeviceDir/run_restore.log' 2>/dev/null; echo ---magisk---; tail -40 '$DeviceDir/magisk-setup.log' 2>/dev/null")).Text
        [Console]::Error.WriteLine($tail)
        Die 'root restore failed'
    }

    # Allow the LSPrivilege handoff wait and Magisk daemon/su teardown to settle.
    Start-Sleep -Seconds 3

    Write-Host '[*] verifying ...'
    Show-RootState

    $rootUid = (Invoke-Adb -Arguments @('shell', '/system/xbin/su -c id -u 2>/dev/null')).Text
    $enf = (Invoke-Adb -Arguments @('shell', 'getenforce')).Text
    if ($rootUid -ne '0') { Die "verification failed: su uid='$rootUid'" }
    if ($enf -ne 'Enforcing') { Die "verification failed: SELinux is '$enf' (expected Enforcing)" }

    Write-Host '[*] restoring perf_harden=1 ...'
    Restore-PerfHarden
    $paranoid = (Invoke-Adb -Arguments @('shell', 'cat /proc/sys/kernel/perf_event_paranoid')).Text
    Write-Host "[+] session root ready: uid=0 (u:r:magisk:s0), SELinux=Enforcing, perf_event_paranoid=$paranoid"
    Write-Host '[+] Magisk app: com.topjohnwu.magisk should show 31.1 (31100) installed; session ends on reboot.'
} finally {
    Restore-PerfHarden
}
