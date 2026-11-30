# Run with Windows PowerShell 5.1 in an STA session.
[CmdletBinding()]
param([string]$VideoSample)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Run this test with powershell.exe -STA.'
}

function Assert-PrismTest([bool]$Value, [string]$Message) {
    if (-not $Value) { throw $Message }
}

$scriptFiles = @(Get-Item -LiteralPath (Join-Path $root 'Start-Prism.ps1'))
foreach ($folder in 'src','scripts','tests') {
    $scriptFiles += Get-ChildItem -LiteralPath (Join-Path $root $folder) -Filter '*.ps1' -File
}
foreach ($scriptFile in $scriptFiles) {
    $tokens = $null
    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile(
        $scriptFile.FullName, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) {
        throw ("{0}: {1}" -f $scriptFile.Name, $parseErrors[0].Message)
    }
}

Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase,System.Xaml,System.Drawing
Add-Type -Path (Join-Path $root 'src/PrismNative.cs')
. (Join-Path $root 'src/PrismWallpaper.ps1')
. (Join-Path $root 'src/PrismPanel.ps1')
. (Join-Path $root 'src/PrismSettings.ps1')

function Wait-PrismMedia([scriptblock]$Condition, [int]$Seconds = 10) {
    $limit = [DateTime]::UtcNow.AddSeconds($Seconds)
    do {
        $frame = New-Object Windows.Threading.DispatcherFrame
        $timer = New-Object Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(80)
        $timer.Add_Tick({ $timer.Stop(); $frame.Continue = $false }.GetNewClosure())
        $timer.Start()
        [Windows.Threading.Dispatcher]::PushFrame($frame)
        if (& $Condition) { return $true }
    } while ([DateTime]::UtcNow -lt $limit)
    return $false
}

