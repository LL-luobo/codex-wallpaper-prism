# Opt-in desktop smoke test. Two brief solid-color tints appear over Codex.
# No mouse or keyboard input is generated. No screenshots are saved.
[CmdletBinding()]
param([switch]$RequireVisibleSamples)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Run this test with powershell.exe -STA.'
}

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Drawing
Add-Type -Path (Join-Path $root 'src/PrismNative.cs')
. (Join-Path $root 'src/PrismWallpaper.ps1')
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;

public static class PrismDisplayProbe {
    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    public static string ForegroundProcess() {
        uint pid;
        var handle = GetForegroundWindow();
        GetWindowThreadProcessId(handle, out pid);
        try {
            using (var p = System.Diagnostics.Process.GetProcessById((int)pid))
                return String.Format("{0} (PID {1}, HWND {2})", p.ProcessName, pid, handle);
        } catch { return String.Format("PID {0}, HWND {1}", pid, handle); }
    }
    [DllImport("user32")] private static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32")] private static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32")] private static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32", EntryPoint="GetWindowLongW")] public static extern int ExStyle(IntPtr window, int index);
    [DllImport("user32")] private static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32")] private static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("gdi32")] private static extern bool BitBlt(IntPtr dest, int x, int y, int width, int height,
        IntPtr source, int sourceX, int sourceY, uint operation);

    public static bool HitsTarget(Point point, IntPtr target) {
        return GetAncestor(WindowFromPoint(point), 2) == target;
    }
    public static Point[] VisiblePoints(IntPtr target) {
        RECT r;
        var points = new List<Point>();
        if (!GetWindowRect(target, out r)) return points.ToArray();
        // Interior locations avoid rounded corners, taskbar, and resize chrome.
        foreach (int y in new int[] { 2, 5, 8 }) {
            foreach (int x in new int[] { 2, 5, 8 }) {
                var p = new Point(r.Left + (r.Right-r.Left)*x/10, r.Top + (r.Bottom-r.Top)*y/10);
                if (HitsTarget(p, target)) points.Add(p);
            }
        }
        return points.ToArray();
    }
    // Only the mean red-minus-blue channel difference leaves this function.
    public static double ColorMetric(Point[] points, IntPtr target) {
        double total = 0;
        using (var pixel = new Bitmap(1,1)) {
            using (var g = Graphics.FromImage(pixel)) {
                var screen = GetDC(IntPtr.Zero);
                if (screen == IntPtr.Zero) throw new Exception("Screen sampling is unavailable.");
                try {
                    foreach (var p in points) {
                        if (!HitsTarget(p, target)) throw new Exception("The sample no longer hit Codex.");
                        var dest = g.GetHdc();
                        try {
                            // CopyFromScreen's underlying GDI operation with layered windows included.
                            if (!BitBlt(dest, 0, 0, 1, 1, screen, p.X, p.Y, 0x40CC0020))
                                throw new Exception("GDI could not sample a pixel.");
                        } finally { g.ReleaseHdc(dest); }
                        var c = pixel.GetPixel(0,0);
                        total += c.R-c.B;
                    }
                } finally { ReleaseDC(IntPtr.Zero, screen); }
            }
        }
        return total / points.Length;
    }
}
'@

function Wait-PrismPaint([int]$Milliseconds = 230) {
    $frame = New-Object Windows.Threading.DispatcherFrame
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds($Milliseconds)
    $timer.add_Tick({ $timer.Stop(); $frame.Continue = $false }.GetNewClosure())
    $timer.Start()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Stop-PrismProbe([string]$Reason) {
    if ($RequireVisibleSamples) { throw $Reason }
    Write-Output "SKIP: $Reason"
}

function Assert-PrismForeground([IntPtr]$Expected, [string]$Phase) {
    if ([PrismDisplayProbe]::GetForegroundWindow() -ne $Expected) {
        throw "Foreground changed after $Phase to $([PrismDisplayProbe]::ForegroundProcess())."
    }
}

$target = [CodexPrism.PrismWindowSession]::FindTarget()
if ($target -eq [IntPtr]::Zero) {
    Stop-PrismProbe 'No visible Codex desktop window was detected on this desktop.'
    return
}
$foreground = [PrismDisplayProbe]::GetForegroundWindow()
$points = [PrismDisplayProbe]::VisiblePoints($target)
if ($points.Length -lt 3) {
    Stop-PrismProbe 'At least three interior points must already hit Codex. Make more of the app visible before running the test.'
    return
}

$wall = $null
$session = $null
try {
    $wall = New-PrismWallpaper
    $wall.Window.WindowStartupLocation = 'Manual'
    $wall.Window.Left = -30000
    $wall.Window.Top = -30000
    $probePaint = New-Object Windows.Controls.Border
    $probePaint.Background = [Windows.Media.Brushes]::Red
    $wall.Window.Content = $probePaint
    $wall.Window.Show()
    Assert-PrismForeground $foreground 'showing the non-activating wallpaper window'
    $helper = [Windows.Interop.WindowInteropHelper]::new($wall.Window)
    $overlay = $helper.Handle
    $targetStyle = [PrismDisplayProbe]::ExStyle($target, -20)
    $baseline = [PrismDisplayProbe]::ColorMetric($points, $target)
    $opacityWindow = $wall.Window
    $setAlpha = [Action[double]]{ param($alpha) $opacityWindow.Opacity = $alpha }.GetNewClosure()
    $session = [CodexPrism.PrismWindowSession]::new($overlay, $setAlpha)
    Assert-PrismForeground $foreground 'creating the native session'
    $tickStatus = $session.Tick(64)
    Wait-PrismPaint
    if (-not $session.Active -or $session.TargetHandle -ne $target) { throw "The overlay did not attach to the original window ($tickStatus)." }
    Assert-PrismForeground $foreground 'attaching the overlay'
    $overlayStyle = [PrismDisplayProbe]::ExStyle($overlay, -20)
    $required = 0x08000000 -bor 0x80000 -bor 0x20 # NOACTIVATE, LAYERED, TRANSPARENT
    if (($overlayStyle -band $required) -ne $required) { throw 'The overlay lacks the expected non-activating, click-through window styles.' }
    $red = [PrismDisplayProbe]::ColorMetric($points, $target)
    $probePaint.Background = [Windows.Media.Brushes]::Blue
    Wait-PrismPaint
    $blue = [PrismDisplayProbe]::ColorMetric($points, $target)
    Assert-PrismForeground $foreground 'rendering the overlay'
    if ($red - $blue -lt 45) { throw "The two wallpaper colors failed to produce a visible composited change (delta $([int]($red - $blue)))." }
} finally {
    try { if ($session) { $session.Dispose() } }
    finally { if ($wall) { Close-PrismWallpaper -Wallpaper $wall } }
}
Wait-PrismPaint
if ([PrismDisplayProbe]::ExStyle($target, -20) -ne $targetStyle) { throw 'Codex window styles changed after cleanup.' }
$restored = [PrismDisplayProbe]::ColorMetric($points, $target)
if ([Math]::Abs($restored - $baseline) -gt 35) { throw 'Appearance did not return close to baseline. Re-run with a stationary Codex window.' }
Write-Output ('PASS: real Codex compositing, click-through hit tests, unchanged focus, and cleanup ({0} pixels, color delta {1}).' -f $points.Length,[int]($red-$blue))
