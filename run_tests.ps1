$ErrorActionPreference = "Continue"
$LogFile = "test_results.log"
$ApkPath = "build\app\outputs\flutter-apk\app-debug.apk"

"=== SmartStore Lite Automated Test Run ($(Get-Date)) ===" | Out-File -FilePath $LogFile -Encoding utf8

Write-Host "[1/4] Checking connected Android emulator/device via adb..."
$devices = adb devices | Select-String -Pattern "\tdevice$"
if (-not $devices) {
    "ERROR: No Android emulator or device connected." | Tee-Object -FilePath $LogFile -Append
    exit 1
}
$devices | Out-File -FilePath $LogFile -Append

Write-Host "[2/4] Building & installing APK via adb..."
flutter build apk --debug *>> $LogFile
if (Test-Path $ApkPath) {
    adb install -r $ApkPath *>> $LogFile
}

Write-Host "[3/4] Running unit and widget tests..."
flutter test --reporter expanded *>> $LogFile
$unitExit = $LASTEXITCODE

Write-Host "[4/4] Running on-device integration tests..."
flutter test integration_test --reporter expanded *>> $LogFile
$intExit = $LASTEXITCODE

if ($unitExit -eq 0 -and $intExit -eq 0) {
    "RESULT: ALL TESTS PASSED" | Tee-Object -FilePath $LogFile -Append
    exit 0
} else {
    "RESULT: SOME TESTS FAILED (unit=$unitExit, integration=$intExit)" | Tee-Object -FilePath $LogFile -Append
    exit 1
}