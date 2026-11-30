# Windows PowerShell 5.1. -Live briefly moves the unmaximized Codex window and checks
# its installed wallpaper renderer from another process. The default uses isolated test windows.
[CmdletBinding()]
param([switch]$Live, [switch]$MeasureOnly, [switch]$WithSettings)
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
Add-Type -AssemblyName PresentationFramework, WindowsBase
Add-Type -Path (Join-Path $src 'PrismWindowMotion.cs') -ReferencedAssemblies ([Windows.Threading.Dispatcher].Assembly.Location)
Add-Type -TypeDefinition @'
using System;
using System.Reflection;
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
    [DllImport("dwmapi", EntryPoint="DwmGetWindowAttribute")] private static extern int GetCloaked(IntPtr hwnd, int attr, out int value, int size);
    public static bool Presented(IntPtr hwnd) {
        int flags;
        return IsWindowVisible(hwnd) && GetCloaked(hwnd, 14, out flags, 4) == 0 && flags == 0;
    }
    [DllImport("user32")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect r);
    [DllImport("user32")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32")] private static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32")] public static extern void NotifyWinEvent(uint kind, IntPtr hwnd, int objectId, int childId);
    public static bool ImmediatelyAbove(IntPtr window, IntPtr below) {
        return GetWindow(below, 3) == window;
    }
    public static bool IsAbove(IntPtr window, IntPtr below) {
        bool found = false;
        EnumWindows(delegate(IntPtr current, IntPtr unused) {
            if (current == window) found = true;
            return !found && current != below;
        }, IntPtr.Zero);
        return found;
    }
    public static void PlaceBehind(IntPtr window, IntPtr above) {
        if (!SetWindowPos(window, above, 0, 0, 0, 0, 0x213))
            throw new InvalidOperationException("Could not reorder the test windows.");
    }
    public static Action BindWallpaperPlacement(object session, IntPtr host) {
        // Use the same native placement as Tick; the signed Codex discovery predicate
        // must never accept a test window as a real desktop app.
        var method = session.GetType().GetMethod("TryPlaceWallpaper", BindingFlags.Instance | BindingFlags.NonPublic);
        var boundsType = method.GetParameters()[1].ParameterType;
        return delegate {
            Rect frame = Bounds(host, true);
            object bounds = Activator.CreateInstance(boundsType);
            boundsType.GetField("Left").SetValue(bounds, frame.Left);
            boundsType.GetField("Top").SetValue(bounds, frame.Top);
            boundsType.GetField("Right").SetValue(bounds, frame.Right);
            boundsType.GetField("Bottom").SetValue(bounds, frame.Bottom);
            if (!(bool)method.Invoke(session, new object[] { host, bounds }))
                throw new InvalidOperationException("The real wallpaper placement did not complete.");
        };
    }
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
$sample = $mirror = $watcher = $origin = $cover = $session = $hook = $null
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
        Add-Type -Path (Join-Path $src 'PrismNative.cs')
        Add-Type -Path (Join-Path $src 'PrismDockNative.cs')
        $sample = [Windows.Window]::new()
        $mirror = [Windows.Window]::new()
        $mirror.AllowsTransparency = $true
        foreach ($w in $sample,$mirror) {
            $w.WindowStyle='None'; $w.ResizeMode='NoResize'; $w.ShowActivated=$false
            $w.ShowInTaskbar=$false; $w.Width=250; $w.Height=140
            $w.WindowStartupLocation='Manual'; $w.Left=160; $w.Top=120; $w.Show()
        }
        $target = [Windows.Interop.WindowInteropHelper]::new($sample).Handle
        $overlay = [Windows.Interop.WindowInteropHelper]::new($mirror).Handle
        [CodexPrism.PrismDockNative]::Prepare($target, $true)
        $session = [CodexPrism.PrismWindowSession]::new($overlay, [Action[double]]{param($alpha) $mirror.Opacity=$alpha}.GetNewClosure())
        $align = [MotionProbe]::BindWallpaperPlacement($session, $target)
        $align.Invoke()
        Pump-MotionMessages
        $messages = @{Visibility=0; Size=0}
        $hook = [Windows.Interop.HwndSourceHook]{
            param($hwnd,$msg,$wp,$lp,[ref]$handled)
            if ($msg -eq 0x18) { $messages.Visibility++ } # WM_SHOWWINDOW
            if ($msg -eq 0x46) { # WM_WINDOWPOSCHANGING
                $flags = [Runtime.InteropServices.Marshal]::ReadInt32($lp, 2 * [IntPtr]::Size + 16)
                if ($flags -band 0xC0) { $messages.Visibility++ } # SWP_SHOWWINDOW or SWP_HIDEWINDOW
                if (-not ($flags -band 1)) { $messages.Size++ }  # SWP_NOSIZE
            }
            return [IntPtr]::Zero
        }.GetNewClosure()
        $source = [Windows.Interop.HwndSource]::FromHwnd($overlay)
        $source.AddHook($hook)
        $watcher = [CodexPrism.PrismWindowMotion]::new($align)
        $watcher.Watch($target)
    }
    $origin = [MotionProbe]::Bounds($target,$false)
    $lastX = $origin.Left; $lastY = $origin.Top
    $times = @()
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
        do {
            if (-not [MotionProbe]::Presented($overlay)) { throw 'Wallpaper disappeared during a window move.' }
            $actual = [MotionProbe]::Bounds($overlay,$false)
            $aligned = $actual.Left -eq $expectedX -and $actual.Top -eq $expectedY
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
        } while ($clock.ElapsedMilliseconds -lt 450)
        if (-not $aligned) {
            $frameBounds = [MotionProbe]::Bounds($target,$true)
            throw "Step $step expected ($expectedX,$expectedY), host frame ($($frameBounds.Left),$($frameBounds.Top)), wallpaper ($($actual.Left),$($actual.Top))."
        }
        $times += $clock.Elapsed.TotalMilliseconds
        if ($watcher) { $watcher.Watch($target) }
    }
    $sorted = @($times | Sort-Object)
    $median = $sorted[[int]($sorted.Count/2)]
    if (-not $MeasureOnly -and $median -ge 70) { throw ('Motion still runs at the old polling cadence: {0:N1} ms median.' -f $median) }
    '{0} window moves, median alignment {1:N1} ms, p95 {2:N1} ms.' -f $times.Count,$median,$sorted[22]
    if (-not $Live) {
        # At button-up the shell can raise the host without changing its final rectangle.
        # Use three real HWNDs and the real event hook. No periodic discovery tick runs here.
        $cover = [Windows.Window]::new()
        $cover.WindowStyle='None'; $cover.ResizeMode='NoResize'; $cover.ShowActivated=$false
        $cover.ShowInTaskbar=$false; $cover.Width=60; $cover.Height=40
        $cover.WindowStartupLocation='Manual'; $cover.Left=$sample.Left; $cover.Top=$sample.Top; $cover.Show()
        $coverHandle = [Windows.Interop.WindowInteropHelper]::new($cover).Handle
        [CodexPrism.PrismDockNative]::Prepare($coverHandle, $true)
        [MotionProbe]::PlaceBehind($overlay, $coverHandle)
        [MotionProbe]::PlaceBehind($target, $overlay)
        $latencies = foreach ($delay in 0,38,0,38) {
            $align.Invoke()
            [MotionProbe]::NotifyWinEvent(0xA, $target, 0, 0) # EVENT_SYSTEM_MOVESIZESTART
            Pump-MotionMessages
            if ($delay -eq 0) { [MotionProbe]::PlaceBehind($overlay, $target) }
            [MotionProbe]::NotifyWinEvent(0xB, $target, 0, 0) # EVENT_SYSTEM_MOVESIZEEND
            if ($delay) {
                $clock.Restart()
                while ($clock.ElapsedMilliseconds -lt $delay) { Pump-MotionMessages; [Threading.Thread]::Sleep(1) }
                [MotionProbe]::PlaceBehind($overlay, $target)
            }
            if ([MotionProbe]::ImmediatelyAbove($overlay, $target)) { throw 'Fixture did not expose the host.' }
            $clock.Restart()
            do {
                Pump-MotionMessages
                if (-not [MotionProbe]::Presented($overlay)) { throw 'Wallpaper was hidden during drag release.' }
                if ([MotionProbe]::ImmediatelyAbove($overlay, $target)) { break }
                [Threading.Thread]::Sleep(1)
            } while ($clock.ElapsedMilliseconds -lt 200)
            if (-not [MotionProbe]::ImmediatelyAbove($overlay, $target)) { -1; continue }
            if (-not [MotionProbe]::IsAbove($coverHandle, $overlay)) { throw 'Wallpaper covered the other test window.' }
            $clock.ElapsedMilliseconds
        }
        if ($latencies -contains -1) { throw "Wallpaper stayed behind the stationary host after drag release (immediate/late, ms: $latencies)." }
        if (-not $MeasureOnly -and @($latencies | Sort-Object)[2] -ge 100) { throw "Release correction reached the 100 ms discovery interval: $latencies" }
        if ($messages.Visibility -or $messages.Size) { throw "Moving or releasing a fixed-size wallpaper issued $($messages.Visibility) visibility and $($messages.Size) resize requests." }
        "Stationary drag releases repaired z-order after $latencies ms; no show/hide or resize, occluder stayed above wallpaper."
    }
} finally {
    if ($origin -and $null -ne $lastX) {
        $current = [MotionProbe]::Bounds($target,$false)
        if ($current.Left -eq $lastX -and $current.Top -eq $lastY) { [MotionProbe]::Move($target,$origin.Left,$origin.Top) }
    }
    if ($watcher) { $watcher.Dispose() }
    if ($source -and $hook) { $source.RemoveHook($hook) }
    if ($session) { $session.Dispose() }
    if ($cover) { $cover.Close() }
    if ($mirror) { $mirror.Close() }
    if ($sample) { $sample.Close() }
    if ($prevDpi -ne [IntPtr]::Zero) { [void][MotionProbe]::SetThreadDpiAwarenessContext($prevDpi) }
}
