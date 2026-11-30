#requires -Version 5.1
[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Position=0)][string]$Action = 'Status',
    [string]$Preset,
    [string]$WallpaperId,
    [string]$Query = '',
    [string]$Limit = '20',
    [string]$Offset = '0',
    [string]$Strength,
    [string]$Blur,
    [string]$Enabled
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'src'
$settingsPath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism\settings.json'

function Get-PrismInteger([string]$Name, [string]$Value, [int]$Min, [int]$Max) {
    $number = 0
    if (-not [int]::TryParse($Value, [ref]$number) -or $number -lt $Min -or $number -gt $Max) {
        throw "$Name 需要介于 $Min 和 $Max 之间的整数。"
    }
    return $number
}

function Find-PrismWallpapers([string]$Term, [int]$Skip, [int]$Take) {
    $settings = Read-PrismSettings $settingsPath
    $library = if ($settings.WorkshopRoot) {
        Get-PrismLibraryItems -WorkshopRoot $settings.WorkshopRoot
    } else { Get-PrismLibraryItems }
    $matchingItems = @(foreach ($item in $library) {
        if ($item.Id -and ($item.Title.IndexOf($Term, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $item.Id.IndexOf($Term, [StringComparison]::OrdinalIgnoreCase) -ge 0)) { $item }
    })
    $page = @(foreach ($item in ($matchingItems | Select-Object -Skip $Skip -First $Take)) {
        [ordered]@{ id=$item.Id; title=$item.Title; type=$item.Type; source=$item.Source
            playable=([bool]$item.FilePath -and $item.Type -in 'video','scene','web') }
    })
    return [ordered]@{ ok=$true; total=$matchingItems.Count; offset=$Skip; items=$page }
}

function Test-PrismInstance([string]$Sid) {
    $gate = $null
    try {
        return [Threading.Mutex]::TryOpenExisting("Local\CodexWallpaperPrism.$Sid",
            [Security.AccessControl.MutexRights]::Synchronize, [ref]$gate)
    } catch [UnauthorizedAccessException] {
        throw '当前会话无权访问壁纸控制面板，请在同一 Windows 桌面用户会话中运行。'
    }
    finally { if ($gate) { $gate.Dispose() } }
}

function Try-PrismCommand([hashtable]$Request) {
    try {
        $timeout = if ($Request.action -in 'UseWallpaper','Current') { 60000 } else { 15000 }
        return Send-PrismCommand -Request $Request -ConnectTimeoutMs 220 -TimeoutMs $timeout
    } catch {
        # An offline endpoint cannot have received the request. An error after
        # connecting might follow a successful mutation, so never replay it.
        for ($cause = $_.Exception; $null -ne $cause; $cause = $cause.InnerException) {
            if ($cause.GetType().FullName -eq 'CodexPrism.CommandUnavailableException') { return $null }
        }
        throw
    }
}

function Invoke-PrismControl([hashtable]$Request, [switch]$StartWhenMissing) {
    $reply = Try-PrismCommand $Request
    if ($null -ne $reply) { return $reply }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $canStart = $StartWhenMissing -or $Request.action -notin 'Status','Pause','Quit'
    $offline = [pscustomobject]@{ ok=$true; running=$false; enabled=$false; visible=$false; autoStart=(Get-PrismAutostart) }
    if (-not $canStart -and -not (Test-PrismInstance $sid)) { return $offline }

    # Coordinate simultaneous chat requests before either launcher has had
    # time to create the companion's own single-instance mutex.
    $gate = [Threading.Mutex]::new($false, "Local\CodexWallpaperPrism.CommandStartup.$sid")
    $owned = $false
    $child = $null
    try {
        try { $owned = $gate.WaitOne(20000) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (-not $owned) { throw '壁纸程序仍在启动，请稍后查看 Status。' }
        $reply = Try-PrismCommand $Request
        if ($null -ne $reply) { return $reply }
        $existing = Test-PrismInstance $sid
        if (-not $existing) {
            if (-not $canStart) { return $offline }
            $psExe = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
            $entry = Join-Path $root 'Start-Prism.ps1'
            $argsForGui = @('-NoLogo','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $entry),'-Background','-ErrorAction','Stop')
            $child = Start-Process -FilePath $psExe -ArgumentList $argsForGui -WorkingDirectory $root -WindowStyle Hidden -PassThru
        }
        $waitSeconds = if ($existing) { 3 } else { 15 }
        $deadline = [datetime]::UtcNow.AddSeconds($waitSeconds)
        do {
            $reply = Try-PrismCommand $Request
            if ($null -ne $reply) { return $reply }
            if ($child -and $child.HasExited -and -not (Test-PrismInstance $sid)) {
                throw '壁纸后台启动失败，请检查本机 Windows PowerShell 5.1 和插件安装目录。'
            }
            Start-Sleep -Milliseconds 120
        } while ([datetime]::UtcNow -lt $deadline)
        if ($existing) { throw '已有壁纸程序正在运行，但控制接口尚未响应。若是旧版，请关闭原控制面板，再重试此命令。' }
        throw '壁纸程序尚未报告就绪，请稍后查看 Status。'
    } finally {
        if ($child) { $child.Dispose() }
        if ($owned) { $gate.ReleaseMutex() }
        $gate.Dispose()
    }
}

try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    . (Join-Path $src 'PrismSettings.ps1')
    $presetMap = Get-PrismPresets
    $actionNames = 'Status','Open','Presets','SetPreset','Search','UseWallpaper','Current','Pause','Resume','Tune','AutoStart','Quit'
    $actionName = $actionNames | Where-Object { $_ -eq $Action.Trim() } | Select-Object -First 1
    if (-not $actionName) { throw ('未知操作。支持 ' + ($actionNames -join '、') + '。') }
    $validArgs = switch ($actionName) {
        Search { 'Query','Offset','Limit' }
        SetPreset { 'Preset' }
        Tune { 'Strength','Blur' }
        AutoStart { 'Enabled' }
        UseWallpaper { 'WallpaperId' }
    }
    foreach ($key in 'Query','Offset','Limit','Preset','Strength','Blur','WallpaperId','Enabled') {
        if ($PSBoundParameters.ContainsKey($key) -and $key -notin $validArgs) { throw "$actionName 不使用参数 -$key。" }
    }
    $request = @{ action=$actionName }
    if ($actionName -notin 'Presets','Search') {
        . (Join-Path $src 'PrismCommands.ps1')
        . (Join-Path $src 'PrismAutostart.ps1')
    }
    switch ($actionName) {
        Presets {
            $rows = @(foreach ($p in $presetMap.Values) {
                [ordered]@{ id=$p.Id; label=$p.Label; material=$p.Material; strength=$p.Strength; blur=$p.Blur; description=$p.Description }
            })
            $result = [ordered]@{ ok=$true; presets=$rows }
        }
        Search {
            . (Join-Path $src 'PrismLibrary.ps1')
            $pageSize = Get-PrismInteger 'Limit' $Limit 1 100
            $startIndex = Get-PrismInteger 'Offset' $Offset 0 2147483647
            $result = Find-PrismWallpapers $Query.Trim() $startIndex $pageSize
        }
        SetPreset {
            $choice = $presetMap.Values | Where-Object { $_.Id -eq $Preset.Trim() -or $_.Label -eq $Preset.Trim() } | Select-Object -First 1
            if (-not $choice) { throw '请用 -Preset 指定预设 ID 或中文名。Presets 可以列出所有预设。' }
            $request.preset = $choice.Id
        }
        UseWallpaper {
            if ([string]::IsNullOrWhiteSpace($WallpaperId)) { throw '请用 -WallpaperId 指定 Search 返回的 id。' }
            $request.wallpaperId = $WallpaperId.Trim()
        }
        Tune {
            if ($PSBoundParameters.ContainsKey('Strength')) { $request.strength = Get-PrismInteger 'Strength' $Strength 3 42 }
            if ($PSBoundParameters.ContainsKey('Blur')) { $request.blur = Get-PrismInteger 'Blur' $Blur 0 32 }
            if ($request.Count -eq 1) { throw '请至少指定 -Strength 或 -Blur。' }
        }
        AutoStart {
            if ($Enabled -notin 'On','Off') { throw '请使用 AutoStart -Enabled On 或 AutoStart -Enabled Off。' }
            # Install from the invoking plugin version even if an older process is still active.
            $registered = Set-PrismAutostart -Enabled ($Enabled -eq 'On') -SourceRoot $root
            try {
                $result = Invoke-PrismControl @{action='Status'} -StartWhenMissing:$registered
                $result | Add-Member -NotePropertyName autoStart -NotePropertyValue $registered -Force
            } catch {
                $detail = $_.Exception.GetBaseException().Message
                $result = [ordered]@{ok=(-not $registered); autoStart=$registered; notice=$detail}
                if ($registered) { $result['error'] = "自动启动已启用，但本次后台连接失败。$detail" }
            }
        }
    }
    if ($actionName -notin 'Presets','Search','AutoStart') {
        $result = Invoke-PrismControl $request
        if ($actionName -eq 'Status' -and $result.ok -and $null -eq $result.PSObject.Properties['autoStart']) {
            $result | Add-Member -NotePropertyName autoStart -NotePropertyValue (Get-PrismAutostart)
        }
    }
    if ($null -eq $result -or $null -eq $result.ok) { throw '控制程序返回了无效响应。' }
    $result | ConvertTo-Json -Depth 8 -Compress
    if (-not $result.ok) { exit 1 }
} catch {
    [ordered]@{ ok=$false; error=$_.Exception.GetBaseException().Message } | ConvertTo-Json -Compress
    exit 1
}
