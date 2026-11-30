# Windows PowerShell 5.1. -Live briefly moves the unmaximized Codex window and checks
# its installed wallpaper renderer from another process. The default uses two test windows.
[CmdletBinding()]
param([switch]$Live, [switch]$MeasureOnly, [switch]$WithSettings)
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
Add-Type -AssemblyName PresentationFramework, WindowsBase
Add-Type -Path (Join-Path $src 'PrismWindowMotion.cs') -ReferencedAssemblies ([Windows.Threading.Dispatcher].Assembly.Location)
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class MotionProbe {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    private delegate bool EnumProc(IntPtr hwnd, IntPtr arg);
    [DllImport("user32")] private static extern bool EnumWindows(EnumProc cb, IntPtr arg);
    [DllImport("user32", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder s, int count);
    [DllImport("user32")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32")] public static extern bool IsZoomed(IntPtr hwnd);
    [DllImport("user32")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("dwmapi", EntryPoint="DwmGetWindowAttribute")] private static extern int GetCloak(IntPtr hwnd, int attr, out int value, int size);
    public static bool Hidden(IntPtr hwnd) {
        int cloak;
        return !IsWindowVisible(hwnd) || (GetCloak(hwnd,14,out cloak,4)==0 && cloak!=0);
    }
    [DllImport("user32")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect r);
    [DllImport("user32")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("dwmapi")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out Rect r, int size);
    public static IntPtr OwnedWindow(uint pid,string title) {
        IntPtr found=IntPtr.Zero;
        EnumWindows(delegate(IntPtr hwnd, IntPtr arg) {
            uint owner; GetWindowThreadProcessId(hwnd, out owner);
            if(owner != pid) return true;
            var name=new StringBuilder(80); GetWindowText(hwnd,name,name.Capacity);
            if(name.ToString() != title) return true;
            found=hwnd; return false;
        },IntPtr.Zero);
        return found;
    }
    public static Rect Bounds(IntPtr hwnd, bool frame) {
        Rect r;
        if(frame ? DwmGetWindowAttribute(hwnd,9,out r,16)!=0 : !GetWindowRect(hwnd,out r))
            throw new InvalidOperationException("Window bounds are unavailable.");
        return r;
    }
    public static void Move(IntPtr hwnd,int x,int y) {
        if(!SetWindowPos(hwnd,IntPtr.Zero,x,y,0,0,0x215))
            throw new InvalidOperationException("Test window did not move.");
    }
}
'@
function Pump-MotionMessages {
    $frame = [Windows.Threading.DispatcherFrame]::new()
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
        [Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{ $frame.Continue = $false }.GetNewClosure())
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}
$sample = $mirror = $watcher = $origin = $null
$lastX = $lastY = $null
$prevDpi = [MotionProbe]::SetThreadDpiAwarenessContext([IntPtr](-4))
try {
    if ($Live) {
        . (Join-Path $src 'PrismCommands.ps1')
        Add-Type -Path (Join-Path $src 'PrismNative.cs')
        $target = [CodexPrism.PrismWindowSession]::FindTarget()
        if ($target -eq [IntPtr]::Zero -or [MotionProbe]::IsZoomed($target)) {
            throw 'Live check requires a visible, unmaximized Codex window.'
        }
        $state = Send-PrismCommand @{action='Status'}
        if (-not $state.visible) { throw 'Live check requires the Prism wallpaper to be visible.' }
        $overlay = [MotionProbe]::OwnedWindow($state.processId,'Prism Wallpaper')
        if ($overlay -eq [IntPtr]::Zero) { throw 'The running wallpaper HWND is missing.' }
        if ($WithSettings) {
            if (-not ($state.dockVisible -and $state.settingsVisible)) { throw 'Open Prism settings to measure the flyout and launcher.' }
            Add-Type -Path (Join-Path $src 'PrismDockNative.cs')
            $chipTitle = 'Prism ' + [char]0x58c1 + [char]0x7eb8 + [char]0x5165 + [char]0x53e3
            $chipHandle = [MotionProbe]::OwnedWindow($state.processId,$chipTitle)
            $panelHandle = [MotionProbe]::OwnedWindow($state.processId,'Codex Wallpaper Prism')
        }
    } else {
        $sample = [Windows.Window]::new()
        $mirror = [Windows.Window]::new()
        foreach ($w in $sample,$mirror) {
            $w.WindowStyle='None'; $w.ResizeMode='NoResize'; $w.ShowActivated=$false
            $w.ShowInTaskbar=$false; $w.Width=250; $w.Height=140
            $w.WindowStartupLocation='Manual'; $w.Left=160; $w.Top=120; $w.Show()
        }
        $target = [Windows.Interop.WindowInteropHelper]::new($sample).Handle
        $overlay = [Windows.Interop.WindowInteropHelper]::new($mirror).Handle
        $driver = @{ Watcher=$null; Attempts=0; ExposedEarly=$false }
        $watcher = [CodexPrism.PrismWindowMotion]::new([Action]{
            if ($driver.Watcher.SuppressSurfaces) { return }
            $bounds = [MotionProbe]::Bounds($target,$true)
            if ($driver.Attempts -lt 3) {
                $driver.Attempts++
                if (-not [MotionProbe]::Hidden($overlay)) { $driver.ExposedEarly = $true }
                # A failed or incomplete layout must be retried underneath the cloak.
                if ($driver.Attempts -eq 1) { throw 'Test layout interrupted.' }
                if ($driver.Attempts -eq 2) { [MotionProbe]::Move($overlay,$bounds.Left + 4,$bounds.Top); return }
            }
            [MotionProbe]::Move($overlay,$bounds.Left,$bounds.Top)
        }.GetNewClosure(), [IntPtr[]]@($overlay))
        $driver.Watcher = $watcher
        $watcher.Watch($target)
    }
    $origin = [MotionProbe]::Bounds($target,$false)
    $lastX = $origin.Left; $lastY = $origin.Top
    $times = @()
    $hideTimes = @()
    foreach ($step in 1..24) {
        $before = [MotionProbe]::Bounds($target,$false)
        if ($lastX -ne $before.Left -or $lastY -ne $before.Top) { throw 'Another move started; releasing the window.' }
        $oldFrame = [MotionProbe]::Bounds($target,$true)
        $lastX = $origin.Left + $(if ($step -le 12) { 2 * $step } else { 2 * (24 - $step) })
        $lastY = $origin.Top + ($step % 2) * 2
        $clock = [Diagnostics.Stopwatch]::StartNew()
        [MotionProbe]::Move($target,$lastX,$lastY)
        $expectedX = $oldFrame.Left + $lastX - $before.Left
        $expectedY = $oldFrame.Top + $lastY - $before.Top
        $aligned = $false
        $firstHidden = $null
        do {
            $hidden = [MotionProbe]::Hidden($overlay)
            if ($hidden -and $null -eq $firstHidden) { $firstHidden = $clock.Elapsed.TotalMilliseconds }
            $actual = [MotionProbe]::Bounds($overlay,$false)
            $aligned = -not $hidden -and $actual.Left -eq $expectedX -and $actual.Top -eq $expectedY
            if ($aligned -and $Live -and $WithSettings) {
                $layout = [CodexPrism.PrismDockNative]::GetLayout($target,$false)
                $panelRect = [MotionProbe]::Bounds($panelHandle,$false)
                $chipRect = [MotionProbe]::Bounds($chipHandle,$false)
                $aligned = $layout.HasChip -and $chipRect.Left -eq $layout.Chip.Left -and $chipRect.Top -eq $layout.Chip.Top -and
                    $panelRect.Left -eq $layout.Panel.Left -and $panelRect.Top -eq $layout.Panel.Top
            }
            if ($aligned) { break }
            Pump-MotionMessages
            [Threading.Thread]::Sleep(1)
        } while ($clock.ElapsedMilliseconds -lt 750)
        if (-not $aligned) {
            $frameBounds = [MotionProbe]::Bounds($target,$true)
            throw "Step $step expected ($expectedX,$expectedY), host frame ($($frameBounds.Left),$($frameBounds.Top)), wallpaper ($($actual.Left),$($actual.Top))."
        }
        $times += $clock.Elapsed.TotalMilliseconds
        if ($null -ne $firstHidden) { $hideTimes += $firstHidden }
        if ($watcher) { $watcher.Watch($target) }
    }
    $sorted = @($times | Sort-Object)
    $median = $sorted[[int]($sorted.Count/2)]
    if (-not $Live -and ($driver.Attempts -ne 3 -or $driver.ExposedEarly)) {
        throw 'The wallpaper was shown before its failed and mispositioned layouts were repaired.'
    }
    if (-not $MeasureOnly -and ($hideTimes.Count -ne $times.Count -or $sorted[22] -gt 320)) {
        throw ('Expected every move to hide then restore at the new bounds; hidden {0}/{1}, p95 restoration {2:N1} ms.' -f $hideTimes.Count,$times.Count,$sorted[22])
    }
    '{0} moves, {1} observed hidden intervals, median restoration {2:N1} ms, p95 {3:N1} ms.' -f $times.Count,$hideTimes.Count,$median,$sorted[22]
} finally {
    if ($origin -and $null -ne $lastX) {
        $current = [MotionProbe]::Bounds($target,$false)
        if ($current.Left -eq $lastX -and $current.Top -eq $lastY) { [MotionProbe]::Move($target,$origin.Left,$origin.Top) }
    }
    if ($watcher) { $watcher.Dispose() }
    if ($mirror) { $mirror.Close() }
    if ($sample) { $sample.Close() }
    if ($prevDpi -ne [IntPtr]::Zero) { [void][MotionProbe]::SetThreadDpiAwarenessContext($prevDpi) }
}
