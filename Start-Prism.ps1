#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$StartMinimized,
    [string]$SettingsPath = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism\settings.json')
)

$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'src'
$settingsFile = [IO.Path]::GetFullPath($SettingsPath)
$session = $null
$script:enginePlayer = $null
$wall = $null
$timer = $null
$signal = $null
$gate = $null
$ownsGate = $false
$script:updating = $false
$script:enabled = $true
$script:notice = ''
$script:dirty = $false
$script:lastEdit = [datetime]::MinValue
$script:playing = $false
$statusLabels = @{
    'Active' = '壁纸已显示在 Codex 窗口'
    'Waiting for Codex' = '等待打开 Codex 桌面版'
    'Codex is set to always on top' = '请关闭 Codex 窗口的「始终置顶」'
    'Waiting for Codex window bounds' = '等待 Codex 窗口完成布局'
    'Waiting for Codex window position' = '正在跟随 Codex 窗口'
    'Waiting for Codex window order' = '正在等待 Codex 窗口就绪'
}

function Set-StatusText {
    param([string]$Text)
    if ($script:notice) { $Text = "$Text  $script:notice" }
    if ($panel.Status.Text -ne $Text) { $panel.Status.Text = $Text }
}

function Mark-SettingsChanged {
    $script:dirty = $true
    $script:lastEdit = [datetime]::UtcNow
}

function Close-EnginePlayer {
    if ($script:enginePlayer) {
        $script:enginePlayer.Dispose()
        $script:enginePlayer = $null
    }
}

function Select-WallpaperSource {
    param([AllowEmptyString()][string]$Path)
    $script:notice = ''
    if ($Path -and -not [IO.File]::Exists($Path)) { throw '找不到所选的壁纸文件。' }
    Set-PrismWallpaper -Wallpaper $wall -Path $Path
    Close-EnginePlayer
    $settings.Path = $Path
    $settings.ProjectPath = ''
    $panel.SourceLabel.Text = if ($Path) { [IO.Path]::GetFileName($Path) } else { '内置动态极光' }
    $panel.SourceLabel.ToolTip = if ($Path) { $Path } else { $null }
}

function Select-LibraryWallpaper {
    param($Item, [switch]$UseEngine)
    if (-not $Item) { throw '未找到壁纸项目，请刷新 Wallpaper Engine 壁纸库。' }
    $directVideo = $Item.Type -eq 'video' -and
        [IO.Path]::GetExtension($Item.FilePath) -in '.mp4','.m4v','.wmv','.mov','.webm'
    if ($directVideo -and -not $UseEngine) {
        Select-WallpaperSource $Item.FilePath
    } elseif ($Item.Type -in 'scene','web','video') {
        $engine = Find-PrismWallpaperEngine
        if (-not $engine) { throw '未找到 Wallpaper Engine。请先在 Steam 中安装并启动它。' }
        $next = New-PrismEnginePlayer -EnginePath $engine -ProjectPath $Item.ProjectPath
        try {
            Select-WallpaperSource ''
            $script:enginePlayer = $next
        } catch {
            $next.Dispose()
            throw
        }
    } else { throw '请选择视频、场景或网页类型的 Wallpaper Engine 壁纸。' }
    $settings.Path = ''
    $settings.ProjectPath = $Item.ProjectPath
    $panel.SourceLabel.Text = $Item.Title
    $panel.SourceLabel.ToolTip = $Item.ProjectPath
}

function Select-SavedProject {
    param([string]$ProjectPath)
    if (-not $ProjectPath -or -not [IO.File]::Exists($ProjectPath)) {
        throw '未找到本地项目。请在「Wallpaper Engine 壁纸库」中选择已下载的壁纸。'
    }
    $item = Get-PrismLibraryItem -Directory ([IO.Path]::GetDirectoryName($ProjectPath))
    Select-LibraryWallpaper $item
}

