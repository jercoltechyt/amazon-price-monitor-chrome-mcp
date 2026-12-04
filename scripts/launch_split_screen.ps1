<#
.SYNOPSIS
    Launches the 50/50 split-screen workspace on Windows 11:
    - Left half (0,0 -> 960x1040): Real Google Chrome (English UI, clean profile, CDP port 9222)
    - Right half (960,0 -> 960x1040): Dark Editorial Realtime Dashboard (chrome --app=http://127.0.0.1:3000)

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1
    powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1 -DemoReplay
#>
[CmdletBinding()]
param(
    [int]$Port = 3000,
    [int]$DebugPort = 9222,
    [string]$StartUrl = "https://www.amazon.com/dp/B09HM94VDS",
    [switch]$DemoReplay,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$ServerScript = Join-Path $RepoRoot "dashboard\server.py"
$DashboardUrl = "http://127.0.0.1:$Port"

$ChromeCandidates = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
    "$env:LocalAppData\Google\Chrome\Application\chrome.exe"
)
$ChromeExe = $ChromeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $ChromeExe) {
    throw "Google Chrome executable was not found in standard Program Files paths."
}

$LeftProfile  = Join-Path $RepoRoot "chrome_amazon_profile"
$RightProfile = Join-Path $RepoRoot "chrome_dashboard_profile"

if ($DryRun) {
    Write-Output "DRY_RUN_OK: Chrome=$ChromeExe | Dashboard=$DashboardUrl | DebugPort=$DebugPort"
    exit 0
}

# 1. Start local Python dashboard server if port is not already listening
$portOpen = $false
try {
    $tcp = New-Object System.Net.Sockets.TcpClient
    $tcp.Connect("127.0.0.1", $Port)
    $portOpen = $true
    $tcp.Close()
} catch {
    $portOpen = $false
}

if (-not $portOpen) {
    $pyArgs = @($ServerScript, "--host", "127.0.0.1", "--port", "$Port")
    if ($DemoReplay) { $pyArgs += "--demo-replay" }
    Start-Process -FilePath "python" -ArgumentList $pyArgs -WindowStyle Hidden
    Start-Sleep -Milliseconds 700
}

# 2. Compute primary screen working area (1080p -> 960px left + 960px right)
Add-Type -AssemblyName System.Windows.Forms
$work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$halfW = [int][Math]::Floor($work.Width / 2)
$fullH = [int]$work.Height

# Win32 window positioning helper for pixel-accurate 50/50 split on Windows 11
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class SplitWin32 {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@

function Wait-And-SnapWindow {
    param(
        [System.Diagnostics.Process]$Process,
        [int]$X, [int]$Y, [int]$W, [int]$H
    )
    for ($i = 0; $i -lt 30; $i++) {
        $Process.Refresh()
        if ($Process.MainWindowHandle -ne [IntPtr]::Zero) {
            [SplitWin32]::ShowWindow($Process.MainWindowHandle, 9) | Out-Null
            [SplitWin32]::MoveWindow($Process.MainWindowHandle, $X, $Y, $W, $H, $true) | Out-Null
            return $true
        }
        Start-Sleep -Milliseconds 150
    }
    return $false
}

New-Item -ItemType Directory -Force -Path $LeftProfile  | Out-Null
New-Item -ItemType Directory -Force -Path $RightProfile | Out-Null

# 3. Left window: Real Chrome with clean English profile & CDP enabled
$leftArgs = @(
    "--user-data-dir=$LeftProfile",
    "--remote-debugging-port=$DebugPort",
    "--lang=en-US",
    "--no-first-run",
    "--no-default-browser-check",
    "--window-position=$($work.X),$($work.Y)",
    "--window-size=$halfW,$fullH",
    $StartUrl
)
$leftProc = Start-Process -FilePath $ChromeExe -ArgumentList $leftArgs -PassThru

# 4. Right window: Chrome App Mode pointing at localhost:3000 Realtime Dashboard
$rightArgs = @(
    "--user-data-dir=$RightProfile",
    "--app=$DashboardUrl",
    "--lang=en-US",
    "--no-first-run",
    "--no-default-browser-check",
    "--window-position=$($work.X + $halfW),$($work.Y)",
    "--window-size=$halfW,$fullH"
)
$rightProc = Start-Process -FilePath $ChromeExe -ArgumentList $rightArgs -PassThru

Wait-And-SnapWindow -Process $leftProc  -X $work.X            -Y $work.Y -W $halfW -H $fullH | Out-Null
Wait-And-SnapWindow -Process $rightProc -X ($work.X + $halfW) -Y $work.Y -W $halfW -H $fullH | Out-Null

Write-Output "SPLIT_SCREEN_READY: Left=Chrome(CDP:$DebugPort) | Right=$DashboardUrl"
