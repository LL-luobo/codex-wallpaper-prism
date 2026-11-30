# Independent HWND threads. No input, focus changes, screen capture, or real Codex window is needed.
# -SourceDirectory can be used to compare this test against the src directory of an older checkout.
#requires -Version 5.1
[CmdletBinding()]
param([string]$SourceDirectory, [switch]$ImmediateMove)
$ErrorActionPreference = 'Stop'
if (-not $SourceDirectory) { $SourceDirectory = Join-Path (Split-Path $PSScriptRoot -Parent) 'src' }
Add-Type -AssemblyName PresentationFramework, WindowsBase, System.Windows.Forms
Add-Type -Path (Join-Path $SourceDirectory 'PrismWindowMotion.cs') -ReferencedAssemblies ([Windows.Threading.Dispatcher].Assembly.Location)
Add-Type -Path (Join-Path $SourceDirectory 'PrismNative.cs')
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

public sealed class FastDragFixture : IDisposable
{
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left, Top, Right, Bottom; }
    sealed class TestForm : Form { protected override bool ShowWithoutActivation { get { return true; } } }
    readonly ManualResetEvent ready = new ManualResetEvent(false);
    readonly Thread thread;
    TestForm form;
    public IntPtr Target { get; private set; }
    public volatile bool Finished;
    public bool HiddenAtStart;
    public int Hidden, Visible, Offset, Worst, ComposedSamples, ComposedOffsets;
    public string WorstBounds;
    public Exception Error;
    const uint NoActivateOrReorder = 0x214;
    public FastDragFixture()
    {
        thread = new Thread(Run);
        thread.IsBackground = true;
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        if (!ready.WaitOne(5000)) throw new TimeoutException("The fixture did not start.");
        if (Error != null) throw Error;
    }
    void Run()
    {
        IntPtr dpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {
            using (form = new TestForm { FormBorderStyle = FormBorderStyle.None, ShowInTaskbar = false,
                StartPosition = FormStartPosition.Manual, Bounds = new Rectangle(-6400, -4200, 320, 180) }) {
                form.Shown += delegate {
                    Target = form.Handle;
                    // WinForms can constrain the initial placement to a monitor. Put the
                    // already-created native window at its test location before baseline.
                    Place(Target, -6400, -4200, 320, 180, NoActivateOrReorder);
                    ready.Set();
                };
                Application.Run(form);
            }
        } catch (Exception e) { Error = e; ready.Set(); }
        finally { if (dpi != IntPtr.Zero) SetThreadDpiAwarenessContext(dpi); }
    }
    public static bool Presented(IntPtr hwnd)
    {
        int cloaked;
        if (DwmGetCloaked(hwnd, 14, out cloaked, sizeof(int)) != 0)
            throw new InvalidOperationException("Cloaking state unavailable.");
        return IsWindowVisible(hwnd) && cloaked == 0;
    }
    static Rect Read(IntPtr hwnd, bool frame)
    {
        IntPtr ctx = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {
            Rect value;
            if (frame ? DwmGetWindowAttribute(hwnd, 9, out value, 16) != 0 : !GetWindowRect(hwnd, out value))
                throw new InvalidOperationException("Test HWND bounds unavailable.");
            return value;
        } finally { if (ctx != IntPtr.Zero) SetThreadDpiAwarenessContext(ctx); }
    }
    static void Place(IntPtr hwnd, int x, int y, int width, int height, uint flags)
    {
        IntPtr ctx = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {
            if (!SetWindowPos(hwnd, IntPtr.Zero, x, y, width, height, flags)) throw new Win32Exception(Marshal.GetLastWin32Error());
        } finally { if (ctx != IntPtr.Zero) SetThreadDpiAwarenessContext(ctx); }
    }
    public void Align(IntPtr mirror)
    {
        Rect r = Read(Target, true);
        Place(mirror, r.Left, r.Top, r.Right-r.Left, r.Bottom-r.Top, NoActivateOrReorder | 0x40);
    }
    public int ErrorPixels(IntPtr mirror)
    {
        Rect a = Read(Target,true), b = Read(mirror,false);
        return Math.Max(Math.Max(Math.Abs(a.Left-b.Left), Math.Abs(a.Top-b.Top)),
            Math.Max(Math.Abs(a.Right-b.Right), Math.Abs(a.Bottom-b.Bottom)));
    }
    void Sample(IntPtr mirror, bool composed)
    {
        if (composed) ComposedSamples++;
        if (!Presented(mirror)) { Hidden++; return; }
        Visible++;
        int gap = ErrorPixels(mirror);
        if (gap > 0) {
            Offset++; if (composed) ComposedOffsets++;
            if (gap > Worst) {
                Worst = gap;
                Rect a = Read(Target,true), b = Read(mirror,false);
                WorstBounds = String.Format("host {0},{1} overlay {2},{3}", a.Left,a.Top,b.Left,b.Top);
            }
        }
    }
    public void Start(IntPtr mirror, bool immediate)
    {
        form.BeginInvoke(new Action(delegate {
            try {
                // Emit the same accessibility boundary events from the target's owning thread.
                // No system drag loop, mouse or keyboard is involved.
                NotifyWinEvent(0x0A, Target, 0, 0);
                if (!immediate) Thread.Sleep(64);
                HiddenAtStart = !Presented(mirror);
                for (int i=0; i<48; i++) {
                    int n = (i + 1) % 12, t = n < 6 ? n : 11-n;
                    // End away from the baseline so revealing the old rect cannot pass.
                    if (i == 47) t = 3;
                    int x = -6400 + 73*t, y = -4200 + 37*(i % 2 == 0 ? t : -t);
                    Place(Target, x, y, 320 + 12*t, 180 + 7*t, NoActivateOrReorder);
                    if (i%3 == 2) {
                        if (DwmFlush() != 0) throw new InvalidOperationException("DWM flush failed.");
                        Sample(mirror,true);
                    } else { Sample(mirror,false); Thread.Sleep(3); }
                }
                NotifyWinEvent(0x0B, Target, 0, 0);
            } catch (Exception e) { Error=e; }
            finally { Finished=true; }
        }));
    }
    public void Dispose()
    {
        if (form != null && !form.IsDisposed) form.BeginInvoke(new Action(form.Close));
        if (thread.Join(5000)) ready.Dispose();
    }
    [DllImport("user32")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32")] static extern void NotifyWinEvent(uint kind, IntPtr hwnd, int obj, int child);
    [DllImport("user32")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32")] static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32", SetLastError=true)] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x,int y,int w,int h,uint flags);
    [DllImport("dwmapi")] static extern int DwmGetWindowAttribute(IntPtr hwnd,int attr,out Rect rect,int size);
    [DllImport("dwmapi", EntryPoint="DwmGetWindowAttribute")] static extern int DwmGetCloaked(IntPtr hwnd,int attr,out int flag,int size);
    [DllImport("dwmapi")] static extern int DwmFlush();
}
'@