function Sync-Wallpaper {
    if ($script:enabled) {
        $nativeStatus = $session.Tick(100 - [int]$settings.Strength)
        $active = $session.Active
    } else {
        $nativeStatus = '已暂停'
        $active = $false
    }
    if ($script:playing -ne $active) {
        Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $active
        $script:playing = $active
    }
    if ($script:enginePlayer) {
        try {
            $script:enginePlayer.Tick($active)
            if ($script:enginePlayer.HasFrame -and $wall.Mode -ne 'Engine') {
                $wall.Picture.Source = $script:enginePlayer.Frame
                $wall.Picture.Visibility = 'Visible'
                $wall.Aurora.Visibility = 'Collapsed'
                $wall.Mode = 'Engine'
                Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $active
            } elseif ($active -and -not $script:enginePlayer.HasFrame) {
                $nativeStatus = '正在连接 Wallpaper Engine 播放窗口…'
            }
        } catch {
            $engineError = $_.Exception.GetBaseException().Message
            $lastProject = $settings.ProjectPath
            Select-WallpaperSource ''
            $settings.ProjectPath = $lastProject
            $script:notice = "Wallpaper Engine 播放失败。$engineError"
        }
    }
    if ($statusLabels.ContainsKey($nativeStatus)) { $nativeStatus = $statusLabels[$nativeStatus] }
    Set-StatusText $nativeStatus
}

function New-WindowSession {
    $hwnd = [System.Windows.Interop.WindowInteropHelper]::new($wall.Window).Handle
    $overlayWindow = $wall.Window
    $setOpacity = { param([double]$alpha) $overlayWindow.Opacity = $alpha }.GetNewClosure()
    [CodexPrism.PrismWindowSession]::new($hwnd, [Action[double]]$setOpacity)
}

function Show-PrismControls {
    if ($panel.Window.WindowState -eq 'Minimized') { $panel.Window.WindowState = 'Normal' }
    $panel.Window.Show()
    [void]$panel.Window.Activate()
}

