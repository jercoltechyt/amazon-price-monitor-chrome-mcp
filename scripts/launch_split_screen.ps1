<#
.SYNOPSIS
    Launches the 50/50 split-screen workspace on Windows 11:
    - Left half (0,0 -> 960x1040): Real Google Chrome (English UI, clean profile, CDP port 9222)
    - Right half (960,0 -> 960x1040): Dark Editorial Realtime Dashboard (chrome --app=http://127.0.0.1:3000)

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1
    powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1 -KeepAlive
    powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1 -DemoReplay
#>
[CmdletBinding()]
param(
    [int]$Port = 3000,
    [int]$DebugPort = 9222,
    [string]$StartUrl = "https://www.amazon.com/dp/B0863TXGM3",
    [switch]$DemoReplay,
    [switch]$KeepAlive,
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

$PyCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $PyCmd) {
    throw "Python executable was not found on PATH."
}
$PyExe = $PyCmd.Source

$LeftProfile  = Join-Path $RepoRoot "chrome_amazon_profile"
$RightProfile = Join-Path $RepoRoot "chrome_dashboard_profile"

if ($DryRun) {
    Write-Output "DRY_RUN_OK: Chrome=$ChromeExe | Python=$PyExe | Dashboard=$DashboardUrl | DebugPort=$DebugPort"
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
    $pyArgs = @("`"$ServerScript`"", "--host", "127.0.0.1", "--port", "$Port")
    if ($DemoReplay) { $pyArgs += "--demo-replay" }
    Start-Process -FilePath $PyExe -ArgumentList $pyArgs -WorkingDirectory $RepoRoot -WindowStyle Hidden
    for ($w = 0; $w -lt 25; $w++) {
        Start-Sleep -Milliseconds 150
        try {
            $t2 = New-Object System.Net.Sockets.TcpClient
            $t2.Connect("127.0.0.1", $Port)
            $t2.Close()
            break
        } catch {}
    }
}

# 2. Compute primary screen working area (1080p -> 960px left + 960px right)
Add-Type -AssemblyName System.Windows.Forms
$work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$halfW = [int][Math]::Floor($work.Width / 2)
$fullH = [int]$work.Height

# Win32 window positioning & foreground helper for pixel-accurate 50/50 split on Windows 11
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class SplitWin32 {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    public static long[] GetVisibleChromeHwndIds() {
        var result = new List<long>();
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd)) return true;
            var sb = new StringBuilder(256);
            GetClassName(hWnd, sb, sb.Capacity);
            if (sb.ToString() == "Chrome_WidgetWin_1") {
                result.Add(hWnd.ToInt64());
            }
            return true;
        }, IntPtr.Zero);
        return result.ToArray();
    }

    public static void SnapAndBringToFront(long hWndId, int x, int y, int w, int h) {
        if (hWndId == 0) return;
        IntPtr hWnd = new IntPtr(hWndId);
        IntPtr HWND_TOPMOST = new IntPtr(-1);
        IntPtr HWND_NOTOPMOST = new IntPtr(-2);
        uint SWP_SHOWWINDOW = 0x0040;
        ShowWindow(hWnd, 9); // SW_RESTORE
        SetWindowPos(hWnd, HWND_TOPMOST, x, y, w, h, SWP_SHOWWINDOW);
        SetWindowPos(hWnd, HWND_NOTOPMOST, x, y, w, h, SWP_SHOWWINDOW);
        MoveWindow(hWnd, x, y, w, h, true);
        SetForegroundWindow(hWnd);
    }
}
"@

function Wait-ForNewChromeWindow {
    param(
        [long[]]$ExistingIds,
        [int]$X, [int]$Y, [int]$W, [int]$H
    )
    $existingSet = @{}
    if ($ExistingIds) {
        foreach ($id in $ExistingIds) { $existingSet[$id] = $true }
    }
    for ($i = 0; $i -lt 50; $i++) {
        $current = [SplitWin32]::GetVisibleChromeHwndIds()
        foreach ($id in $current) {
            if (-not $existingSet.ContainsKey($id)) {
                Start-Sleep -Milliseconds 250
                [SplitWin32]::SnapAndBringToFront($id, $X, $Y, $W, $H)
                return $id
            }
        }
        Start-Sleep -Milliseconds 150
    }
    return 0L
}

New-Item -ItemType Directory -Force -Path $LeftProfile  | Out-Null
New-Item -ItemType Directory -Force -Path $RightProfile | Out-Null

# 3. Left window: Real Chrome with clean English profile & CDP enabled
[long[]]$beforeLeft = [SplitWin32]::GetVisibleChromeHwndIds()
$leftArgs = @(
    "--user-data-dir=`"$LeftProfile`"",
    "--remote-debugging-port=$DebugPort",
    "--lang=en-US",
    "--no-first-run",
    "--no-default-browser-check",
    "--new-window",
    "--window-position=$($work.X),$($work.Y)",
    "--window-size=$halfW,$fullH",
    $StartUrl
)
Start-Process -FilePath $ChromeExe -ArgumentList $leftArgs -WindowStyle Normal | Out-Null
[long]$leftId = Wait-ForNewChromeWindow -ExistingIds $beforeLeft -X $work.X -Y $work.Y -W $halfW -H $fullH

# 4. Right window: Chrome App Mode pointing at localhost:3000 Realtime Dashboard
[long[]]$beforeRight = [SplitWin32]::GetVisibleChromeHwndIds()
$rightArgs = @(
    "--user-data-dir=`"$RightProfile`"",
    "--app=$DashboardUrl",
    "--lang=en-US",
    "--no-first-run",
    "--no-default-browser-check",
    "--window-position=$($work.X + $halfW),$($work.Y)",
    "--window-size=$halfW,$fullH"
)
Start-Process -FilePath $ChromeExe -ArgumentList $rightArgs -WindowStyle Normal | Out-Null
[long]$rightId = Wait-ForNewChromeWindow -ExistingIds $beforeRight -X ($work.X + $halfW) -Y $work.Y -W $halfW -H $fullH

# Re-assert both side by side cleanly on top
[SplitWin32]::SnapAndBringToFront($leftId,  $work.X,            $work.Y, $halfW, $fullH)
[SplitWin32]::SnapAndBringToFront($rightId, ($work.X + $halfW), $work.Y, $halfW, $fullH)

Write-Output "SPLIT_SCREEN_READY: Left=Chrome(CDP:$DebugPort,HWND:$leftId) | Right=$DashboardUrl(HWND:$rightId)"

if ($KeepAlive) {
    Write-Output "KEEP_ALIVE_ACTIVE: Holding split-screen session open for MCP agent."
    while ($true) {
        Start-Sleep -Seconds 5
    }
}
