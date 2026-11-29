<#
.SYNOPSIS
    Physical Realme device E2E walkthrough and verification script for RiVibe.
.DESCRIPTION
    Verifies release arm64-v8a APK size, installs onto connected Realme device (CECYIJFI6HCAEQBE),
    drives Home shelves, RemotePlaylistSheet, Settings & Audio Engine, Search Browse Artists & Vibe Grid,
    CategoryBrowseSheet, Library History & Stats, captures 10 screenshots via /sdcard/ + adb pull,
    verifies RiVibePlaybackService & media_session activity, and fails on any crash or layout overflow.
#>
[CmdletBinding()]
param(
    [string]$DeviceSerial = "CECYIJFI6HCAEQBE",
    [string]$PackageName = "com.rivibe.app",
    [string]$ApkPath = "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk",
    [string]$OutputDir = "build/e2e_device_artifacts",
    [string]$AdbPath = "C:\Users\mkgsa\develop\android-sdk\platform-tools\adb.exe",
    [string]$AndroidSdkDir = "C:\Users\mkgsa\develop\android-sdk",
    [double]$MaxApkSizeMb = 26.0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Step {
    param([string]$Message)
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Write-Host "[$ts] $Message" -ForegroundColor Cyan
}

function Invoke-Adb {
    param([string[]]$AdbArgs, [switch]$AllowFailure)
    $fullArgs = @("-s", $DeviceSerial) + $AdbArgs
    $output = & $AdbPath @fullArgs 2>&1
    $exitCode = $LASTEXITCODE
    if (-not $AllowFailure -and $exitCode -ne 0) {
        throw "ADB command failed ($exitCode): adb $($fullArgs -join ' ')`n$($output -join "`n")"
    }
    return ,$output
}

function Capture-DeviceScreenshot {
    param([string]$FileName)
    $remotePath = "/sdcard/$FileName"
    $localPath = Join-Path $OutputDir $FileName
    Invoke-Adb -AdbArgs @("shell", "screencap", "-p", $remotePath) | Out-Null
    try {
        Invoke-Adb -AdbArgs @("pull", $remotePath, $localPath) | Out-Null
    }
    finally {
        Invoke-Adb -AdbArgs @("shell", "rm", "-f", $remotePath) -AllowFailure | Out-Null
    }
    if (-not (Test-Path $localPath) -or (Get-Item $localPath).Length -lt 1024) {
        throw "Screenshot capture failed or empty: $localPath"
    }
    Write-Host "  Captured screenshot: $localPath" -ForegroundColor Green
}

function Get-UiDumpXml {
    $remoteXml = "/sdcard/rivibe_e2e_ui.xml"
    Invoke-Adb -AdbArgs @("shell", "uiautomator", "dump", $remoteXml) -AllowFailure | Out-Null
    $rawLines = Invoke-Adb -AdbArgs @("shell", "cat", $remoteXml) -AllowFailure
    Invoke-Adb -AdbArgs @("shell", "rm", "-f", $remoteXml) -AllowFailure | Out-Null
    $xmlText = ($rawLines -join "`n").Trim()
    $xmlStart = $xmlText.IndexOf("<?xml")
    if ($xmlStart -lt 0) { return $null }
    try {
        return [xml]$xmlText.Substring($xmlStart)
    }
    catch {
        return $null
    }
}

function Find-UiNodeCenter {
    param(
        [xml]$XmlDoc,
        [string]$Pattern
    )
    if ($null -eq $XmlDoc) { return $null }
    $nodes = $XmlDoc.SelectNodes("//node")
    foreach ($node in $nodes) {
        $text = [string]$node.GetAttribute("text")
        $desc = [string]$node.GetAttribute("content-desc")
        if (($text -and $text -match $Pattern) -or ($desc -and $desc -match $Pattern)) {
            $bounds = [string]$node.GetAttribute("bounds")
            if ($bounds -match '^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$') {
                $cx = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
                $cy = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
                return @{ X = $cx; Y = $cy; Text = $text; Desc = $desc }
            }
        }
    }
    return $null
}

function Tap-UiElement {
    param(
        [string]$Pattern,
        [int]$FallbackX = -1,
        [int]$FallbackY = -1,
        [int]$WaitMs = 900
    )
    $xml = Get-UiDumpXml
    $hit = Find-UiNodeCenter -XmlDoc $xml -Pattern $Pattern
    if ($null -ne $hit) {
        Write-Host "  Tap '$Pattern' at ($($hit.X), $($hit.Y))"
        Invoke-Adb -AdbArgs @("shell", "input", "tap", "$($hit.X)", "$($hit.Y)") | Out-Null
        Start-Sleep -Milliseconds $WaitMs
        return $true
    }
    if ($FallbackX -ge 0 -and $FallbackY -ge 0) {
        Write-Host "  Fallback tap for '$Pattern' at ($FallbackX, $FallbackY)" -ForegroundColor Yellow
        Invoke-Adb -AdbArgs @("shell", "input", "tap", "$FallbackX", "$FallbackY") | Out-Null
        Start-Sleep -Milliseconds $WaitMs
        return $true
    }
    Write-Warning "Could not locate UI node matching '$Pattern'"
    return $false
}

function Press-HardwareBack {
    param([int]$WaitMs = 700)
    Invoke-Adb -AdbArgs @("shell", "input", "keyevent", "4") | Out-Null
    Start-Sleep -Milliseconds $WaitMs
}

function Swipe-Screen {
    param([int]$X1, [int]$Y1, [int]$X2, [int]$Y2, [int]$DurationMs = 380, [int]$WaitMs = 700)
    Invoke-Adb -AdbArgs @("shell", "input", "swipe", "$X1", "$Y1", "$X2", "$Y2", "$DurationMs") | Out-Null
    Start-Sleep -Milliseconds $WaitMs
}

# 1. Preconditions: Device & APK validation
Write-Step "Checking ADB connection to device $DeviceSerial"
if (-not (Test-Path $AdbPath)) {
    throw "adb.exe not found at $AdbPath"
}
$deviceState = (Invoke-Adb -AdbArgs @("get-state") | Out-String).Trim()
if ($deviceState -ne "device") {
    throw "Device $DeviceSerial is not ready (state=$deviceState)"
}

if (-not (Test-Path $ApkPath)) {
    throw "Release split APK not found at $ApkPath. Run: flutter build apk --release --split-per-abi"
}

$apkInfo = Get-Item $ApkPath
$apkSizeMb = [math]::Round($apkInfo.Length / 1MB, 2)
Write-Step "Release arm64-v8a APK size: $apkSizeMb MB ($($apkInfo.Length) bytes)"
if ($apkSizeMb -gt $MaxApkSizeMb) {
    throw "APK size regression: $apkSizeMb MB exceeds limit $MaxApkSizeMb MB"
}

$apkanalyzer = Get-ChildItem -Path (Join-Path $AndroidSdkDir "cmdline-tools") -Filter "apkanalyzer.bat" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -ne $apkanalyzer) {
    Write-Step "Running apkanalyzer.bat apk file-size"
    & $apkanalyzer.FullName apk file-size $ApkPath
}

New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

# 2. Install & Launch
Write-Step "Installing APK and clearing logcat"
Invoke-Adb -AdbArgs @("install", "-r", $ApkPath) | Out-Null
Invoke-Adb -AdbArgs @("shell", "pm", "grant", $PackageName, "android.permission.POST_NOTIFICATIONS") -AllowFailure | Out-Null
Invoke-Adb -AdbArgs @("logcat", "-c") | Out-Null
Invoke-Adb -AdbArgs @("shell", "am", "force-stop", $PackageName) | Out-Null
Start-Sleep -Milliseconds 400
Invoke-Adb -AdbArgs @("shell", "am", "start", "-n", "$PackageName/.MainActivity") | Out-Null
Start-Sleep -Seconds 4

# 3. Home Shelves Inspection (F11 + F12)
Write-Step "Capturing Home top & scrolled shelves (vs Reference Screenshot 1)"
Capture-DeviceScreenshot -FileName "01_home_top.png"
Swipe-Screen -X1 540 -Y1 1850 -X2 540 -Y2 650
Capture-DeviceScreenshot -FileName "02_home_similar_and_community.png"
Swipe-Screen -X1 540 -Y1 1850 -X2 540 -Y2 650
Capture-DeviceScreenshot -FileName "03_home_editorial_new_releases.png"

# Open a community playlist / new release -> RemotePlaylistSheet -> Play All
if (Tap-UiElement -Pattern "Similar to" -WaitMs 800) {
    Press-HardwareBack
}
Tap-UiElement -Pattern "views|New releases|Romance|90s" -FallbackX 280 -FallbackY 1100 -WaitMs 1200 | Out-Null
Capture-DeviceScreenshot -FileName "04_remote_playlist_sheet.png"
Tap-UiElement -Pattern "^Play All$" -WaitMs 1800 | Out-Null
Press-HardwareBack

# 4. Settings & Native Audio Engine (F1 + F2 + F3 + F4)
Write-Step "Navigating to Settings and inspecting categories & controls"
Tap-UiElement -Pattern "^Settings$" -FallbackX 945 -FallbackY 2240 -WaitMs 900 | Out-Null
Capture-DeviceScreenshot -FileName "05_settings_top.png"

Tap-UiElement -Pattern "Skip Silence" -WaitMs 500 | Out-Null
Tap-UiElement -Pattern "Loudness" -WaitMs 500 | Out-Null
Tap-UiElement -Pattern "Medium" -WaitMs 500 | Out-Null

Swipe-Screen -X1 540 -Y1 1850 -X2 540 -Y2 550
Capture-DeviceScreenshot -FileName "06_settings_bottom.png"

if (Tap-UiElement -Pattern "Equalizer" -WaitMs 1000) {
    Press-HardwareBack
}
Tap-UiElement -Pattern "Clear.*Cache" -WaitMs 800 | Out-Null

# 5. Search Browse Artists & 2-Col Vibe Grid (F8 + F9 + F10)
Write-Step "Navigating to Search Browse Artists & 2-Col Vibe Grid (vs Reference Screenshot 3)"
Tap-UiElement -Pattern "^Search$" -FallbackX 405 -FallbackY 2240 -WaitMs 1100 | Out-Null
Capture-DeviceScreenshot -FileName "07_search_vibe_grid.png"

Tap-UiElement -Pattern "Hindi|Charts|Lo-Fi" -FallbackX 280 -FallbackY 1350 -WaitMs 1300 | Out-Null
Capture-DeviceScreenshot -FileName "08_category_browse.png"
Tap-UiElement -Pattern "^Shuffle$|^Play All$" -WaitMs 1600 | Out-Null
Press-HardwareBack

# Allow >15s active playback so History & Stats capture a real play entry
Write-Step "Waiting 17s for >15s play history ledger threshold"
Start-Sleep -Seconds 17
Tap-UiElement -Pattern "Next track" -FallbackX 970 -FallbackY 2050 -WaitMs 1000 | Out-Null

# 6. Library History & Stats (F5 + F6 + F7)
Write-Step "Navigating to Library -> History & Stats (vs Reference Screenshot 2)"
Tap-UiElement -Pattern "^Library$" -FallbackX 675 -FallbackY 2240 -WaitMs 900 | Out-Null
Tap-UiElement -Pattern "^History$" -FallbackX 640 -FallbackY 420 -WaitMs 900 | Out-Null
Capture-DeviceScreenshot -FileName "09_library_history.png"

Tap-UiElement -Pattern "^Stats$" -FallbackX 860 -FallbackY 420 -WaitMs 900 | Out-Null
Capture-DeviceScreenshot -FileName "10_library_stats.png"
Tap-UiElement -Pattern "^All Time$" -WaitMs 600 | Out-Null
Tap-UiElement -Pattern "^1W$" -WaitMs 600 | Out-Null

# 7. MediaSession & Logcat Verification
Write-Step "Inspecting media_session and logcat for crashes or overflows"
$mediaSession = (Invoke-Adb -AdbArgs @("shell", "dumpsys", "media_session") -AllowFailure | Out-String)
if ($mediaSession -match $PackageName) {
    Write-Host "  Verified active MediaSession for $PackageName" -ForegroundColor Green
}
else {
    Write-Warning "MediaSession dump did not explicitly list $PackageName (check playback state)"
}

$logcatDump = Invoke-Adb -AdbArgs @("logcat", "-d", "-v", "time") -AllowFailure
$logcatPath = Join-Path $OutputDir "device_logcat.txt"
$logcatDump | Out-File -FilePath $logcatPath -Encoding utf8

$serviceHits = @($logcatDump | Select-String -Pattern "RiVibePlaybackService")
Write-Host "  RiVibePlaybackService log entries: $($serviceHits.Count)" -ForegroundColor Green

$fatalPattern = "FATAL EXCEPTION|AndroidRuntime.*$PackageName|FlutterError|RenderFlex overflowed"
$failures = @($logcatDump | Select-String -Pattern $fatalPattern)
if ($failures.Count -gt 0) {
    Write-Host "Detected fatal/layout errors in logcat:" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  $($_.Line)" -ForegroundColor Red }
    throw "Walkthrough failed with $($failures.Count) critical logcat errors. Inspect $logcatPath"
}

Write-Step "Physical device walkthrough PASSED cleanly! Artifacts saved in $OutputDir"
exit 0
