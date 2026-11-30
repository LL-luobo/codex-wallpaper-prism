#requires -Version 5.1
# Renders only Prism's own controls and a generated test landscape. No screen capture.
[CmdletBinding()]
param([string]$PreviewPath,[ValidateSet('Dark','Light')][string]$PreviewAppearance = 'Dark')
$ErrorActionPreference = 'Stop'
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'Run in Windows PowerShell -STA.' }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,UIAutomationTypes
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
foreach ($scriptName in 'PrismSettings','PrismPanel','PrismDock') {
    . (Join-Path $src ($scriptName + '.ps1'))
}

function Sync-Visuals {
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
}

function Get-Bitmap($Visual) {
    $Visual.UpdateLayout()
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new(
        [int][Math]::Ceiling($Visual.ActualWidth),[int][Math]::Ceiling($Visual.ActualHeight),
        96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($Visual)
    return $bitmap
}

function Get-Pixels($Bitmap) {
    $bytes = [byte[]]::new($Bitmap.PixelWidth * $Bitmap.PixelHeight * 4)
    $Bitmap.CopyPixels($bytes,$Bitmap.PixelWidth * 4,0)
    return ,$bytes
}

function Get-ControlRect($Control,$Ancestor) {
    return $Control.TransformToAncestor($Ancestor).TransformBounds([Windows.Rect]::new($Control.RenderSize))
}

function Get-Pattern($Control,$Pattern) {
    $peer = [Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($Control)
    if (-not $peer -or -not $peer.GetName()) { throw "Missing accessible label: $($Control.Name)" }
    $provider = $peer.GetPattern([Windows.Automation.Peers.PatternInterface]$Pattern)
    if (-not $provider -or -not $Control.IsEnabled -or -not $Control.Focusable) {
        throw "Missing keyboard/automation support: $($Control.Name) ($Pattern)"
    }
    return $provider
}

function Get-PaintedText($Visual) {
    if ($Visual -is [Windows.Controls.TextBlock]) { return $Visual.Text }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Visual); $i++) {
        Get-PaintedText ([Windows.Media.VisualTreeHelper]::GetChild($Visual,$i))
    }
}

function Test-PanelInteractions($Panel) {
    $range = Get-Pattern $Panel.Strength RangeValue
    [Windows.Automation.Provider.IRangeValueProvider].GetMethod('SetValue').Invoke($range,[object[]]@([double]26))
    if ($Panel.Window.FindName('StrengthDisplay').Text -ne '26%') { throw 'The slider did not update the displayed percentage.' }
    $toggle = Get-Pattern $Panel.AutoStart Toggle
    [Windows.Automation.Provider.IToggleProvider].GetMethod('Toggle').Invoke($toggle,$null)
    if ($Panel.AutoStart.IsChecked) { throw 'The autostart switch did not toggle.' }
    foreach ($value in 'Frost','Prism') {
        $Panel.Preset.SelectedValue = $value
        Sync-Visuals
        $painted = @(Get-PaintedText $Panel.Preset)
        if ($painted -notcontains $Panel.Preset.SelectedItem.Label) {
            throw ("The closed dropdown paints [{0}] instead of its selected label [{1}]." -f ($painted -join ', '),$Panel.Preset.SelectedItem.Label)
        }
    }
    $Panel.Strength.Value = 28
    $Panel.AutoStart.IsChecked = $true
}

