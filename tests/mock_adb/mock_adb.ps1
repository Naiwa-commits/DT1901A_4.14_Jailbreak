# Minimal scenario-driven mock of the `adb` CLI for the DT1901A PowerShell tests.
# Reads MOCK_ADB_SCENARIO / MOCK_ADB_STATE and appends every invocation to
# $MOCK_ADB_STATE/calls.log. Not part of the runtime deployment.
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Argv
)

$stateDir = $env:MOCK_ADB_STATE
if ([string]::IsNullOrWhiteSpace($stateDir)) {
    [Console]::Error.WriteLine('MOCK_ADB_STATE is required')
    exit 2
}
$scenario = if ($env:MOCK_ADB_SCENARIO) { $env:MOCK_ADB_SCENARIO } else { 'success' }
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
Add-Content -LiteralPath (Join-Path $stateDir 'calls.log') -Value (@($Argv) -join ' ') -Encoding ASCII

$list = @($Argv)
if ($list.Count -ge 2 -and $list[0] -eq '-s') { $list = @($list | Select-Object -Skip 2) }
if ($list.Count -eq 0) { exit 0 }
$cmd = [string]$list[0]
$rest = @($list | Select-Object -Skip 1)

function Get-StateValue {
    param([string]$Name, [string]$Default)
    $p = Join-Path $stateDir $Name
    if (Test-Path -LiteralPath $p) {
        return ((Get-Content -LiteralPath $p -Raw) -replace "`r?`n", '').Trim()
    }
    return $Default
}

function Set-StateValue {
    param([string]$Name, [string]$Value)
    Set-Content -LiteralPath (Join-Path $stateDir $Name) -Value $Value -Encoding ASCII
}

if ($cmd -eq 'devices') {
    Write-Output 'List of devices attached'
    switch ($scenario) {
        'multi_device' {
            Write-Output "MOCK01`tdevice"
            Write-Output "MOCK02`tdevice"
        }
        'crlf_devices' { Write-Output "MOCK01`tdevice`r" }
        'none_device' { }
        default { Write-Output "MOCK01`tdevice" }
    }
    exit 0
}
if ($cmd -eq 'wait-for-device') { exit 0 }
if ($cmd -eq 'pull') {
    $local = if ($rest.Count -ge 2) { [string]$rest[1] } else { '' }
    if ($env:MOCK_ADB_PULL_FIXTURE -and (Test-Path -LiteralPath $env:MOCK_ADB_PULL_FIXTURE) -and $local) {
        Copy-Item -LiteralPath $env:MOCK_ADB_PULL_FIXTURE -Destination $local -Force
        exit 0
    }
    [Console]::Error.WriteLine("adb: error: failed to stat remote object")
    exit 1
}
if ($cmd -ne 'shell') { exit 0 }

$s = ($rest -join ' ')
$perf = Get-StateValue 'perf_harden' '1'
$launched = Get-StateValue 'launched' '0'

if ($s -like 'pm path *') {
    if ($scenario -eq 'no_app') { exit 0 }
    Write-Output 'package:/data/app/~~mock/com.topjohnwu.magisk-mock/base.apk'
    exit 0
}
if ($s -like 'dumpsys package *') {
    if ($scenario -eq 'no_app') { exit 0 }
    if ($scenario -eq 'wrong_version') { Write-Output '    versionName=30.4' } else { Write-Output '    versionName=31.1' }
    exit 0
}
if ($s -like 'mkdir -p *') { exit 0 }
if ($s -like 'taskset -p *') {
    if ($scenario -eq 'cpus_missing') { Write-Output "pid 1234's current affinity mask: 6f"; exit 0 }
    if ($scenario -eq 'cpus_late') {
        $n = [int](Get-StateValue 'cpu_calls' '0')
        $n++
        Set-StateValue 'cpu_calls' ([string]$n)
        if ($n -le 1) { Write-Output "pid 1234's current affinity mask: 6f" } else { Write-Output "pid 1234's current affinity mask: ff" }
        exit 0
    }
    Write-Output "pid 1234's current affinity mask: ff"
    exit 0
}
if ($s -eq 'getprop sys.boot_completed') { Write-Output '1'; exit 0 }
if ($s -eq 'getprop ro.product.model') {
    if ($scenario -eq 'wrong_model') { Write-Output 'OTHER' } else { Write-Output 'DT1901A' }
    exit 0
}
if ($s -eq 'uname -r') {
    if ($scenario -eq 'wrong_kernel') { Write-Output '4.14.999-perf+' } else { Write-Output '4.14.117-perf+' }
    exit 0
}
if ($s -eq 'getprop ro.build.fingerprint') {
    if ($scenario -eq 'wrong_fingerprint') { Write-Output 'OTHER/build/fingerprint' }
    else { Write-Output 'SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys' }
    exit 0
}
if ($s -eq 'getenforce') { Write-Output 'Enforcing'; exit 0 }
if ($s -eq 'cat /proc/sys/kernel/perf_event_paranoid') {
    if ($scenario -eq 'no_paranoid_change') { Write-Output '3' }
    elseif ($perf -eq '0') { Write-Output '1' }
    else { Write-Output '3' }
    exit 0
}
if ($s -eq 'setprop security.perf_harden 0') { Set-StateValue 'perf_harden' '0'; exit 0 }
if ($s -eq 'setprop security.perf_harden 1') { Set-StateValue 'perf_harden' '1'; exit 0 }

if ($s -like 'test -f *') {
    if ($scenario -eq 'missing_file' -and $s -like '*profile.bin*') { exit 1 }
    exit 0
}
if ($s -like 'chmod *') { exit 0 }
if ($s -like 'test -x /system/xbin/su*') {
    if ($scenario -eq 'already_rooted' -or $launched -eq '1') { exit 0 } else { exit 1 }
}
if ($s -like '*./lsprivilege*') {
    Set-StateValue 'launched' '1'
    Write-Output 'launched'
    exit 0
}
if ($s -like "cat '/data/local/tmp/lspriv-delta/session.log'*" -or $s -like 'cat /data/local/tmp/lspriv-delta/session.log*') {
    if ($scenario -eq 'timeout') { exit 0 }
    if ($launched -eq '1') { Write-Output '[*] session: done enforce=Enforcing' }
    exit 0
}
if ($s -like 'tail -40 *') { Write-Output '(mock log tail)'; exit 0 }
if ($s -like '/system/xbin/su -c id -u*') {
    if ($scenario -eq 'already_rooted' -or $launched -eq '1') { Write-Output '0'; exit 0 } else { exit 1 }
}
if ($s -like 'echo "  enforce=*') {
    Write-Output '  enforce=Enforcing magiskd=1234'
    Write-Output '  uid=0(root) gid=0(root)'
    Write-Output '  Enforcing'
    Write-Output '  u:r:magisk:s0'
    Write-Output '  31.1:MAGISK:R'
    exit 0
}
if ($s -like '*pidof magiskd*') { Write-Output '1234'; exit 0 }
if ($s -like '*/debug_ramdisk/magisk -v*') { Write-Output '31.1:MAGISK:R'; exit 0 }
exit 0
