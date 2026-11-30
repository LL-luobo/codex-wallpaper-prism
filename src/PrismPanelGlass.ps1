# A local wallpaper visual supplies the refracted image. The content is a sibling
# of the blur, so text and input controls always render at full opacity.
function New-PrismPanelGradient {
    param([string[]]$Colors, [double[]]$Offsets)
    $brush = [Windows.Media.LinearGradientBrush]::new()
    $brush.StartPoint = [Windows.Point]::new(0,0)
    $brush.EndPoint = [Windows.Point]::new(1,1)
    for ($i=0; $i -lt $Colors.Count; $i++) {
        $color = [Windows.Media.ColorConverter]::ConvertFromString($Colors[$i])
        $brush.GradientStops.Add([Windows.Media.GradientStop]::new($color,$Offsets[$i]))
    }
    $brush.Freeze()
    return $brush
}

function Set-PrismPanelPalette {
    param([Parameter(Mandatory)][Windows.Window]$Window,
          [ValidateSet('Light','Dark','HighContrast')][string]$Appearance = 'Dark',
          [ValidateSet('classic','frost','prism','smoke','fluted')][string]$Material = 'classic')
    $stamp = "$Appearance/$Material"
    if ($Appearance -eq 'HighContrast') {
        $stamp += "/$([Windows.SystemColors]::WindowColor)/$([Windows.SystemColors]::WindowTextColor)/$([Windows.SystemColors]::HighlightColor)"
    }
    if ($Window.Resources['PrismPanelPalette'] -eq $stamp) { return }
    if ($Appearance -eq 'HighContrast') {
        $paper = [Windows.SystemColors]::WindowBrush
        $ink = [Windows.SystemColors]::WindowTextBrush
        $brushes = @{
            PanelInk=$ink; PanelMuted=$ink; PanelAccent=[Windows.SystemColors]::HighlightBrush
            PanelAccentSurface=[Windows.SystemColors]::HighlightBrush; PanelAccentInk=[Windows.SystemColors]::HighlightTextBrush
            PanelSoftAccent=$paper
            PanelEdge=$ink; PanelSurface=$paper; PanelHover=$paper; PanelPopup=$paper; PanelTrack=$ink
            PanelGlassBase=$paper; PanelGlassTint=$paper; PanelGlaze=[Windows.Media.Brushes]::Transparent; PanelGlassRim=$ink
        }
    } else {
        # Accent on dark/light glass, followed by the dark/light midtones of its tint.
        $materials = @{
            classic=@('#ADD4EF','#285D80','#78162836','#A7ECF3FA')
            frost=@('#ACE1ED','#235E70','#92263849','#BBE5F3F7')
            prism=@('#D3C6F6','#644688','#81362D48','#AFEFE9F8')
            smoke=@('#CFD3E1','#4C5367','#B0252831','#B3E7E9EE')
            fluted=@('#AFD8D6','#276266','#8323373A','#AFE2EFED')
        }
        $tint = $materials[$Material]
        if ($Appearance -eq 'Light') {
            $brushes = @{
                PanelInk='#142332'; PanelMuted='#3C4D5D'; PanelAccent=$tint[1]; PanelAccentSurface=$tint[1]; PanelAccentInk='#FFFFFF'
                PanelSoftAccent=('#22' + $tint[1].Substring(1))
                PanelEdge='#553B5367'; PanelSurface='#75FFFFFF'; PanelHover='#B7FFFFFF'; PanelPopup='#F3F6F9'; PanelTrack='#8194A5'
                PanelGlassBase='#AEEDF2F6'
                PanelGlassTint=(New-PrismPanelGradient @('#C6F8FBFF',$tint[3],'#B3E0E8F0') @(0,.50,1))
                PanelGlassRim=(New-PrismPanelGradient @('#F6FFFFFF','#CEFFFFFF','#596F829A','#C0FFFFFF') @(0,.24,.72,1))
            }
        } else {
            $brushes = @{
                PanelInk='#F4F7FC'; PanelMuted='#DEEBF4'; PanelAccent=$tint[0]; PanelAccentSurface=$tint[0]; PanelAccentInk='#122330'
                PanelSoftAccent=('#38' + $tint[0].Substring(1))
                PanelEdge='#66B2C8DA'; PanelSurface='#41A0B4CC'; PanelHover='#63A5BDD3'; PanelPopup='#29343F'; PanelTrack='#8294A7'
                PanelGlassBase='#B216222F'
                PanelGlassTint=(New-PrismPanelGradient @('#A8253547',$tint[2],'#AF0F1D2A') @(0,.50,1))
                PanelGlassRim=(New-PrismPanelGradient @('#DFEDF9FF','#819DB6CD','#47617A91','#9ABECCE0') @(0,.25,.71,1))
            }
        }
        $brushes.PanelGlaze = switch ($Material) {
            'prism' { New-PrismPanelGradient @('#2C9CEAFF','#139B9AE8','#14E6A5E7','#00FFFFFF','#18C2E6EF') @(0,.23,.42,.72,1) }
            'fluted' {
                $ribs = (New-PrismPanelGradient @('#1087A3AA','#1EE3F8FF','#00FFFFFF','#0F546B7D') @(0,.15,.50,1)).Clone()
                $ribs.MappingMode = 'Absolute'
                $ribs.EndPoint = [Windows.Point]::new(16,0)
                $ribs.SpreadMethod = 'Repeat'
                $ribs.Freeze()
                $ribs
            }
            default { New-PrismPanelGradient @('#1BEAF8FF','#00FFFFFF','#05B2CADB') @(0,.34,1) }
        }
    }
    foreach ($key in $brushes.Keys) {
        $brush = [Windows.Media.Brush]$brushes[$key]
        if (-not $brush.IsFrozen) { $brush.Freeze() }
        $Window.Resources[$key] = $brush
    }
    $Window.Resources['PrismPanelPalette'] = $stamp
}