function Test-Layout($Panel,$Size) {
    $window = $Panel.Window
    $window.Width = $Size.Width
    $window.Height = $Size.Height
    Sync-Visuals
    $surface = $window.Content
    $scroll = $window.FindName('SettingsScroll')
    if (-not $scroll) { throw 'Missing settings scroll viewer.' }
    $scroll.ScrollToTop()
    Sync-Visuals
    $names = 'CloseSettings','Library','CurrentWallpaper','Browse','BuiltIn','Preset','Strength','Blur','Stop','AutoStart','Quit'
    $interactions = @()
    foreach ($name in $names) {
        $control = $Panel.$name
        $rect = Get-ControlRect $control $surface
        $scrolls = $scroll.IsAncestorOf($control)
        if ($rect.Width -lt 12 -or $rect.Height -lt 10 -or $rect.Left -lt 0 -or $rect.Right -gt $surface.ActualWidth + 1) {
            throw "Clipped or undersized control $name at $Size ($rect)."
        }
        foreach ($prior in $interactions) {
            if ($scrolls -ne $prior.Scrolls) { continue }
            $overlap = [Windows.Rect]::Intersect($rect,$prior.Rect)
            if (-not $overlap.IsEmpty -and $overlap.Width -gt 1 -and $overlap.Height -gt 1) {
                throw "Overlapping controls $name and $($prior.Name) at $Size."
            }
        }
        $interactions += [pscustomobject]@{ Name=$name; Rect=$rect; Scrolls=$scrolls }
    }
    foreach ($name in $names) {
        $control = $Panel.$name
        $control.BringIntoView()
        Sync-Visuals
        $rect = Get-ControlRect $control $surface
        $viewport = if ($scroll.IsAncestorOf($control)) { Get-ControlRect $scroll $surface } else { [Windows.Rect]::new($surface.RenderSize) }
        if ($rect.Top -lt $viewport.Top - 1 -or $rect.Bottom -gt $viewport.Bottom + 1) {
            throw "Cannot scroll to the full $name control at $Size. Control $rect, viewport $viewport."
        }
        $pattern = switch ($name) {
            'Preset' { 'ExpandCollapse' }
            'Strength' { 'RangeValue' }
            'Blur' { 'RangeValue' }
            'AutoStart' { 'Toggle' }
            default { 'Invoke' }
        }
        $null = Get-Pattern $control $pattern
    }
    if ($Size.Height -lt 400 -and $scroll.ScrollableHeight -le 0) { throw 'Small panel does not scroll.' }
    if ($Panel.Start.Visibility -ne 'Collapsed') { throw 'Both playback buttons occupy the same footer space.' }
    $Panel.Stop.IsEnabled = $false
    $Panel.Start.IsEnabled = $true
    Sync-Visuals
    $null = Get-Pattern $Panel.Start Invoke
    if ($Panel.Stop.Visibility -ne 'Collapsed' -or (Get-ControlRect $Panel.Start $surface).Width -lt 20) { throw 'Missing play button while paused.' }
    $Panel.Start.IsEnabled = $false
    $Panel.Stop.IsEnabled = $true
    $scroll.ScrollToTop()
    Sync-Visuals
}

Add-Type -TypeDefinition @'
using System;
public static class PrismPanelPixels {
    public static double TranslucentShare(byte[] frame, int width) {
        int count=0, translucent=0, height=frame.Length/(4*width);
        for(int y=12; y<height-12; y+=3) for(int x=12; x<width-12; x+=3) {
            count++;
            int alpha=frame[(y*width+x)*4+3];
            if(alpha>=24 && alpha<=247) translucent++;
        }
        return (double)translucent/count;
    }
    public static double ChangedShare(byte[] a,byte[] b,int width) {
        int changed=0, samples=0, height=a.Length/(4*width);
        for(int y=12; y<height-12; y+=3) for(int x=12; x<width-12; x+=3) {
            int i=(y*width+x)*4;
            int delta=Math.Max(Math.Abs(a[i]-b[i]),Math.Max(Math.Abs(a[i+1]-b[i+1]),Math.Abs(a[i+2]-b[i+2])));
            if(delta>=4) changed++;
            samples++;
        }
        return (double)changed/samples;
    }
    static double Linear(double v) {
        v/=255.0;
        return v<=.04045 ? v/12.92 : Math.Pow((v+.055)/1.055,2.4);
    }
    static double Luma(double r,double g,double b) {
        return .2126*Linear(r)+.7152*Linear(g)+.0722*Linear(b);
    }
    public static double WorstContrast(byte[] background,int width,int x,int y,int w,int h,byte r,byte g,byte b,byte a) {
        double worst=21.0, ink=a/255.0;
        for(int cy=y+1; cy<y+h-1; cy+=3) for(int cx=x+1; cx<x+w-1; cx+=5) {
            int index=(cy*width+cx)*4;
            foreach(int matte in new int[]{0,255}) {
                double add=matte*(1-background[index+3]/255.0);
                double bgB=background[index]+add,bgG=background[index+1]+add,bgR=background[index+2]+add;
                double bg=Luma(bgR,bgG,bgB),fg=Luma(r*ink+bgR*(1-ink),g*ink+bgG*(1-ink),b*ink+bgB*(1-ink));
                worst=Math.Min(worst,(Math.Max(fg,bg)+.05)/(Math.Min(fg,bg)+.05));
            }
        }
        return worst;
    }
}
'@

