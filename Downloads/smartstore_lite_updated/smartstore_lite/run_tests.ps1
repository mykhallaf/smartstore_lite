[CmdletBinding()]
param(
    [string]$DeviceId,
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
$ProjectRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path $ProjectRoot 'test_results.log'
} elseif (-not [System.IO.Path]::IsPathRooted($LogPath)) {
    $LogPath = Join-Path $ProjectRoot $LogPath
}

Set-Location $ProjectRoot
$Failures = New-Object System.Collections.Generic.List[string]
$logDirectory = Split-Path -Parent $LogPath
if (-not [string]::IsNullOrWhiteSpace($logDirectory) -and
    -not (Test-Path $logDirectory)) {
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
}

"=== SmartStore Lite automated verification ===" | Out-File -FilePath $LogPath -Encoding utf8
"Started: $(Get-Date -Format o)" | Tee-Object -FilePath $LogPath -Append

function Invoke-LoggedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Executable,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    "`n--- $Name ---" | Tee-Object -FilePath $LogPath -Append | Out-Null
    "Command: $Executable $($Arguments -join ' ')" | Tee-Object -FilePath $LogPath -Append | Out-Null

    $commandOutput = & $Executable @Arguments 2>&1
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
    if ($null -ne $commandOutput) {
        $commandOutput | Out-File -FilePath $LogPath -Append -Encoding utf8
    }

    if ($code -ne 0) {
        "FAILED: $Name (exit code $code)" | Tee-Object -FilePath $LogPath -Append | Out-Null
        $Failures.Add("$Name (exit code $code)")
    } else {
        "PASSED: $Name" | Tee-Object -FilePath $LogPath -Append | Out-Null
    }
    return $code
}

$flutter = Get-Command 'flutter' -ErrorAction SilentlyContinue
$adb = Get-Command 'adb' -ErrorAction SilentlyContinue

if ($null -eq $flutter) {
    "FATAL: Flutter was not found in PATH." | Tee-Object -FilePath $LogPath -Append
    exit 1
}
if ($null -eq $adb) {
    "FATAL: Android Platform Tools (adb) were not found in PATH." | Tee-Object -FilePath $LogPath -Append
    exit 1
}

$deviceOutput = & $adb.Source devices 2>&1
$adbExit = $LASTEXITCODE
if ($adbExit -ne 0) {
    $deviceOutput | Tee-Object -FilePath $LogPath -Append
    "FATAL: adb devices failed (exit code $adbExit)." | Tee-Object -FilePath $LogPath -Append
    exit 1
}
$deviceOutput | Tee-Object -FilePath $LogPath -Append

$availableDevices = @(
    $deviceOutput |
        Where-Object { $_ -match '^\s*(\S+)\s+device(?:\s|$)' } |
        ForEach-Object { ([regex]::Match($_, '^\s*(\S+)\s+device')).Groups[1].Value }
)

if (-not [string]::IsNullOrWhiteSpace($DeviceId)) {
    if ($availableDevices -notcontains $DeviceId) {
        "FATAL: Requested device '$DeviceId' is not in the 'device' state." |
            Tee-Object -FilePath $LogPath -Append
        exit 1
    }
} else {
    if ($availableDevices.Count -eq 0) {
        "FATAL: No connected Android emulator/device is ready." |
            Tee-Object -FilePath $LogPath -Append
        exit 1
    }
    $DeviceId = $availableDevices[0]
    if ($availableDevices.Count -gt 1) {
        "Multiple devices found; using the first device: $DeviceId. Use -DeviceId to select another." |
            Tee-Object -FilePath $LogPath -Append
    }
}

"Selected device: $DeviceId" | Tee-Object -FilePath $LogPath -Append

# Resolve the tools by their actual PATH locations after verifying availability.
$flutterExe = $flutter.Source
$adbExe = $adb.Source

# Run all host-side checks and retain every failure in the final exit code.
[void](Invoke-LoggedCommand -Name 'Resolve Flutter dependencies' -Executable $flutterExe -Arguments @('pub', 'get'))
[void](Invoke-LoggedCommand -Name 'Static analysis' -Executable $flutterExe -Arguments @('analyze'))
[void](Invoke-LoggedCommand -Name 'Unit and widget tests' -Executable $flutterExe -Arguments @('test', '--reporter', 'expanded'))

# Build and install are separate gated steps: never install a stale APK after a failed build.
$apkPath = Join-Path $ProjectRoot 'build\app\outputs\flutter-apk\app-debug.apk'
# Remove any previous build so a later failure can never install a stale APK.
if (Test-Path $apkPath) {
    Remove-Item -Path $apkPath -Force
}
$buildExit = Invoke-LoggedCommand -Name 'Build debug APK' -Executable $flutterExe -Arguments @('build', 'apk', '--debug')
$installExit = 1

if ($buildExit -eq 0 -and (Test-Path $apkPath)) {
    $installExit = Invoke-LoggedCommand -Name 'Install debug APK' -Executable $adbExe -Arguments @('-s', $DeviceId, 'install', '-r', $apkPath)
} else {
    $reason = if ($buildExit -ne 0) { 'APK build failed' } else { "APK not found at $apkPath" }
    "$reason; installation was not attempted." | Tee-Object -FilePath $LogPath -Append
    $Failures.Add('Install debug APK skipped because the build did not produce a fresh APK')
}

[void](Invoke-LoggedCommand -Name 'On-device integration tests' -Executable $flutterExe -Arguments @('test', 'integration_test', '-d', $DeviceId, '--reporter', 'expanded'))

"`n=== Final result ===" | Tee-Object -FilePath $LogPath -Append
"Finished: $(Get-Date -Format o)" | Tee-Object -FilePath $LogPath -Append

if ($Failures.Count -eq 0) {
    'RESULT: ALL CHECKS PASSED' | Tee-Object -FilePath $LogPath -Append
    exit 0
}

'RESULT: FAILED CHECKS:' | Tee-Object -FilePath $LogPath -Append
foreach ($failure in $Failures) {
    "- $failure" | Tee-Object -FilePath $LogPath -Append
}
exit 1
