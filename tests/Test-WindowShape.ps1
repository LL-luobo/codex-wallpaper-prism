# Render Prism's own pixels against a private test HWND. No desktop capture.
#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/PrismWallpaper.ps1')
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PrismShapeProbe {
    [DllImport("dwmapi", EntryPoint="DwmSetWindowAttribute")] public static extern int SetCorner(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("dwmapi", EntryPoint="DwmGetWindowAttribute")] public static extern int GetCorner(IntPtr hwnd, int attr, out int value, int size);
    [DllImport("user32")] public static extern int GetWindowRgnBox(IntPtr hwnd, out Bounds bounds);
    [StructLayout(LayoutKind.Sequential)] public struct Bounds { public int Left,Top,Right,Bottom; }
    [DllImport("user32")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("gdi32")] public static extern IntPtr CreateRoundRectRgn(int l,int t,int r,int b,int ew,int eh);
    [DllImport("user32")] public static extern int SetWindowRgn(IntPtr hwnd,IntPtr region,bool redraw);
    [DllImport("user32")] public static extern int GetSystemMetrics(int index);
    [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo { public int Size; public Bounds Monitor, Work; public int Flags; }
    [DllImport("user32")] static extern IntPtr MonitorFromWindow(IntPtr hwnd, int flags);
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32")] static extern bool GetWindowRect(IntPtr hwnd,out Bounds bounds);
    [DllImport("user32")] static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int w,int h,uint flags);
    public static Bounds FillMonitor(IntPtr hwnd) {
        IntPtr previous=SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {
            Bounds old;
            MonitorInfo info = new MonitorInfo { Size=Marshal.SizeOf(typeof(MonitorInfo)) };
            if (!GetWindowRect(hwnd,out old) || !GetMonitorInfo(MonitorFromWindow(hwnd,2),ref info)) throw new Exception("No fixture monitor.");
            SetBounds(hwnd,info.Monitor);
            return old;
        } finally { SetThreadDpiAwarenessContext(previous); }
    }
    public static void SetBounds(IntPtr hwnd,Bounds r) {
        IntPtr previous=SetThreadDpiAwarenessContext(new IntPtr(-4));
        try { if (!SetWindowPos(hwnd,IntPtr.Zero,r.Left,r.Top,r.Right-r.Left,r.Bottom-r.Top,0x14)) throw new Exception("Could not place fixture."); }
        finally { SetThreadDpiAwarenessContext(previous); }
    }
}
'@

function Assert-Alpha($Wall, [bool]$Rounded, [double]$Scale) {
    $surface = $Wall.Window.Content
    $surface.UpdateLayout()
    $width = [int][Math]::Round($surface.ActualWidth * $Scale)
    $height = [int][Math]::Round($surface.ActualHeight * $Scale)
    $bmp = [Windows.Media.Imaging.RenderTargetBitmap]::new($width,$height,96*$Scale,96*$Scale,[Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($surface)
    $data = [byte[]]::new(4*$width*$height)
    $bmp.CopyPixels($data,4*$width,0)
    foreach ($x in (0,($width-1))) {
        foreach ($y in (0,($height-1))) {
            $alpha=$data[4*($width*$y+$x)+3]
            if (($Rounded -and $alpha -gt 8) -or (-not $Rounded -and $alpha -lt 247)) {
                throw "Unexpected corner alpha $alpha at $x,$y (rounded=$Rounded scale=$Scale)."
            }
        }
    }
    if ($data[4*([int]($height/2)*$width+[int]($width/2))+3] -lt 247) { throw 'Center of the wallpaper was clipped.' }
}

$wall = New-PrismWallpaper
$sample = [Windows.Window]::new()
$sample.WindowStyle = 'None'
$sample.ResizeMode = 'NoResize'
$sample.WindowStartupLocation = 'Manual'
$sample.Left=-12000; $sample.Top=-12000; $sample.Width=290; $sample.Height=186
$sample.ShowActivated=$false; $sample.ShowInTaskbar=$false
$sample.Opacity=0
try {
    $sample.Show()
    $hwnd=[Windows.Interop.WindowInteropHelper]::new($sample).Handle
    $wall.Window.Width=$sample.Width; $wall.Window.Height=$sample.Height
    $wall.Window.Show()
    if ($wall.Window.Background.Color.A -ne 0) { throw 'The HWND still has an opaque backing outside its content.' }
    $surface=$wall.Window.Content
    $surface.UpdateLayout()
    Set-PrismGlassMaterial $wall prism
    Set-PrismWallpaperBlur $wall 32
    foreach ($scale in 1.0,1.5,2.0) { Assert-Alpha $wall $true $scale }

    $preference=2
    if ([PrismShapeProbe]::SetCorner($hwnd,33,[ref]$preference,4) -eq 0 -and [PrismShapeProbe]::GetSystemMetrics(0x1000) -eq 0) {
        foreach ($preference in 2,3,1) {
            $requested=[int]$preference
            if ([PrismShapeProbe]::SetCorner($hwnd,33,[ref]$requested,4) -ne 0) { throw 'Could not set test window corner preference.' }
            $wall.Shape.Update($hwnd)
            $effective=$wall.Window.FindName('PrismRim').CornerRadius.TopLeft
            if (($requested -eq 2 -and $effective -lt 6) -or ($requested -eq 3 -and ($effective -lt 2 -or $effective -gt 6)) -or
                    ($requested -eq 1 -and $effective -ne 0)) {
                $value=0; $hr=[PrismShapeProbe]::GetCorner($hwnd,33,[ref]$value,4)
                $box=[PrismShapeProbe+Bounds]::new(); $regionKind=[PrismShapeProbe]::GetWindowRgnBox($hwnd,[ref]$box)
                throw "Unexpected corner radius $effective for preference $requested (read HRESULT $hr, value $value, region $regionKind)."
            }
            Assert-Alpha $wall ($requested -ne 1) 1.0
        }
        $requested=2
        [void][PrismShapeProbe]::SetCorner($hwnd,33,[ref]$requested,4)
        $sample.WindowState='Maximized'
        $wall.Shape.Update($hwnd)
        Assert-Alpha $wall $false 1.0
        $sample.WindowState='Normal'
        $wall.Shape.Update($hwnd)
        Assert-Alpha $wall $true 1.0
        $oldBounds=[PrismShapeProbe]::FillMonitor($hwnd)
        try {
            $wall.Shape.Update($hwnd)
            Assert-Alpha $wall $false 1.0
        } finally { [PrismShapeProbe]::SetBounds($hwnd,$oldBounds) }
        $wall.Shape.Update($hwnd)
        Assert-Alpha $wall $true 1.0
    }
    $dpi=[PrismShapeProbe]::GetDpiForWindow($hwnd)
    $w=[int]($sample.ActualWidth*$dpi/96); $h=[int]($sample.ActualHeight*$dpi/96)
    $custom=[PrismShapeProbe]::CreateRoundRectRgn(0,0,$w+1,$h+1,48,48)
    if (-not [PrismShapeProbe]::SetWindowRgn($hwnd,$custom,$false)) { throw 'Could not set custom test region.' }
    $wall.Shape.Update($hwnd)
    Assert-Alpha $wall $true 1.0
    if ($surface.Clip -isnot [Windows.Media.GeometryGroup]) { throw 'Explicit HWND region was not inherited.' }
    'PASS: transparent HWND, all four wallpaper and material corners at 100/150/200%, system corner preferences, maximize/fullscreen/restore and custom HWND region.'
} finally { $sample.Close(); Close-PrismWallpaper $wall }
