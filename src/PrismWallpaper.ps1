function New-PrismWallpaper {
    param([scriptblock]$OnMediaError)

    if (-not ('CodexPrism.PrismWindowShape' -as [type])) {
        $references = @([Windows.FrameworkElement].Assembly.Location, [Windows.Media.Geometry].Assembly.Location,
                        [Windows.Rect].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location)
        Add-Type -Path (Join-Path $PSScriptRoot 'PrismWindowShape.cs') -ReferencedAssemblies $references
    }
    $markup = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Prism Wallpaper" Width="640" Height="360"
        WindowStartupLocation="Manual" Left="-32000" Top="-32000"
        WindowStyle="None" ResizeMode="NoResize" AllowsTransparency="True"
        ShowInTaskbar="False" ShowActivated="False" Focusable="False" Background="Transparent">
    <Grid Background="#101D31" ClipToBounds="True" IsHitTestVisible="False">
        <Grid x:Name="WallCanvas" ClipToBounds="True">
            <Viewbox x:Name="Aurora" Stretch="UniformToFill" ClipToBounds="True">
                <Canvas Width="1280" Height="800" ClipToBounds="True">
                    <Canvas.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                            <GradientStop Offset="0" Color="#16304B"/><GradientStop Offset="0.46" Color="#185755"/>
                            <GradientStop Offset="0.76" Color="#474568"/><GradientStop Offset="1" Color="#212740"/>
                        </LinearGradientBrush>
                    </Canvas.Background>
                    <Path Data="M -320,590 C 100,780 330,250 660,300 C 950,340 1120,70 1600,80 L 1600,-180 L -320,-180 Z">
                        <Path.RenderTransform><TranslateTransform x:Name="FarMotion"/></Path.RenderTransform>
                        <Path.Fill>
                            <LinearGradientBrush StartPoint="0.55,0.05" EndPoint="0.66,0.94">
                                <GradientStop Offset="0" Color="#003DCACB"/><GradientStop Offset="0.42" Color="#3D3CA7BD"/>
                                <GradientStop Offset="0.70" Color="#C563CBD5"/><GradientStop Offset="0.94" Color="#FAAAF0C5"/>
                                <GradientStop Offset="1" Color="#977ECAB5"/>
                            </LinearGradientBrush>
                        </Path.Fill>
                    </Path>
                    <Path Data="M -300,490 C 45,660 270,408 530,378 C 930,320 1070,490 1590,150 L 1590,85 C 1030,475 870,220 510,306 C 220,374 125,551 -300,362 Z">
                        <Path.RenderTransform><TranslateTransform x:Name="NearMotion"/></Path.RenderTransform>
                        <Path.Fill>
                            <LinearGradientBrush StartPoint="0,0.8" EndPoint="1,0.1">
                                <GradientStop Offset="0" Color="#6283F9C0"/><GradientStop Offset="0.33" Color="#EBA5F4BE"/>
                                <GradientStop Offset="0.68" Color="#ADA6EFFF"/><GradientStop Offset="1" Color="#76C3B7F4"/>
                            </LinearGradientBrush>
                        </Path.Fill>
                    </Path>
                    <Path Data="M -260,860 C 120,440 404,640 690,472 C 1060,244 1170,344 1530,60 L 1530,925 L -260,925 Z">
                        <Path.RenderTransform><TranslateTransform x:Name="LowMotion"/></Path.RenderTransform>
                        <Path.Fill>
                            <LinearGradientBrush StartPoint="0.44,0" EndPoint="0.55,1">
                                <GradientStop Offset="0" Color="#57A1A9F0"/><GradientStop Offset="0.5" Color="#3A9C8DC7"/>
                                <GradientStop Offset="1" Color="#B2262D4C"/>
                            </LinearGradientBrush>
                        </Path.Fill>
                    </Path>
                </Canvas>
            </Viewbox>
            <Image x:Name="Picture" Stretch="UniformToFill" Visibility="Collapsed"/>
        </Grid>
        <!-- Material layers stay separate from WallCanvas and its media-only blur. -->
        <Grid x:Name="FrostGlass" Visibility="Collapsed">
            <Grid.Background>
                <RadialGradientBrush Center="0.5,0.54" GradientOrigin="0.5,0.54" RadiusX="0.67" RadiusY="0.69">
                    <GradientStop Offset="0" Color="#29D8ECF1"/>
                    <GradientStop Offset="0.6" Color="#48D6EAF1"/>
                    <GradientStop Offset="0.9" Color="#A1EDF6F7"/>
                    <GradientStop Offset="1" Color="#CBF8FBFF"/>
                </RadialGradientBrush>
            </Grid.Background>
            <Rectangle x:Name="FrostGrain" Opacity="0.20" RenderOptions.BitmapScalingMode="NearestNeighbor"/>
        </Grid>
        <Grid x:Name="PrismaticGlass" Visibility="Collapsed">
            <Grid.Background>
                <LinearGradientBrush StartPoint="0.02,0.02" EndPoint="0.93,0.86">
                    <GradientStop Offset="0" Color="#790CC4D9"/>
                    <GradientStop Offset="0.18" Color="#24419CFF"/>
                    <GradientStop Offset="0.32" Color="#29A376FC"/>
                    <GradientStop Offset="0.38" Color="#91E5A1F4"/>
                    <GradientStop Offset="0.425" Color="#72FCDEBA"/>
                    <GradientStop Offset="0.48" Color="#4599F0EB"/>
                    <GradientStop Offset="0.58" Color="#006EDBFF"/>
                    <GradientStop Offset="1" Color="#73536DDD"/>
                </LinearGradientBrush>
            </Grid.Background>
            <Border x:Name="PrismRim" BorderThickness="3">
                <Border.BorderBrush>
                    <LinearGradientBrush StartPoint="0,0.1" EndPoint="1,0.9">
                        <GradientStop Offset="0" Color="#D488FFFF"/>
                        <GradientStop Offset="0.36" Color="#E5FFA6EF"/>
                        <GradientStop Offset="0.57" Color="#AFFFDBA0"/>
                        <GradientStop Offset="0.82" Color="#D984D8FF"/>
                        <GradientStop Offset="1" Color="#BCC997FA"/>
                    </LinearGradientBrush>
                </Border.BorderBrush>
            </Border>
        </Grid>
        <Rectangle x:Name="SmokeGlass" Visibility="Collapsed">
            <Rectangle.Fill>
                <RadialGradientBrush Center="0.40,0.32" GradientOrigin="0.39,0.29" RadiusX="0.88" RadiusY="0.89">
                    <GradientStop Offset="0" Color="#59414A52"/>
                    <GradientStop Offset="0.55" Color="#871E252C"/>
                    <GradientStop Offset="0.85" Color="#B60E141B"/>
                    <GradientStop Offset="1" Color="#DC0E1016"/>
                </RadialGradientBrush>
            </Rectangle.Fill>
        </Rectangle>
        <Rectangle x:Name="FlutedGlass" Visibility="Collapsed">
            <Rectangle.Fill>
                <LinearGradientBrush MappingMode="Absolute" StartPoint="0,0" EndPoint="24,0" SpreadMethod="Repeat">
                    <GradientStop Offset="0" Color="#94607186"/>
                    <GradientStop Offset="0.11" Color="#D5DAF4FD"/>
                    <GradientStop Offset="0.29" Color="#6AB5D8ED"/>
                    <GradientStop Offset="0.57" Color="#0C98BECE"/>
                    <GradientStop Offset="0.81" Color="#44394755"/>
                    <GradientStop Offset="0.95" Color="#81516176"/>
                    <GradientStop Offset="1" Color="#94607186"/>
                </LinearGradientBrush>
            </Rectangle.Fill>
        </Rectangle>
        <Border x:Name="OuterRim" IsHitTestVisible="False" Margin="1" BorderThickness="1">
            <Border.Background>
                <LinearGradientBrush StartPoint="0.12,0" EndPoint="0.9,1">
                    <GradientStop Offset="0" Color="#24ECFAFF"/>
                    <GradientStop Offset="0.3" Color="#0AEBFBFF"/>
                    <GradientStop Offset="0.55" Color="#00FFFFFF"/>
                    <GradientStop Offset="1" Color="#0BB7D7EF"/>
                </LinearGradientBrush>
            </Border.Background>
            <Border.BorderBrush>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                    <GradientStop Offset="0" Color="#9BEEF9FF"/>
                    <GradientStop Offset="0.58" Color="#21DFFAFF"/>
                    <GradientStop Offset="1" Color="#3EE9F7FF"/>
                </LinearGradientBrush>
            </Border.BorderBrush>
        </Border>
    </Grid>
</Window>
'@
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    # One repeatable grayscale tile produces grain without a per-frame noise generator.
    $noise = [byte[]]::new(64 * 64)
    [Random]::new(431960).NextBytes($noise)
    $tile = [Windows.Media.Imaging.BitmapSource]::Create(64,64,96,96,[Windows.Media.PixelFormats]::Gray8,$null,$noise,64)
    $tile.Freeze()
    $grain = [Windows.Media.ImageBrush]::new($tile)
    $grain.ViewportUnits = 'Absolute'
    $grain.Viewport = [Windows.Rect]::new(0,0,64,64)
    $grain.TileMode = 'Tile'
    $grain.Freeze()
    $window.FindName('FrostGrain').Fill = $grain
    $wall = [pscustomobject]@{
        Window = $window
        Shape = [CodexPrism.PrismWindowShape]::new($window.Content, $window.FindName('OuterRim'), $window.FindName('PrismRim'))
        Canvas = $window.FindName('WallCanvas')
        Aurora = $window.FindName('Aurora')
        Picture = $window.FindName('Picture')
        Material = 'classic'
        MaterialLayers = @{
            frost = $window.FindName('FrostGlass')
            prism = $window.FindName('PrismaticGlass')
            smoke = $window.FindName('SmokeGlass')
            fluted = $window.FindName('FlutedGlass')
        }
        Media = $null
        Mode = 'Aurora'
        Playing = $false
        Closed = $false
        Clocks = New-Object System.Collections.ArrayList
        OnMediaError = $OnMediaError
    }
    $motions = @(
        @{ Name = 'FarMotion'; Axis = [Windows.Media.TranslateTransform]::YProperty; From = -36; To = 44; Seconds = 17 }
        @{ Name = 'NearMotion'; Axis = [Windows.Media.TranslateTransform]::YProperty; From = 26; To = -34; Seconds = 13 }
        @{ Name = 'LowMotion'; Axis = [Windows.Media.TranslateTransform]::XProperty; From = -42; To = 72; Seconds = 21 }
    )
    foreach ($motion in $motions) {
        $animation = New-Object Windows.Media.Animation.DoubleAnimation
        $animation.From = [double]$motion.From
        $animation.To = [double]$motion.To
        $animation.Duration = [Windows.Duration]::new([timespan]::FromSeconds($motion.Seconds))
        $animation.AutoReverse = $true
        $animation.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $animation.EasingFunction = New-Object Windows.Media.Animation.SineEase
        $animation.EasingFunction.EasingMode = [Windows.Media.Animation.EasingMode]::EaseInOut
        [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($animation, 24)
        $clock = $animation.CreateClock($true)
        $window.FindName($motion.Name).ApplyAnimationClock($motion.Axis, $clock)
        $clock.Controller.Pause()
        [void]$wall.Clocks.Add($clock)
    }
    return $wall
}

function Set-PrismGlassMaterial {
    param(
        [Parameter(Mandatory)]$Wallpaper,
        [Parameter(Mandatory)][ValidateSet('classic','frost','prism','smoke','fluted')][string]$Material
    )
    if ($Wallpaper.Closed -or $Wallpaper.Material -eq $Material) { return }
    $previous = $Wallpaper.MaterialLayers[$Wallpaper.Material]
    if ($previous) { $previous.Visibility = 'Collapsed' }
    $Wallpaper.Material = $Material.ToLowerInvariant()
    $next = $Wallpaper.MaterialLayers[$Wallpaper.Material]
    if ($next) { $next.Visibility = 'Visible' }
}

function Set-PrismWallpaperBlur {
    param([Parameter(Mandatory)]$Wallpaper, [ValidateRange(0,32)][int]$Radius)

    if ($Radius -eq 0) {
        $Wallpaper.Canvas.Effect = $null
    } else {
        $effect = $Wallpaper.Canvas.Effect
        if (-not $effect) {
            $effect = New-Object Windows.Media.Effects.BlurEffect
            $effect.RenderingBias = [Windows.Media.Effects.RenderingBias]::Performance
            $Wallpaper.Canvas.Effect = $effect
        }
        $effect.Radius = $Radius
    }
    # Overscan by the blur radius so the compositor never blends an empty edge.
    $Wallpaper.Canvas.Margin = [Windows.Thickness]::new(-1.0 * $Radius)
}

function Set-PrismWallpaperPlayback {
    param([Parameter(Mandatory)]$Wallpaper, [Parameter(Mandatory)][bool]$Playing)

    if ($Wallpaper.Closed) { return }
    $Wallpaper.Playing = $Playing
    foreach ($clock in $Wallpaper.Clocks) {
        if ($Playing -and $Wallpaper.Mode -eq 'Aurora') {
            $clock.Controller.Resume()
        } else {
            $clock.Controller.Pause()
        }
    }
    if ($Wallpaper.Media) {
        if ($Playing) { $Wallpaper.Media.Play() } else { $Wallpaper.Media.Pause() }
    }
}

function Set-PrismWallpaper {
    param([Parameter(Mandatory)]$Wallpaper, [AllowEmptyString()][string]$Path, [scriptblock]$BeforeApply)

    if ($Wallpaper.Closed) { throw '壁纸窗口已关闭。' }
    $mode = 'Aurora'
    $bitmap = $null
    $media = $null
    if ($Path) {
        $file = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($file -isnot [System.IO.FileInfo]) { throw '请选择一个图片或视频文件。' }
        $uri = [Uri]::new($file.FullName, [UriKind]::Absolute)
        if ($file.Extension.ToLowerInvariant() -in '.jpg','.jpeg','.png','.bmp','.tif','.tiff') {
            $bitmap = New-Object Windows.Media.Imaging.BitmapImage
            $bitmap.BeginInit()
            $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bitmap.UriSource = $uri
            $bitmap.EndInit()
            $bitmap.Freeze()
            $mode = 'Image'
        } elseif ($file.Extension.ToLowerInvariant() -in '.mp4','.m4v','.wmv','.mov','.webm') {
            $media = New-Object Windows.Controls.MediaElement
            $media.LoadedBehavior = [Windows.Controls.MediaState]::Manual
            $media.UnloadedBehavior = [Windows.Controls.MediaState]::Close
            $media.Stretch = [Windows.Media.Stretch]::UniformToFill
            $media.IsMuted = $true
            $media.Volume = 0
            $media.Focusable = $false
            $media.IsHitTestVisible = $false
            $wall = $Wallpaper
            $media.Add_MediaEnded({
                param($sender, $eventArgs)
                if ($wall.Media -eq $sender -and $wall.Playing -and -not $wall.Closed) {
                    $sender.Position = [timespan]::Zero
                    $sender.Play()
                }
            }.GetNewClosure())
            $media.Add_MediaFailed({
                param($sender, $eventArgs)
                if ($wall.Media -eq $sender -and -not $wall.Closed) {
                    Set-PrismWallpaper -Wallpaper $wall -Path ''
                    if ($wall.OnMediaError) {
                        & $wall.OnMediaError 'Windows 无法解码此视频，已切回内置极光。可尝试 H.264 编码的 MP4。'
                    }
                }
            }.GetNewClosure())
            $mode = 'Video'
        } else {
            throw '请选择支持的图片或视频格式。'
        }
    }
    if ($BeforeApply) { & $BeforeApply }
    if ($Wallpaper.Media) {
        $oldMedia = $Wallpaper.Media
        $Wallpaper.Media = $null
        $oldMedia.Close()
        $Wallpaper.Canvas.Children.Remove($oldMedia)
    }
    $Wallpaper.Mode = $mode
    $Wallpaper.Aurora.Visibility = if ($mode -eq 'Aurora') { 'Visible' } else { 'Collapsed' }
    $Wallpaper.Picture.Visibility = if ($mode -eq 'Image') { 'Visible' } else { 'Collapsed' }
    $Wallpaper.Picture.Source = $bitmap
    if ($media) {
        $Wallpaper.Media = $media
        [void]$Wallpaper.Canvas.Children.Add($media)
        $media.Source = $uri
    }
    Set-PrismWallpaperPlayback -Wallpaper $Wallpaper -Playing $Wallpaper.Playing
}

function Close-PrismWallpaper {
    param([Parameter(Mandatory)]$Wallpaper)

    if ($Wallpaper.Closed) { return }
    $Wallpaper.Closed = $true
    foreach ($clock in $Wallpaper.Clocks) { $clock.Controller.Remove() }
    if ($Wallpaper.Media) {
        $Wallpaper.Media.Close()
        $Wallpaper.Media = $null
    }
    $Wallpaper.Picture.Source = $null
    $Wallpaper.Window.Close()
}
