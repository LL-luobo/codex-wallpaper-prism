#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Background,
    [switch]$StartMinimized,
    [string]$SettingsPath = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism\settings.json')
)

$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'src'
$settingsFile = [IO.Path]::GetFullPath($SettingsPath)
$useDesktopOnFirstAttach = -not [IO.File]::Exists($settingsFile)
$session = $null
$script:enginePlayer = $null
$wall = $null
$timer = $null
$commandServer = $null
$script:pendingWallpaper = $null
$script:sourceRevision = 0
$motion = $null
$dock = $null
$frame = $null
$signal = $null
$gate = $null
$ownsGate = $false
$script:updating = $false
$script:enabled = $true
$script:notice = ''
$script:dirty = $false
$script:lastEdit = [datetime]::MinValue
$script:playing = $false
$script:exitAfter = [datetime]::MaxValue
$script:restorePending = $true
$script:waitingEngineProject = ''
$script:nextEngineCheck = [datetime]::MinValue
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
    param([AllowEmptyString()][string]$Path, $CommandMessage)
    if ($Path -and -not [IO.File]::Exists($Path)) { throw '找不到所选的壁纸文件。' }
    $commit = if ($CommandMessage) {
        { if (-not $CommandMessage.TryBeginCommit()) { throw '请求已取消。' } }.GetNewClosure()
    }
    Set-PrismWallpaper -Wallpaper $wall -Path $Path -BeforeApply $commit
    $script:notice = ''
    $script:sourceRevision++
    Close-EnginePlayer
    $script:restorePending = $false
    $script:waitingEngineProject = ''
    $settings.Path = $Path
    $settings.ProjectPath = ''
    $panel.SourceLabel.Text = if ($Path) { [IO.Path]::GetFileName($Path) } else { '内置动态极光' }
    $panel.SourceLabel.ToolTip = if ($Path) { $Path } else { $null }
}