$panel = $null
$wall = $null
$session = $null
$tempImage = Join-Path ([IO.Path]::GetTempPath()) ('prism-test-' + [guid]::NewGuid() + '.png')
$tempConfig = [IO.Path]::ChangeExtension($tempImage, '.json')
$brokenVideo = [IO.Path]::ChangeExtension($tempImage, '.mp4')
try {
    $settings = Read-PrismSettings -File $tempConfig
    Assert-PrismTest ($settings.Preset -eq 'Crystal') 'Default preset mismatch.'
    Save-PrismSettings -File $tempConfig -Settings $settings
    $settings.Strength = 31
    $settings.Path = $tempImage
    Save-PrismSettings -File $tempConfig -Settings $settings
    $reloaded = Read-PrismSettings -File $tempConfig
    Assert-PrismTest (($reloaded.Strength -eq 31) -and ($reloaded.Path -eq $tempImage) -and ($reloaded.Preset -eq '')) 'Custom settings must round-trip without claiming a named preset.'
    $settings.Remove('Material')
    Save-PrismSettings $tempConfig $settings
    $legacy = Read-PrismSettings $tempConfig
    Assert-PrismTest ($legacy.Material -eq 'classic' -and $legacy.Strength -eq 31 -and $legacy.Path -eq $tempImage) 'A legacy custom blend must retain its classic surface and wallpaper.'

    $panel = New-PrismPanel
    foreach ($name in 'Window','Start','Stop','BuiltIn','Browse','Preset','Strength','Blur','SourceLabel','Status') {
        Assert-PrismTest ($null -ne $panel.$name) "Missing panel control: $name"
    }
    foreach ($preset in 'Crisp','Crystal','Focus','Frost','Prism','Smoke','Fluted') {
        $panel.Preset.SelectedValue = $preset
        Assert-PrismTest ($panel.Preset.SelectedItem.Id -eq $preset) "Missing preset: $preset"
    }
    $panel.Strength.Value = 21
    $panel.Blur.Value = 7
    Assert-PrismTest ($panel.Window.FindName('StrengthDisplay').Text -eq '21%') 'Strength display did not update.'
    Assert-PrismTest ($panel.Window.FindName('BlurDisplay').Text -eq '7') 'Blur display did not update.'

    $mediaError = @{ Message = $null }
    $onMediaError = { param($description) $mediaError.Message = $description }.GetNewClosure()
    $wall = New-PrismWallpaper -OnMediaError $onMediaError
    Assert-PrismTest ($wall.Window -is [Windows.Window]) 'Wallpaper did not create its WPF window.'
    Assert-PrismTest (-not $wall.Window.ShowActivated) 'Wallpaper window would activate on show.'
    Assert-PrismTest (-not $wall.Window.ShowInTaskbar) 'Wallpaper would create another taskbar button.'
    Set-PrismWallpaper -Wallpaper $wall -Path $null
    Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $true
    Set-PrismWallpaperBlur -Wallpaper $wall -Radius 0
    Set-PrismWallpaperBlur -Wallpaper $wall -Radius 12
    Assert-PrismTest ($wall.Canvas.Effect.Radius -eq 12) 'Wallpaper blur did not apply.'
    Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $false

    $bitmap = New-Object Drawing.Bitmap 2,2
    try {
        $bitmap.SetPixel(0,0,[Drawing.Color]::Crimson)
        $bitmap.Save($tempImage,[Drawing.Imaging.ImageFormat]::Png)
    } finally { $bitmap.Dispose() }
    Set-PrismWallpaper -Wallpaper $wall -Path $tempImage
    Assert-PrismTest ($wall.Mode -eq 'Image' -and $wall.Picture.Source.PixelWidth -eq 2) 'PNG was not decoded.'
    # The decoder should release local images after loading, so users can move them.
    [IO.File]::Delete($tempImage)
    Assert-PrismTest (-not [IO.File]::Exists($tempImage)) 'Wallpaper kept the image file locked.'
    Set-PrismWallpaper -Wallpaper $wall -Path $null
    Assert-PrismTest ($wall.Mode -eq 'Aurora' -and $wall.Clocks.Count -gt 0) 'The built-in animation did not initialize.'
    Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $true
    Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $false
    if ($VideoSample) {
        $wall.Window.Show() # Already configured off-screen with ShowActivated disabled.
        Set-PrismWallpaper -Wallpaper $wall -Path $VideoSample
        Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $true
        $decoded = Wait-PrismMedia { $null -ne $wall.Media -and $wall.Media.NaturalVideoWidth -gt 0 -and $wall.Media.Position.TotalSeconds -gt 0.2 }
        Assert-PrismTest $decoded 'Windows could not decode and advance the selected test video.'
        Assert-PrismTest ($wall.Media.IsMuted -and $wall.Media.Volume -eq 0) 'Video playback must be muted.'
        $duration = $wall.Media.NaturalDuration.TimeSpan.TotalSeconds
        Assert-PrismTest ($duration -gt 1) 'The test video must be longer than one second.'
        $seekTo = $duration - 0.4
        $loopState = @{ Ended = $false }
        $wall.Media.Add_MediaEnded({ $loopState.Ended = $true }.GetNewClosure())
        $wall.Media.Position = [TimeSpan]::FromSeconds($seekTo)
        $looped = Wait-PrismMedia { $loopState.Ended -and $wall.Media.Position.TotalSeconds -gt 0.1 -and $wall.Media.Position.TotalSeconds -lt ($seekTo - 0.3) }
        Assert-PrismTest $looped 'Playback did not loop after reaching the end.'
        Write-Output 'PASS: Windows decoded the supplied local video, advanced playback, muted it and looped it.'
        [IO.File]::WriteAllText($brokenVideo, 'invalid test media')
        Set-PrismWallpaper -Wallpaper $wall -Path $brokenVideo
        $recovered = Wait-PrismMedia { $wall.Mode -eq 'Aurora' -and $null -eq $wall.Media -and $mediaError.Message }
        Assert-PrismTest $recovered 'A corrupt video did not restore the animated wallpaper and report a decoder error.'
        Set-PrismWallpaperBlur -Wallpaper $wall -Radius 9
        Assert-PrismTest ($wall.Canvas.Effect.Radius -eq 9) 'Wallpaper controls stopped working after a decoder error.'
        Write-Output 'PASS: corrupt video restored the built-in wallpaper, reported a decoder error and left the controls responsive.'
    }
    # Construct the real native bridge on our own hidden HWND. A minimized or
    # absent Codex window must not prevent enabling and stopping the helper.
    $ownHandle = [Windows.Interop.WindowInteropHelper]::new($wall.Window).EnsureHandle()
    $wallWindow = $wall.Window
    $setOpacity = [Action[double]]{ param($alpha) $wallWindow.Opacity = $alpha }.GetNewClosure()
    $session = [CodexPrism.PrismWindowSession]::new($ownHandle, $setOpacity)
    $null = $session.Tick(100)
    Assert-PrismTest (-not $session.Active) 'An invisible wallpaper session must report inactive.'
} finally {
    if ($session) { $session.Dispose() }
    if ($wall) { Close-PrismWallpaper -Wallpaper $wall }
    if ($panel) { $panel.Window.Close() }
    if ([IO.File]::Exists($tempImage)) { [IO.File]::Delete($tempImage) }
    if ([IO.File]::Exists($tempConfig)) { [IO.File]::Delete($tempConfig) }
    if ([IO.File]::Exists($brokenVideo)) { [IO.File]::Delete($brokenVideo) }
}
Write-Output 'PASS: PowerShell syntax, native compilation, config round-trip, control bindings, source switching, image file release and playback controls.'
