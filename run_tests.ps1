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

# Writes to the console and appends to the log as UTF-8. (Tee-Object writes
# UTF-16 in Windows PowerShell 5.1, which makes the log unsearchable.)
function Write-Log {
    param([Parameter(ValueFromPipeline = $true)]$Line)
    process {
        $text = "$Line"
        $text | Out-File -FilePath $LogPath -Append -Encoding utf8
        Write-Host $text
    }
}
$Failures = New-Object System.Collections.Generic.List[string]
$logDirectory = Split-Path -Parent $LogPath
if (-not [string]::IsNullOrWhiteSpace($logDirectory) -and
    -not (Test-Path $logDirectory)) {
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
}

"=== SmartStore Lite automated verification ===" | Out-File -FilePath $LogPath -Encoding utf8
"Started: $(Get-Date -Format o)" | Write-Log

function Invoke-LoggedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Executable,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    "`n--- $Name ---" | Write-Log
    "Command: $Executable $($Arguments -join ' ')" | Write-Log

    $commandOutput = & $Executable @Arguments 2>&1
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
    if ($null -ne $commandOutput) {
        $commandOutput | Out-File -FilePath $LogPath -Append -Encoding utf8
    }

    if ($code -ne 0) {
        "FAILED: $Name (exit code $code)" | Write-Log
        $Failures.Add("$Name (exit code $code)")
    } else {
        "PASSED: $Name" | Write-Log
    }
    return $code
}

$flutter = Get-Command 'flutter' -ErrorAction SilentlyContinue
$adb = Get-Command 'adb' -ErrorAction SilentlyContinue

if ($null -eq $flutter) {
    "FATAL: Flutter was not found in PATH." | Write-Log
    exit 1
}
if ($null -eq $adb) {
    "FATAL: Android Platform Tools (adb) were not found in PATH." | Write-Log
    exit 1
}

$deviceOutput = & $adb.Source devices 2>&1
$adbExit = $LASTEXITCODE
if ($adbExit -ne 0) {
    $deviceOutput | Write-Log
    "FATAL: adb devices failed (exit code $adbExit)." | Write-Log
    exit 1
}
$deviceOutput | Write-Log

$availableDevices = @(
    $deviceOutput |
        Where-Object { $_ -match '^\s*(\S+)\s+device(?:\s|$)' } |
        ForEach-Object { ([regex]::Match($_, '^\s*(\S+)\s+device')).Groups[1].Value }
)

if (-not [string]::IsNullOrWhiteSpace($DeviceId)) {
    if ($availableDevices -notcontains $DeviceId) {
        "FATAL: Requested device '$DeviceId' is not in the 'device' state." |
            Write-Log
        exit 1
    }
} else {
    if ($availableDevices.Count -eq 0) {
        "FATAL: No connected Android emulator/device is ready." |
            Write-Log
        exit 1
    }
    $DeviceId = $availableDevices[0]
    if ($availableDevices.Count -gt 1) {
        "Multiple devices found; using the first device: $DeviceId. Use -DeviceId to select another." |
            Write-Log
    }
}

"Selected device: $DeviceId" | Write-Log

# Resolve the tools by their actual PATH locations after verifying availability.
$flutterExe = $flutter.Source
$adbExe = $adb.Source

# Run all host-side checks and retain every failure in the final exit code.
[void](Invoke-LoggedCommand -Name 'Resolve Flutter dependencies' -Executable $flutterExe -Arguments @('pub', 'get'))
[void](Invoke-LoggedCommand -Name 'Static analysis' -Executable $flutterExe -Arguments @('analyze', '--no-fatal-infos'))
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
    "$reason; installation was not attempted." | Write-Log
    $Failures.Add('Install debug APK skipped because the build did not produce a fresh APK')
}

[void](Invoke-LoggedCommand -Name 'On-device integration tests' -Executable $flutterExe -Arguments @('test', 'integration_test', '-d', $DeviceId, '--reporter', 'expanded'))

"`n=== Final result ===" | Write-Log
"Finished: $(Get-Date -Format o)" | Write-Log

if ($Failures.Count -eq 0) {
    'RESULT: ALL CHECKS PASSED' | Write-Log
    exit 0
}

'RESULT: FAILED CHECKS:' | Write-Log
foreach ($failure in $Failures) {
    "- $failure" | Write-Log
}
exit 1