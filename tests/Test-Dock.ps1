#requires -Version 5.1
# Live mode briefly opens the flyout and picker on the current Codex window.
[CmdletBinding()]
param([switch]$Live)
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
Add-Type -AssemblyName PresentationFramework
Add-Type -Path (Join-Path $src 'PrismNative.cs')
foreach ($scriptName in 'PrismSettings','PrismPanel','PrismDock','PrismLibraryPicker') {
    . (Join-Path $src ($scriptName + '.ps1'))
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PrismDockProbe {
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int X,Y,Right,Bottom; }
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X,Y; }
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("dwmapi.dll", EntryPoint="DwmGetWindowAttribute")] static extern int GetFrame(IntPtr hwnd,int attr,out Rect r,int bytes);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW")] static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint message,IntPtr w,IntPtr l,uint flags,uint timeout,out IntPtr result);
    public static IntPtr ToolbarSurface(IntPtr host) {
        IntPtr ctx = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {
            Rect r; if(GetFrame(host,9,out r,16) != 0) return IntPtr.Zero;
            double scale = GetDpiForWindow(host)/96.0;
            // The app toolbar under the old 55x26 launcher, 54 DIP below the top.
            return WindowFromPoint(new Point { X=r.Right-(int)(37*scale), Y=r.Y+(int)(67*scale) });
        } finally { if(ctx != IntPtr.Zero) SetThreadDpiAwarenessContext(ctx); }
    }
    public static bool HostCaptionUnder(IntPtr host, IntPtr chip) {
        IntPtr ctx = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {
            Rect r; if (!GetWindowRect(chip,out r)) return false;
            for(int x=r.X; x<r.Right; x+=3) for(int y=r.Y; y<r.Bottom; y+=3) {
                IntPtr location = new IntPtr(unchecked((int)((uint)(ushort)x | ((uint)(ushort)y << 16))));
                IntPtr hit;
                if(SendMessageTimeout(host,0x84,IntPtr.Zero,location,3,25,out hit)==IntPtr.Zero || hit.ToInt32()!=2) return false;
            }
            return true;
        } finally { if(ctx != IntPtr.Zero) SetThreadDpiAwarenessContext(ctx); }
    }
    public static bool HitCenter(IntPtr window) {
        IntPtr ctx = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try { Rect r; return GetWindowRect(window,out r) &&
                WindowFromPoint(new Point { X=(r.X+r.Right)/2, Y=(r.Y+r.Bottom)/2 }) == window; }
        finally { if(ctx != IntPtr.Zero) SetThreadDpiAwarenessContext(ctx); }
    }
    public static bool Inside(IntPtr child, IntPtr host) {
        Rect a,b; return GetWindowRect(child,out a) && GetWindowRect(host,out b) &&
            a.X >= b.X && a.Y >= b.Y && a.Right <= b.Right && a.Bottom <= b.Bottom;
    }
}
'@