$fixture = $watcher = $window = $session = $null
$previousDpi = [FastDragFixture]::SetThreadDpiAwarenessContext([IntPtr](-4))
try {
    $fixture = [FastDragFixture]::new()
    $window = [Windows.Window]::new()
    $window.WindowStyle = 'None'; $window.AllowsTransparency = $true; $window.ResizeMode = 'NoResize'
    $window.ShowActivated = $false; $window.ShowInTaskbar = $false; $window.WindowStartupLocation = 'Manual'
    $window.Left = -6400; $window.Top = -4200; $window.Width = 320; $window.Height = 180
    $window.Show()
    $mirror = [Windows.Interop.WindowInteropHelper]::new($window).Handle
    $session = [CodexPrism.PrismWindowSession]::new($mirror, [Action[double]]{ param($alpha) $window.Opacity = $alpha })
    $state = @{ Watcher=$null; Error=$null }
    $align = [Action]{
        try {
            if ($state.Watcher.SuppressSurfaces) { $session.SuspendForMotion() }
            else { $fixture.Align($mirror) } # Production only selects Microsoft Store Codex as a host.
        } catch { $state.Error = $_.Exception }
    }.GetNewClosure()
    $watcher = if ([CodexPrism.PrismWindowMotion].GetConstructor([type[]]@([Action],[IntPtr[]]))) {
        [CodexPrism.PrismWindowMotion]::new($align, [IntPtr[]]@($mirror))
    } else { [CodexPrism.PrismWindowMotion]::new($align) }
    $state.Watcher = $watcher
    $watcher.Watch($fixture.Target)
    $fixture.Align($mirror)
    if (-not [FastDragFixture]::Presented($mirror) -or $fixture.ErrorPixels($mirror)) { throw 'Initial fixture alignment failed.' }
    $fixture.Start($mirror, [bool]$ImmediateMove)
    # A media or library callback can occupy the renderer. The independent WinEvent
    # observer must already cloak the window before that callback returns.
    [Threading.Thread]::Sleep(180)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $restored = $false
    do {
        $frame = [Windows.Threading.DispatcherFrame]::new()
        [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,
            [Action]{ $frame.Continue = $false }.GetNewClosure())
        [Windows.Threading.Dispatcher]::PushFrame($frame)
        if ($state.Error) { throw $state.Error }
        if ($fixture.Finished) {
            if ($fixture.Error) { throw $fixture.Error }
            if ([FastDragFixture]::Presented($mirror)) {
                if ($fixture.ErrorPixels($mirror)) { throw 'First visible frame after release has stale bounds.' }
                $restored = $true; break
            }
        }
        [Threading.Thread]::Sleep(1)
    } while ($clock.Elapsed.TotalSeconds -lt 5)
    $stats = 'hidden={0}, visible={1}, displaced={2}, displaced after DwmFlush={3}/{4}, worst={5}px, restored={6}' -f
        $fixture.Hidden,$fixture.Visible,$fixture.Offset,$fixture.ComposedOffsets,$fixture.ComposedSamples,$fixture.Worst,$restored
    # With no lead time a native move may precede the out-of-context OS hook; check
    # the first compositor boundary as well as all later frames in that case.
    $covered = if ($ImmediateMove) { $fixture.Hidden -ge 46 -and $fixture.ComposedOffsets -eq 0 }
               else { $fixture.HiddenAtStart -and $fixture.Hidden -eq 48 }
    if (-not $restored -or -not $covered -or $fixture.ComposedSamples -ne 16) {
        throw "Motion suppression did not cover the whole gesture: $stats ($($fixture.WorstBounds))"
    }
    "PASS: rapid diagonal dragging, direction reversals, concurrent resizing and aligned return. $stats"
} finally {
    if ($watcher) { $watcher.Dispose() }
    if ($fixture) { $fixture.Dispose() }
    if ($session) { $session.Dispose() }
    if ($window) { $window.Close() }
    if ($previousDpi -ne [IntPtr]::Zero) { [void][FastDragFixture]::SetThreadDpiAwarenessContext($previousDpi) }
}