# A fixed landscape with distinct colored bands and edges beneath the panel.
$landscape = [Windows.Markup.XamlReader]::Parse(@'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="750" Height="720" ClipToBounds="True">
  <Grid.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0.9,1">
    <GradientStop Offset="0" Color="#162D4D"/><GradientStop Offset=".38" Color="#59768D"/>
    <GradientStop Offset=".65" Color="#E4B198"/><GradientStop Offset="1" Color="#D99F98"/>
  </LinearGradientBrush></Grid.Background>
  <Canvas>
    <Ellipse Canvas.Left="120" Canvas.Top="137" Width="49" Height="49" Fill="#FFE7C5"/>
    <Path Data="M0,431 Q96,374 173,398 T337,365 Q413,328 489,349 T638,311 Q691,298 750,321 L750,720 H0Z" Fill="#828FA0"/>
    <Path Data="M0,450 Q72,432 133,444 C221,454 275,392 344,400 S444,429 502,398 Q620,332 750,366 L750,720 H0Z" Fill="#657D90"/>
    <Path Data="M0,502 C77,497 100,461 181,463 S302,498 373,478 S476,397 555,415 S668,457 750,406 L750,720 H0Z" Fill="#3E6779"/>
    <Path Data="M0,554 Q94,475 174,498 Q280,528 355,519 C461,507 519,436 593,448 S684,494 750,471 L750,720 H0Z" Fill="#305969"/>
    <Path Data="M0,593 C67,576 100,559 160,558 S272,608 360,585 S489,505 558,510 S669,552 750,512 L750,720 H0Z" Fill="#224956"/>
    <Path Data="M0,640 C97,578 167,599 244,615 S371,655 477,626 S626,551 750,565 L750,720 H0Z" Fill="#143746"/>
  </Canvas>
</Grid>
'@)

function Test-LabelContrast($Panel,$Appearance) {
    $surface = $Panel.Window.Content
    $labels = $Panel.Status,$Panel.SourceLabel,$Panel.PresetDescription
    try {
        foreach ($label in $labels) { $label.Opacity = 0 }
        Sync-Visuals
        $background = Get-Bitmap $surface
        $pixels = Get-Pixels $background
        $minimum = 21.0
        foreach ($label in $labels) {
            $rect = Get-ControlRect $label $surface
            $color = $label.Foreground.Color
            $ratio = [PrismPanelPixels]::WorstContrast($pixels,$background.PixelWidth,
                [int]$rect.X,[int]$rect.Y,[int]$rect.Width,[int]$rect.Height,$color.R,$color.G,$color.B,$color.A)
            if ($ratio -lt 4.5) { throw ("{0}/{1}: text contrast is {2:F2}:1." -f $Appearance,$label.Name,$ratio) }
            $minimum = [Math]::Min($minimum,$ratio)
        }
        return $minimum
    } finally {
        foreach ($label in $labels) { $label.ClearValue([Windows.UIElement]::OpacityProperty) }
    }
}

function Save-Preview($Path,$Dock,$Landscape) {
    $scene = [Windows.Media.DrawingVisual]::new()
    $drawing = $scene.RenderOpen()
    $size = [Windows.Rect]::new($Landscape.RenderSize)
    $drawing.DrawImage((Get-Bitmap $Landscape),$size)
    $drawing.DrawImage((Get-Bitmap $Dock.Chip.Content),[Windows.Rect]::new(670,10,54,22))
    $window = $Dock.Panel.Window
    $drawing.DrawImage((Get-Bitmap $window.Content),[Windows.Rect]::new(306,42,$window.ActualWidth,$window.ActualHeight))
    $drawing.Close()
    $image = [Windows.Media.Imaging.RenderTargetBitmap]::new(750,[int]($window.ActualHeight+70),96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $image.Render($scene)
    $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image))
    $fullName = [IO.Path]::GetFullPath($Path)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($fullName))
    $stream = [IO.File]::Create($fullName)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
    Write-Output "Preview: $fullName"
}