function New-PrismPanelGlass {
    param([Parameter(Mandatory)][Windows.Window]$Window)
    $root = [Windows.Markup.XamlReader]::Parse(@'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
      xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
    <Rectangle Fill="{DynamicResource PanelGlassBase}" IsHitTestVisible="False"/>
    <Rectangle x:Name="Wallpaper" Margin="-14" IsHitTestVisible="False" Opacity="0.54">
        <Rectangle.Fill><VisualBrush ViewboxUnits="Absolute" Stretch="Fill" AutoLayoutContent="False"/></Rectangle.Fill>
        <Rectangle.Effect><BlurEffect Radius="15" RenderingBias="Performance"/></Rectangle.Effect>
    </Rectangle>
    <Rectangle Fill="{DynamicResource PanelGlassTint}" IsHitTestVisible="False"/>
    <Rectangle Fill="{DynamicResource PanelGlaze}" IsHitTestVisible="False"/>
    <ContentControl x:Name="Body" Margin="1" Focusable="False" HorizontalContentAlignment="Stretch" VerticalContentAlignment="Stretch"/>
    <Border BorderThickness="1" CornerRadius="12" BorderBrush="{DynamicResource PanelGlassRim}" IsHitTestVisible="False"/>
</Grid>
'@)
    $clip = [Windows.Media.RectangleGeometry]::new()
    $clip.RadiusX = 12
    $clip.RadiusY = 12
    $root.Clip = $clip
    $root.Add_SizeChanged({
        param($sender,$eventArgs)
        $clip.Rect = [Windows.Rect]::new([Windows.Point]::new(0,0),$eventArgs.NewSize)
    }.GetNewClosure())
    $content = $Window.Content
    $Window.Content = $null
    $root.FindName('Body').Content = $content
    $Window.Content = $root
    $Window.Background = [Windows.Media.Brushes]::Transparent
    $wallpaperLayer = $root.FindName('Wallpaper')
    return [pscustomobject]@{
        Root=$root; Crop=$wallpaperLayer.Fill; WallpaperLayer=$wallpaperLayer
        Material=''; FallbackAppearance='Dark'; NextAppearanceCheck=[datetime]::MinValue
    }
}

function Set-PrismPanelGlass {
    param([Parameter(Mandatory)]$Dock, $Wallpaper, [bool]$Playing = $false,
          [ValidateSet('classic','frost','prism','smoke','fluted')][string]$Material = 'classic',
          [ValidateSet('Auto','Light','Dark','HighContrast')][string]$Appearance = 'Auto')
    $glass = $Dock.Glass
    $window = $Dock.Panel.Window
    if (-not $window.IsVisible -and -not $Dock.Dialogs.Count) {
        if ($glass.Crop.Visual) { $glass.Crop.Visual = $null }
        return
    }
    if ($Appearance -eq 'Auto') {
        if ([Windows.SystemParameters]::HighContrast) { $Appearance = 'HighContrast' }
        elseif ($Dock.Chip.IsVisible -and $Dock.Chip.Tag.Palette) { $Appearance = $Dock.Chip.Tag.Palette.Split('/')[0] }
        else {
            # A narrow or fullscreen host can open the panel without a title-bar chip.
            $now = [datetime]::UtcNow
            if ($now -ge $glass.NextAppearanceCheck) {
                $preferLight = [Microsoft.Win32.Registry]::GetValue(
                    'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize','AppsUseLightTheme',1)
                $glass.FallbackAppearance = if ($preferLight -eq 0) { 'Dark' } else { 'Light' }
                $glass.NextAppearanceCheck = $now.AddSeconds(2)
            }
            $Appearance = $glass.FallbackAppearance
        }
    }
    $paint = $Playing -and $Wallpaper -and -not $Wallpaper.Closed -and $Appearance -ne 'HighContrast'
    Set-PrismWindowGlass -Window $window -Glass $glass -Wallpaper $Wallpaper -Paint $paint -Material $Material -Appearance $Appearance
    foreach ($dialog in $Dock.Dialogs) {
        Set-PrismWindowGlass -Window $dialog.Window -Glass $dialog.Glass -Wallpaper $Wallpaper -Paint $paint -Material $Material -Appearance $Appearance
    }
}

function Set-PrismWindowGlass {
    param($Window, $Glass, $Wallpaper, [bool]$Paint, [string]$Material, [string]$Appearance)
    Set-PrismPanelPalette -Window $Window -Appearance $Appearance -Material $Material
    if (-not $Paint -or -not $Window.IsVisible) {
        if ($glass.Crop.Visual) { $glass.Crop.Visual = $null }
        return
    }
    $canvas = $Wallpaper.Canvas
    $layer = $glass.WallpaperLayer
    if (-not [Windows.PresentationSource]::FromVisual($canvas) -or -not [Windows.PresentationSource]::FromVisual($layer) -or
        $layer.ActualWidth -le 0 -or $layer.ActualHeight -le 0) {
        if ($glass.Crop.Visual) { $glass.Crop.Visual = $null }
        return
    }
    # Include the blur overscan, negative monitor coordinates, wallpaper zoom and
    # each HWND's own DPI transform. Moving either window updates only the crop.
    $near = $canvas.PointFromScreen($layer.PointToScreen([Windows.Point]::new(0,0)))
    $far = $canvas.PointFromScreen($layer.PointToScreen([Windows.Point]::new($layer.ActualWidth,$layer.ActualHeight)))
    $region = [Windows.Rect]::new($near,$far)
    if ($glass.Crop.Viewbox -ne $region) { $glass.Crop.Viewbox = $region }
    if ($glass.Crop.Visual -ne $canvas) { $glass.Crop.Visual = $canvas }
    if ($glass.Material -ne $Material) {
        $radii = @{ classic=15; frost=24; prism=13; smoke=17; fluted=10 }
        $layer.Effect.Radius = $radii[$Material]
        $glass.Material = $Material
    }
}