try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    Add-Type -Path (Join-Path $src 'PrismNative.cs')
    if ($Check) {
        [CodexPrism.PrismWindowSession]::DescribeTarget()
        return
    }
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        throw '请使用 Start-Prism.cmd 启动，或在 Windows PowerShell 中添加 -STA。'
    }
    . (Join-Path $src 'PrismPanel.ps1')
    . (Join-Path $src 'PrismLibraryPicker.ps1')
    . (Join-Path $src 'PrismWallpaper.ps1')
    . (Join-Path $src 'PrismSettings.ps1')
    . (Join-Path $src 'PrismLibrary.ps1')
    . (Join-Path $src 'PrismEngine.ps1')

    $id = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $gate = [Threading.Mutex]::new($false, "Local\CodexWallpaperPrism.$id")
    try { $ownsGate = $gate.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsGate = $true }
    $signal = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::AutoReset, "Local\CodexWallpaperPrism.Show.$id")
    if (-not $ownsGate) { [void]$signal.Set(); return }

    try { $settings = Read-PrismSettings $settingsFile } catch {
        $settings = New-PrismSettings
        $script:notice = '已使用默认设置，原设置文件无法读取。'
    }
    $presets = Get-PrismPresets
    $panel = New-PrismPanel
    $wall = New-PrismWallpaper -OnMediaError {
        param($message)
        $lastProject = $settings.ProjectPath
        try {
            if ($lastProject) {
                $item = Get-PrismLibraryItem -Directory ([IO.Path]::GetDirectoryName($lastProject))
                Select-LibraryWallpaper $item -UseEngine
                $script:notice = '正在使用 Wallpaper Engine 解码这张视频壁纸。'
                return
            }
            Select-WallpaperSource ''
            Mark-SettingsChanged
            $script:notice = $message
        } catch {
            $mediaError = $_.Exception.GetBaseException().Message
            Select-WallpaperSource ''
            $settings.ProjectPath = $lastProject
            $script:notice = "视频解码失败。$mediaError"
        }
    }
    # WPF starts layout and rendering on Show. The native session controls visibility afterwards.
    $wall.Window.WindowStartupLocation = 'Manual'
    $wall.Window.Left = -32000
    $wall.Window.Top = -32000
    $wall.Window.Show()
    $session = New-WindowSession
    $startupNotice = $script:notice
    try {
        $project = $settings.ProjectPath
        if (-not $project -and -not [IO.File]::Exists($settingsFile)) {
            $project = Get-PrismCurrentWallpaperProject
        }
        if ($project) { Select-SavedProject $project } else { Select-WallpaperSource $settings.Path }
    } catch {
        $startupNotice = "已切回内置极光。$($_.Exception.GetBaseException().Message)"
        Select-WallpaperSource ''
    }
    $script:notice = $startupNotice
    Set-PrismWallpaperBlur -Wallpaper $wall -Radius $settings.Blur
    Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $false
    $panel.Preset.SelectedItem = $settings.Preset
    $panel.Strength.Value = $settings.Strength
    $panel.Blur.Value = $settings.Blur
    $panel.Start.IsEnabled = $false

    $panel.Library.Add_Click({
        try {
            $picked = Select-PrismLibraryWallpaper -Owner $panel.Window -InitialRoot $settings.WorkshopRoot -LoadItems {
                param($root)
                if ($root) { Get-PrismLibraryItems -WorkshopRoot $root } else { Get-PrismLibraryItems }
            }
            if ($picked) {
                Select-LibraryWallpaper $picked.Item
                $settings.WorkshopRoot = [string]$picked.Root
                Mark-SettingsChanged
            }
        } catch { $script:notice = $_.Exception.GetBaseException().Message }
    })
    $panel.CurrentWallpaper.Add_Click({
        try { Select-SavedProject (Get-PrismCurrentWallpaperProject); Mark-SettingsChanged }
        catch { $script:notice = $_.Exception.GetBaseException().Message }
    })
    $panel.BuiltIn.Add_Click({
        try { Select-WallpaperSource ''; Mark-SettingsChanged } catch { $script:notice = $_.Exception.Message }
    })
    $panel.Browse.Add_Click({
        try {
            $file = Select-PrismWallpaperFile -Owner $panel.Window
            if ($file) { Select-WallpaperSource $file; Mark-SettingsChanged }
        } catch { $script:notice = $_.Exception.Message }
    })
    $panel.Preset.Add_SelectionChanged({
        if ($script:updating -or $panel.Preset.SelectedIndex -lt 0) { return }
        $script:updating = $true
        try {
            $key = [string]$panel.Preset.SelectedItem
            $settings.Preset = $key
            $settings.Strength, $settings.Blur = $presets[$key]
            $panel.Strength.Value = $settings.Strength
            $panel.Blur.Value = $settings.Blur
            Set-PrismWallpaperBlur -Wallpaper $wall -Radius $settings.Blur
            Mark-SettingsChanged
        } finally { $script:updating = $false }
    })
    $onSlider = {
        if ($script:updating) { return }
        $settings.Strength = [int]$panel.Strength.Value
        $settings.Blur = [int]$panel.Blur.Value
        $settings.Preset = ''
        $panel.Preset.SelectedIndex = -1
        Set-PrismWallpaperBlur -Wallpaper $wall -Radius $settings.Blur
        Mark-SettingsChanged
    }
    $panel.Strength.Add_ValueChanged($onSlider)
    $panel.Blur.Add_ValueChanged($onSlider)
    $panel.Stop.Add_Click({
        $script:enabled = $false
        $script:session.Dispose()
        $script:session = $null
        $panel.Stop.IsEnabled = $false
        $panel.Start.IsEnabled = $true
        Sync-Wallpaper
    })
    $panel.Start.Add_Click({
        try {
            $script:session = New-WindowSession
            $script:enabled = $true
            $panel.Stop.IsEnabled = $true
            $panel.Start.IsEnabled = $false
            Sync-Wallpaper
        } catch { $script:notice = $_.Exception.Message }
    })
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(100)
    $timer.Add_Tick({
        try {
            if ($signal.WaitOne(0)) { Show-PrismControls }
            Sync-Wallpaper
            if ($script:dirty -and ([datetime]::UtcNow - $script:lastEdit).TotalMilliseconds -ge 600) {
                $script:dirty = $false
                try { Save-PrismSettings $settingsFile $settings } catch { $script:notice = "设置未能保存。$($_.Exception.Message)" }
            }
        } catch { Set-StatusText "窗口同步失败。$($_.Exception.Message)" }
    })
    if ($StartMinimized) { $panel.Window.ShowActivated = $false; $panel.Window.WindowState = 'Minimized' }
    $timer.Start()
    [void]$panel.Window.ShowDialog()
} catch {
    if ($Check -or $PSBoundParameters['ErrorAction'] -eq 'Stop') { throw }
    [void][Windows.MessageBox]::Show($_.Exception.Message, 'Codex Wallpaper Prism', 'OK', 'Error')
} finally {
    if ($timer) { $timer.Stop() }
    Close-EnginePlayer
    if ($session) { $session.Dispose() }
    if ($wall) { Close-PrismWallpaper -Wallpaper $wall }
    if ($ownsGate -and $script:dirty) {
        try { Save-PrismSettings $settingsFile $settings } catch { Write-Warning $_.Exception.Message }
    }
    if ($signal) { $signal.Dispose() }
    if ($ownsGate) { $gate.ReleaseMutex() }
    if ($gate) { $gate.Dispose() }
}