$sample = [Windows.Window]::new()
$sample.WindowStyle = 'None'
$sample.ResizeMode = 'NoResize'
$sample.ShowInTaskbar = $false
$sample.ShowActivated = $false
$sample.WindowStartupLocation = 'Manual'
$sample.Left = -12000
$sample.Top = -12000
$sample.Width = 750
$sample.Height = 720
$sample.Content = $landscape
$dock = $null
try {
    $sample.Show()
    $panel = New-PrismPanel
    $dock = New-PrismDock -Panel $panel
    Show-PrismDock $dock
    if (-not $dock.Requested) { throw 'Prism did not request its settings flyout.' }
    $panel.Window.Left = $sample.Left + 306
    $panel.Window.Top = $sample.Top + 42
    $panel.Window.Show()
    $dock.Chip.Left = $sample.Left + 670
    $dock.Chip.Top = $sample.Top + 10
    $dock.Chip.Show()
    $panel.Status.Text = '壁纸已启用'
    $panel.SourceLabel.Text = '暮色群山'
    $panel.Preset.SelectedValue = 'Prism'
    $panel.Strength.Value = 28
    $panel.Blur.Value = 4
    $panel.AutoStart.IsChecked = $true
    $wall = [pscustomobject]@{ Canvas=$landscape; Window=$sample; Closed=$false }
    foreach ($size in [Windows.Size]::new(300,350),[Windows.Size]::new(418,530)) { Test-Layout $panel $size }
    Test-PanelInteractions $panel
    foreach ($appearance in 'Light','Dark') {
        Set-PrismDockTheme -Dock $dock -Material prism -Appearance $appearance
        Set-PrismPanelGlass -Dock $dock -Wallpaper $wall -Material prism -Playing $false -Appearance $appearance
        Sync-Visuals
        $flat = Get-Bitmap $panel.Window.Content
        $flatPixels = Get-Pixels $flat
        $share = [PrismPanelPixels]::TranslucentShare($flatPixels,$flat.PixelWidth)
        if ($share -lt .2) { throw "$appearance glass without wallpaper has only $share translucent interior." }
        $fallbackContrast = Test-LabelContrast $panel $appearance
        Set-PrismPanelGlass -Dock $dock -Wallpaper $wall -Material prism -Playing $true -Appearance $appearance
        Sync-Visuals
        $frame = Get-Bitmap $panel.Window.Content
        $glassPixels = Get-Pixels $frame
        $difference = [PrismPanelPixels]::ChangedShare($flatPixels,$glassPixels,$frame.PixelWidth)
        if ($difference -lt .2) { throw "$appearance wallpaper is absent from the rendered settings interior ($difference)." }
        # A palette change alone must not satisfy the backdrop test. Change the art
        # in place while retaining the material, playing state and panel position.
        $swatch = [Windows.Controls.Border]::new()
        $swatch.Background = [Windows.Media.Brushes]::LimeGreen
        [void]$landscape.Children.Add($swatch)
        try {
            Sync-Visuals
            $changed = Get-Pixels (Get-Bitmap $panel.Window.Content)
            if ([PrismPanelPixels]::ChangedShare($glassPixels,$changed,$frame.PixelWidth) -lt .2) {
                throw "$appearance wallpaper changed but the settings surface failed to track it."
            }
        } finally {
            $landscape.Children.Remove($swatch)
            Sync-Visuals
        }
        $contrast = Test-LabelContrast $panel $appearance
        '{0}: translucent fallback {1:P0}, wallpaper changed {2:P0} of interior, minimum text contrast {3:N2}:1.' -f $appearance,$share,$difference,[Math]::Min($contrast,$fallbackContrast)
        if ($PreviewPath -and $appearance -eq $PreviewAppearance) {
            Sync-Visuals
            Save-Preview $PreviewPath $dock $landscape
        }
    }
    'PASS: production dock and glass flyout, normal/small layout, keyboard/automation controls, translucent fallback, backdrop and text contrast.'
} finally {
    if ($dock) { Close-PrismDock $dock }
    $sample.Close()
}