function Select-LibraryWallpaper {
    param($Item, [switch]$UseEngine, [string]$EnginePath, $CommandMessage)
    if (-not $Item) { throw '未找到壁纸项目，请刷新 Wallpaper Engine 壁纸库。' }
    if ((Test-PrismDirectVideo $Item) -and -not $UseEngine) {
        Select-WallpaperSource $Item.FilePath -CommandMessage $CommandMessage
    } elseif ($Item.Type -in 'scene','web','video') {
        $engine = if ($PSBoundParameters.ContainsKey('EnginePath')) { $EnginePath } else { Find-PrismWallpaperEngine }
        if (-not $engine) { throw '未找到 Wallpaper Engine。请先在 Steam 中安装并启动它。' }
        $next = New-PrismEnginePlayer -EnginePath $engine -ProjectPath $Item.ProjectPath
        try {
            Select-WallpaperSource '' -CommandMessage $CommandMessage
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

function Resolve-PrismMediaError {
    param([string]$Message)
    $lastProject = $settings.ProjectPath
    try {
        # A decoder failure from the previous wallpaper must not replace a user's pending choice.
        if ($script:pendingWallpaper) { return }
        if ($lastProject) {
            Start-PrismWallpaperRequest -ProjectPath $lastProject -UseEngine
            return
        }
        Select-WallpaperSource ''
        Mark-SettingsChanged
        $script:notice = $Message
    } catch {
        $mediaError = $_.Exception.GetBaseException().Message
        Select-WallpaperSource ''
        $settings.ProjectPath = $lastProject
        $script:notice = "视频解码失败。$mediaError"
    }
}

function Restore-PrismSource {
    $script:restorePending = $false
    $project = $settings.ProjectPath
    $path = $settings.Path
    try {
        if ($project -or (-not $path -and $useDesktopOnFirstAttach)) {
            Start-PrismWallpaperRequest -ProjectPath $project -Restoring
        } else { Select-WallpaperSource $path }
    } catch {
        Set-PrismRestoreFallback $project $path $_.Exception.GetBaseException().Message
    }
}

function Set-PrismRestoreFallback {
    param([string]$Project, [string]$Path, [string]$Reason)
    Select-WallpaperSource ''
    # Logon can precede Steam. Retain the choice even if another preference is saved.
    $settings.ProjectPath = $Project
    $settings.Path = $Path
    if ($Project -and [IO.File]::Exists($Project) -and -not (Get-Process -Name 'wallpaper32','wallpaper64' -ErrorAction SilentlyContinue)) {
        $script:waitingEngineProject = $Project
        $script:nextEngineCheck = [datetime]::UtcNow.AddSeconds(5)
    }
    $script:notice = "暂时显示内置极光。$Reason"
}

function Sync-Wallpaper {
    if ($script:enabled) {
        $nativeStatus = $session.Tick(100 - [int]$settings.Strength)
        $active = $session.Active
        if ($active -and $session.TargetHandle) { $wall.Shape.Update($session.TargetHandle) }
    } else {
        $nativeStatus = '已暂停'
        $active = $false
    }
    if ($active -and $script:restorePending -and -not $script:pendingWallpaper) { Restore-PrismSource }
    if ($active -and -not $script:pendingWallpaper -and $script:waitingEngineProject -and [datetime]::UtcNow -ge $script:nextEngineCheck) {
        $script:nextEngineCheck = [datetime]::UtcNow.AddSeconds(5)
        if (Get-Process -Name 'wallpaper32','wallpaper64' -ErrorAction SilentlyContinue) {
            $script:waitingEngineProject = ''
            Restore-PrismSource
        }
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
    Show-PrismDock -Dock $dock
}

function Set-PrismStartupPreference {
    param([bool]$Enabled)
    try {
        $panel.AutoStart.IsChecked = Set-PrismAutostart -Enabled $Enabled -SourceRoot $PSScriptRoot
    } catch {
        $panel.AutoStart.IsChecked = Get-PrismAutostart
        throw
    }
}

function Request-PrismExit {
    # Leave one dispatcher turn for the IPC worker to transmit the Quit reply.
    $script:exitAfter = [datetime]::UtcNow.AddMilliseconds(300)
}

function Set-PrismEnabled {
    param([bool]$Enabled)
    if ($script:enabled -eq $Enabled) { return }
    if ($Enabled) {
        $script:session = New-WindowSession
    } else {
        $script:session.Dispose()
        $script:session = $null
    }
    $script:enabled = $Enabled
    $panel.Start.IsEnabled = -not $Enabled
    $panel.Stop.IsEnabled = $Enabled
    Sync-Wallpaper
}

function Start-PrismWallpaperRequest {
    param([string]$WallpaperId, $Message, [string]$ProjectPath, [switch]$Restoring, $Picked, [switch]$UseEngine)
    $inputData = @{Id=$WallpaperId; Root=$settings.WorkshopRoot; Project=$ProjectPath; Restoring=[bool]$Restoring
        Item=$null; UseEngine=[bool]$UseEngine}
    if ($Picked) { $inputData.Item = $Picked.Item }
    $scan = Start-PrismLibraryWork -Argument $inputData -Work {
        param($query)
        if ($query.Item) {
            # Steam may have replaced the entry or removed it while the library was open.
            $item = Get-PrismLibraryItem -Directory $query.Item.Directory -Source $query.Item.Source
            if (-not $item -or $item.ProjectPath -ne $query.Item.ProjectPath -or -not $item.FilePath) {
                throw '所选项目已变更或文件缺失，请刷新壁纸库。'
            }
        } elseif ($query.Id) {
            $matchesById = @(Get-PrismLibraryItems -WorkshopRoot $query.Root | Where-Object { $_.Id -eq $query.Id })
            if ($matchesById.Count -ne 1) { throw '此 ID 未唯一匹配已下载的壁纸。请重新搜索壁纸库。' }
            $item = $matchesById[0]
        } else {
            $project = if ($query.Project) { $query.Project } else { Get-PrismCurrentWallpaperProject }
            if (-not $project -and $query.Restoring) { return }
            if (-not $project) { throw '未找到 Wallpaper Engine 当前使用的本地项目。' }
            if (-not [IO.File]::Exists($project)) { throw '未找到本地项目。请在壁纸库中选择已下载的壁纸。' }
            $item = Get-PrismLibraryItem -Directory ([IO.Path]::GetDirectoryName($project))
            if (-not $item) { throw '未能读取当前壁纸。请检查下载状态。' }
        }
        try {
            $engine = if (($query.UseEngine -or -not (Test-PrismDirectVideo $item)) -and $item.Type -in 'scene','web','video') { Find-PrismWallpaperEngine }
            [pscustomobject]@{Item=$item; Engine=$engine; Error=''}
        } catch {
            # On first launch the desktop project may already be known while Steam is still starting.
            [pscustomobject]@{Item=$item; Engine=$null; Error=$_.Exception.GetBaseException().Message}
        }
    }
    if ($script:pendingWallpaper) {
        $script:pendingWallpaper.Scan.Cancel()
        if ($script:pendingWallpaper.Message) {
            Complete-PrismCommand $script:pendingWallpaper.Message @{ok=$false; error='扫描期间已选择其他壁纸。'}
        }
    }
    $script:pendingWallpaper = @{Message=$Message; Scan=$scan; Revision=$script:sourceRevision; Restoring=$Restoring
        Project=$ProjectPath; Picked=$Picked; UseEngine=$UseEngine}
    if ($Message) { $Message.Defer() }
}

function Update-PrismWallpaperRequest {
    $pending = $script:pendingWallpaper
    if (-not $pending) { return }
    if ($pending.Message -and $pending.Message.Cancelled) {
        $pending.Scan.Cancel()
        $script:pendingWallpaper = $null
        return
    }
    if (-not $pending.Scan.Result.IsCompleted) { return }
    $script:pendingWallpaper = $null
    try {
        if ($script:sourceRevision -ne $pending.Revision) { throw '扫描期间已选择其他壁纸。' }
        $items = $pending.Scan.Result.GetAwaiter().GetResult()
        if (-not $items.Count -and $pending.Restoring) { Select-WallpaperSource ''; return }
        $match = $items[0]
        $pending.Project = $match.Item.ProjectPath
        if ($match.Error) { throw $match.Error }
        Select-LibraryWallpaper -Item $match.Item -EnginePath $match.Engine -UseEngine:$pending.UseEngine -CommandMessage $pending.Message
        if ($pending.Picked) { $settings.WorkshopRoot = [string]$pending.Picked.Root }
        if ($pending.UseEngine) { $script:notice = '正在使用 Wallpaper Engine 解码这张视频壁纸。' }
        elseif (-not $pending.Restoring) { Mark-SettingsChanged }
        if ($pending.Message) { $reply = Get-PrismPanelStatus }
    } catch {
        $errorText = $_.Exception.GetBaseException().Message
        if ($pending.Message) { $reply = @{ok=$false; error=$errorText} }
        elseif ($pending.Revision -eq $script:sourceRevision) {
            if ($pending.Restoring) { Set-PrismRestoreFallback $pending.Project $settings.Path $errorText }
            elseif ($pending.UseEngine) {
                Select-WallpaperSource ''
                $settings.ProjectPath = $pending.Project
                $script:notice = "视频解码失败。$errorText"
            } else { $script:notice = $errorText }
        }
    }
    if ($pending.Message) { Complete-PrismCommand -Message $pending.Message -Result $reply }
}

function Invoke-PrismPanelCommand {
    param($Request, $Message)
    switch ([string]$Request.action) {
        'Status' { $panel.AutoStart.IsChecked = Get-PrismAutostart }
        'Open' {
            $panel.AutoStart.IsChecked = Get-PrismAutostart
            Show-PrismControls
        }
        'AutoStart' {
            if ($Request.enabled -isnot [bool]) { throw '自动启动需要指定开或关。' }
            Set-PrismStartupPreference $Request.enabled
        }
        'Quit' { Request-PrismExit }
        'SetPreset' {
            $name = [string]$Request.preset
            $match = $presets.Values | Where-Object { $_.Id -eq $name -or $_.Label -eq $name } | Select-Object -First 1
            if (-not $match) { throw '没有这个玻璃预设。请先列出可用预设。' }
            $panel.Preset.SelectedValue = $match.Id
        }
        'Tune' {
            $updates = @{}
            foreach ($key in 'Strength','Blur') {
                $property = $Request.PSObject.Properties[$key]
                if (-not $property) { continue }
                $slider = $panel.$key
                $value = 0
                if (-not [int]::TryParse([string]$property.Value, [ref]$value) -or $value -lt $slider.Minimum -or $value -gt $slider.Maximum) {
                    throw "$key 应为 $($slider.Minimum) 到 $($slider.Maximum) 之间的整数。"
                }
                $updates[$key] = $value
            }
            if (-not $updates.Count) { throw '请选择壁纸强度或模糊数值。' }
            foreach ($key in $updates.Keys) { $panel.$key.Value = $updates[$key] }
        }
        'UseWallpaper' {
            $id = [string]$Request.wallpaperId
            if ([string]::IsNullOrWhiteSpace($id)) { throw '需要指定壁纸库中的项目 ID。' }
            Start-PrismWallpaperRequest -WallpaperId $id -Message $Message
            return
        }
        'Current' { Start-PrismWallpaperRequest -Message $Message; return }
        'Pause' { Set-PrismEnabled $false }
        'Resume' { Set-PrismEnabled $true }
        default { throw '不支持的壁纸操作。' }
    }
    Get-PrismPanelStatus
}

function Get-PrismPanelStatus {
    return [ordered]@{
        ok = $true; running = $true; processId = $PID; enabled = $script:enabled; visible = [bool]($session -and $session.Active)
        source = $panel.SourceLabel.Text; preset = $settings.Preset; material = $settings.Material
        strength = $settings.Strength; blur = $settings.Blur; notice = $script:notice
        autoStart = [bool]$panel.AutoStart.IsChecked; dockVisible = [bool]$dock.Chip.IsVisible
        settingsVisible = [bool]$panel.Window.IsVisible; settingsRequested = [bool]$dock.Requested
    }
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
    . (Join-Path $src 'PrismCommands.ps1')
    . (Join-Path $src 'PrismAutostart.ps1')
    . (Join-Path $src 'PrismDock.ps1')

    $id = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $gate = [Threading.Mutex]::new($false, "Local\CodexWallpaperPrism.$id")
    try { $ownsGate = $gate.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsGate = $true }
    $signal = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::AutoReset, "Local\CodexWallpaperPrism.Show.$id")
    if (-not $ownsGate) {
        if (-not ($Background -or $StartMinimized)) { [void]$signal.Set() }
        return
    }

    try { $settings = Read-PrismSettings $settingsFile } catch {
        $settings = New-PrismSettings
        $script:notice = '已使用默认设置，原设置文件无法读取。'
    }
    $presets = Get-PrismPresets
    $panel = New-PrismPanel -Presets $presets
    $panel.AutoStart.IsChecked = Get-PrismAutostart
    $dock = New-PrismDock -Panel $panel
    Add-Type -Path (Join-Path $src 'PrismWindowMotion.cs') -ReferencedAssemblies ([Windows.Threading.Dispatcher].Assembly.Location)
    $wall = New-PrismWallpaper -OnMediaError ${function:Resolve-PrismMediaError}
    # WPF starts layout and rendering on Show. The native session controls visibility afterwards.
    $wall.Window.WindowStartupLocation = 'Manual'
    $wall.Window.Left = -32000
    $wall.Window.Top = -32000
    $wall.Window.Show()
    $session = New-WindowSession
    $overlayHandle = [Windows.Interop.WindowInteropHelper]::new($wall.Window).Handle
    Set-PrismGlassMaterial -Wallpaper $wall -Material $settings.Material
    Set-PrismWallpaperBlur -Wallpaper $wall -Radius $settings.Blur
    Set-PrismWallpaperPlayback -Wallpaper $wall -Playing $false
    $panel.Preset.SelectedValue = $settings.Preset
    if (-not $settings.Preset) { Set-PrismPanelCustomMaterial -Panel $panel -Material $settings.Material }
    $panel.Strength.Value = $settings.Strength
    $panel.Blur.Value = $settings.Blur
    $panel.Start.IsEnabled = $false
    $panel.AutoStart.Add_Click({
        try { Set-PrismStartupPreference ([bool]$panel.AutoStart.IsChecked) }
        catch { $script:notice = $_.Exception.GetBaseException().Message }
    })
    $panel.CloseSettings.Add_Click({ Hide-PrismDock -Dock $dock })
    $panel.Quit.Add_Click({ Request-PrismExit })

    $panel.Library.Add_Click({
        try {
            $picked = Select-PrismLibraryWallpaper -Owner $panel.Window -InitialRoot $settings.WorkshopRoot -InitialProjectPath $settings.ProjectPath
            if ($picked) {
                Start-PrismWallpaperRequest -Picked $picked
            }
        } catch { $script:notice = $_.Exception.GetBaseException().Message }
    })
    $panel.CurrentWallpaper.Add_Click({
        try { Start-PrismWallpaperRequest; $script:notice = '正在读取当前壁纸…' }
        catch { $script:notice = $_.Exception.GetBaseException().Message }
    })
    $panel.BuiltIn.Add_Click({
        try { Select-WallpaperSource ''; Mark-SettingsChanged } catch { $script:notice = $_.Exception.Message }
    })
    $panel.Browse.Add_Click({
        try {
            $initialDirectory = if ($settings.Path -and [IO.File]::Exists($settings.Path)) { [IO.Path]::GetDirectoryName($settings.Path) }
            $file = Select-PrismWallpaperFile -Owner $panel.Window -InitialDirectory $initialDirectory
            if ($file) { Select-WallpaperSource $file; Mark-SettingsChanged }
        } catch { $script:notice = $_.Exception.Message }
    })
    $panel.Preset.Add_SelectionChanged({
        param($sender, $eventArgs)
        if ($script:updating -or $eventArgs.AddedItems.Count -eq 0) { return }
        $script:updating = $true
        try {
            $preset = $eventArgs.AddedItems[0]
            Set-PrismGlassMaterial -Wallpaper $wall -Material $preset.Material
            $settings.Preset = $preset.Id
            $settings.Material = $preset.Material
            $settings.Strength = $preset.Strength
            $settings.Blur = $preset.Blur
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
        Set-PrismPanelCustomMaterial -Panel $panel -Material $settings.Material
        Set-PrismWallpaperBlur -Wallpaper $wall -Radius $settings.Blur
        Mark-SettingsChanged
    }
    $panel.Strength.Add_ValueChanged($onSlider)
    $panel.Blur.Add_ValueChanged($onSlider)
    $panel.Stop.Add_Click({ Set-PrismEnabled $false })
    $panel.Start.Add_Click({
        try { Set-PrismEnabled $true } catch { $script:notice = $_.Exception.Message }
    })
    $commandServer = New-PrismCommandServer
    $motion = [CodexPrism.PrismWindowMotion]::new([Action]{
        try {
            if ($session -and $session.Active -and $session.TargetHandle -eq $motion.Target) {
                [void]$session.Tick(100 - [int]$settings.Strength)
                if ($session.Active) { $wall.Shape.Update($session.TargetHandle) }
            }
            Update-PrismDock -Dock $dock -Target $motion.Target -Overlay $overlayHandle
        } catch { Set-StatusText "移动窗口时同步失败。$($_.Exception.Message)" }
    })
    $commandHandler = { param($request,$message) Invoke-PrismPanelCommand $request $message }
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(100)
    $timer.Add_Tick({
        try {
            if ([datetime]::UtcNow -ge $script:exitAfter) {
                foreach ($child in @($panel.Window.OwnedWindows)) { $child.Close() }
                $frame.Continue = $false
                return
            }
            if ($signal.WaitOne(0)) { Show-PrismControls }
            Update-PrismWallpaperRequest
            Invoke-PrismCommandPoll -Server $commandServer -Handler $commandHandler
            Sync-Wallpaper
            $target = if ($session) { $session.TargetHandle } else { [IntPtr]::Zero }
            Update-PrismDock -Dock $dock -Target $target -Overlay $overlayHandle
            $motion.Watch($dock.Target)
            Set-PrismDockTheme -Dock $dock -Material $settings.Material
            Set-PrismPanelGlass -Dock $dock -Wallpaper $wall -Material $settings.Material -Playing $script:playing
            if ($script:dirty -and ([datetime]::UtcNow - $script:lastEdit).TotalMilliseconds -ge 600) {
                $script:dirty = $false
                try { Save-PrismSettings $settingsFile $settings } catch { $script:notice = "设置未能保存。$($_.Exception.Message)" }
            }
        } catch { Set-StatusText "窗口同步失败。$($_.Exception.Message)" }
    })
    if (-not ($Background -or $StartMinimized)) { Show-PrismControls }
    $timer.Start()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
} catch {
    if ($Check -or $Background -or $PSBoundParameters['ErrorAction'] -eq 'Stop') { throw }
    [void][Windows.MessageBox]::Show($_.Exception.Message, 'Codex Wallpaper Prism', 'OK', 'Error')
} finally {
    if ($timer) { $timer.Stop() }
    if ($motion) { $motion.Dispose() }
    if ($script:pendingWallpaper) { $script:pendingWallpaper.Scan.Cancel() }
    if ($commandServer) { Close-PrismCommandServer -Server $commandServer }
    if ($dock) { Close-PrismDock -Dock $dock }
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