$sample = $null
$dock = $null
$picker = $null
function Flush-Dispatcher {
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action]{}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
}
function Update-TestDock {
    if ($Live) { Update-PrismDock $dock -Target $target }
    else {
        $dock.Target = $target
        Set-PrismDockLayout -Dock $dock -Layout ([CodexPrism.PrismDockNative]::GetLayout($target, $false))
    }
}
try {
    if ($Live) {
        $target = [CodexPrism.PrismWindowSession]::FindTarget()
        if ($target -eq [IntPtr]::Zero) { throw 'Live test requires a visible Codex desktop window.' }
        if ([PrismDockProbe]::GetForegroundWindow() -ne $target) {
            [void][PrismDockProbe]::SetForegroundWindow($target)
        }
        if ([PrismDockProbe]::GetForegroundWindow() -ne $target) { throw 'Windows could not foreground the Codex window for the live test.' }
    } else {
        # This HWND is only passed to the geometry helper; production discovers signed Codex.
        $sample = [Windows.Window]::new()
        $sample.Title = 'Prism'
        $sample.Width=700
        $sample.Height=540
        $toolbarButton = [Windows.Controls.Button]::new()
        $toolbarButton.Content = 'Host action'
        $toolbarButton.Width = 96
        $toolbarButton.Height = 48
        $toolbarButton.HorizontalAlignment = 'Right'
        $toolbarButton.VerticalAlignment = 'Top'
        $sample.Content = $toolbarButton
        $sample.Show()
        [void]$sample.Activate()
        $target=[Windows.Interop.WindowInteropHelper]::new($sample).Handle
    }
    $dock = New-PrismDock -Panel (New-PrismPanel)
    $layout = [CodexPrism.PrismDockNative]::GetLayout($target, $false)
    $toolbarBefore = [PrismDockProbe]::ToolbarSurface($target)
    if ($null -eq $layout -or $layout.Chip.Bottom -gt $layout.TitleBottom -or $layout.TitleBottom -gt $layout.Panel.Top -or
        $layout.Dialog.Left -gt $layout.Panel.Left) {
        throw 'The host cannot fit the expected launcher, settings and library geometry.'
    }
    if (-not $Live -and [PrismDockProbe]::GetForegroundWindow() -ne $target) {
        Update-PrismDock $dock -Target $target
        if ($dock.Chip.IsVisible -or $dock.Panel.Window.IsVisible) { throw 'Controls intruded on another foreground application.' }
    }
    Update-TestDock
    Flush-Dispatcher
    if (-not $dock.Chip.IsVisible -or $dock.Panel.Window.IsVisible -or
        $dock.Chip.ShowInTaskbar -or $dock.Panel.Window.ShowInTaskbar -or
        -not [PrismDockProbe]::Inside($dock.ChipHandle,$target) -or
        [PrismDockProbe]::GetForegroundWindow() -eq $dock.ChipHandle) {
        throw ("Unexpected launcher state (chip={0}, panel={1}, inside={2}, foreground={3}, target={4}, chip HWND={5})." -f
            $dock.Chip.IsVisible, $dock.Panel.Window.IsVisible, [PrismDockProbe]::Inside($dock.ChipHandle,$target),
            [PrismDockProbe]::GetForegroundWindow(), $target, $dock.ChipHandle)
    }
    if ($Live -and -not [PrismDockProbe]::HitCenter($dock.ChipHandle)) { throw 'Launcher does not receive mouse input.' }
    $toolbarAfter = [PrismDockProbe]::ToolbarSurface($target)
    if ($toolbarAfter -eq $dock.ChipHandle -or $toolbarAfter -ne $toolbarBefore -or
        -not [PrismDockProbe]::HostCaptionUnder($target,$dock.ChipHandle)) {
        throw 'The launcher interfered with the application toolbar, menus or caption buttons.'
    }
    $dock.Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Update-TestDock
    Flush-Dispatcher
    if (-not $dock.Panel.Window.IsVisible -or -not [PrismDockProbe]::Inside($dock.PanelHandle,$target)) {
        throw 'Settings were not displayed inside the target window.'
    }
    $picker = New-PrismLibraryPickerView -Owner $dock.Panel.Window
    if ($dock.Dialog -ne $picker.Window) { throw 'The library picker did not attach to its flyout owner.' }
    $pickerProbe = @{ Visible=$false; Inside=$false; Hit=$false; Nested=$false; Returned=$false; Motion=$false }
    [void]$picker.Window.Dispatcher.BeginInvoke([action]{
        try {
            Update-TestDock
            $pickerHandle = [Windows.Interop.WindowInteropHelper]::new($picker.Window).Handle
            $pickerProbe.Visible = $picker.Window.IsVisible -and -not $picker.Window.ShowInTaskbar
            $pickerProbe.Inside = [PrismDockProbe]::Inside($pickerHandle,$target)
            $pickerProbe.Hit = [PrismDockProbe]::HitCenter($pickerHandle)
            $nested = [Windows.Window]::new()
            $nested.Owner = $picker.Window
            Initialize-PrismDockDialog -Window $nested -Owner $picker.Window
            $nestedSurface = $dock.Dialogs[$dock.Dialogs.Count - 1]
            [void]$nested.Dispatcher.BeginInvoke([action]{
                try {
                    Update-TestDock
                    $backdrop = [pscustomobject]@{Canvas=$dock.Chip.Content; Closed=$false}
                    Set-PrismPanelGlass -Dock $dock -Wallpaper $backdrop -Playing $true -Appearance Dark -Material frost
                    $pickerProbe.Nested = $dock.Dialog -eq $nested -and $dock.Dialogs.Count -eq 2 -and
                        $nestedSurface.Glass.Crop.Visual -eq $backdrop.Canvas -and
                        $nested.Resources['PrismPanelPalette'] -eq 'Dark/frost'
                    Set-PrismDockMotion $dock $true
                    Update-TestDock
                    $inMotion = $dock.Requested -and $dock.Dialog -eq $nested -and $nested.IsVisible -and
                        -not $nested.IsHitTestVisible -and $nested.Opacity -eq 0 -and
                        $picker.Window.Opacity -eq 0 -and $dock.Chip.Opacity -eq 0 -and $dock.Panel.Window.Opacity -eq 0
                    Set-PrismDockMotion $dock $false
                    $stillHidden = $nested.Opacity -eq 0
                    Update-TestDock
                    $pickerProbe.Motion = $inMotion -and $stillHidden -and $nested.IsVisible -and
                        $nested.IsHitTestVisible -and $nested.Opacity -eq 1 -and $dock.Dialog -eq $nested
                } finally { $nested.Close() }
            }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            [void]$nested.ShowDialog()
            $pickerProbe.Returned = $dock.Dialog -eq $picker.Window -and $dock.Dialogs.Count -eq 1 -and -not $nestedSurface.Glass.Crop.Visual
        } finally { $picker.Window.Close() }
    }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
    [void]$picker.Window.ShowDialog()
    if (-not $pickerProbe.Visible -or -not $pickerProbe.Inside -or ($Live -and -not $pickerProbe.Hit)) {
        throw 'The modal library picker was not visible, interactive and contained in the host.'
    }
    if (-not $pickerProbe.Nested -or -not $pickerProbe.Motion -or -not $pickerProbe.Returned -or $dock.Dialogs.Count) {
        throw 'A nested picker lost its glass, modal registration or owner on return.'
    }
    $picker = $null
    [void]$dock.Panel.Window.Activate()
    $dock.Panel.Window.Close()  # Even Alt+F4 must dismiss only the flyout.
    Update-TestDock
    Flush-Dispatcher
    Update-TestDock
    if ($dock.Disposed -or $dock.Panel.Window.IsVisible -or -not $dock.Chip.IsVisible) {
        throw 'Dismissing settings removed the launcher or kept the panel visible.'
    }
    if ($Live -and ([PrismDockProbe]::GetForegroundWindow() -ne $target -or
                   -not [PrismDockProbe]::HitCenter($dock.ChipHandle))) {
        throw 'Closing the flyout did not return control to Codex.'
    }
    $dock.Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Update-TestDock
    if (-not $dock.Panel.Window.IsVisible) { throw 'The launcher did not reopen the dismissed settings.' }
    $escape = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice,
        [Windows.PresentationSource]::FromVisual($dock.Panel.Window), 0, [Windows.Input.Key]::Escape)
    $escape.RoutedEvent = [Windows.UIElement]::KeyDownEvent
    $dock.Panel.Window.RaiseEvent($escape)
    Update-TestDock
    if ($dock.Panel.Window.IsVisible -or -not $dock.Chip.IsVisible -or -not $escape.Handled) {
        throw 'Escape did not dismiss settings while preserving the launcher.'
    }
    if ($sample) {
        $sample.Width=340
        Flush-Dispatcher
        Update-TestDock
        if ($dock.Chip.IsVisible) { throw 'A narrow host was forced to display the launcher.' }
        Show-PrismDock $dock
        Update-TestDock
        if ($dock.Chip.IsVisible -or -not $dock.Panel.Window.IsVisible -or -not [PrismDockProbe]::Inside($dock.PanelHandle,$target)) {
            throw 'Chat Open did not display contained settings when the title bar had no room.'
        }
        Hide-PrismDock $dock
        $sample.Width=700
        $sample.Title='W' * 100
        Flush-Dispatcher
        Update-TestDock
        if ($dock.Chip.IsVisible) { throw 'A long window title was obscured.' }
        $sample.Title='Prism'
        $sample.WindowStyle='None'
        $sample.ResizeMode='NoResize'
        Flush-Dispatcher
        Update-TestDock
        if ($dock.Chip.IsVisible) { throw 'A window with no caption got a launcher over its content.' }
        $sample.WindowState='Minimized'
        Flush-Dispatcher
        Update-PrismDock $dock -Target $target
        if ($dock.Chip.IsVisible -or $dock.Panel.Window.IsVisible) { throw 'Launcher remained after host minimized.' }
    }
    if ($Live) { 'PASS: actual Codex launcher hit test, anchored settings and modal picker, focus on dismiss and continued input.' }
    else { 'PASS: launcher, anchored settings and modal picker, dismiss, continued launcher availability and host minimization.' }
} finally {
    if ($picker) { $picker.Window.Close() }
    if ($dock) { Close-PrismDock $dock }
    if ($sample) { $sample.Close() }
}
