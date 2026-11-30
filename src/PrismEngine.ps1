function Resolve-PrismEngineProject {
    param([Parameter(Mandatory)][string]$ProjectPath)

    $manifest = Get-Item -LiteralPath $ProjectPath -ErrorAction Stop
    if ($manifest.PSIsContainer -or $manifest.Name -ne 'project.json' -or
        $manifest.FullName.StartsWith('\\') -or ($manifest.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw '请选择本地场景、网页或视频壁纸目录里的 project.json。'
    }
    # Steam may update a project after the picker displays it. Re-read the one
    # selected project with the same type, entry and package rules as the library.
    $item = Get-PrismLibraryItem -Directory $manifest.DirectoryName
    if (-not $item -or $item.ProjectPath -ne $manifest.FullName -or $item.Type -notin 'scene','web','video') {
        throw '独立播放器支持场景、网页和视频壁纸，此项目类型或入口不受支持。'
    }
    if (-not $item.FilePath -or -not [IO.File]::Exists($item.FilePath)) {
        throw '壁纸入口或资源包缺失，请等待 Steam 完成下载。'
    }
    return $item.ProjectPath
}

function New-PrismEnginePlayer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$EnginePath,
        [Parameter(Mandatory)][string]$ProjectPath,
        [ValidateRange(160,2560)][int]$Width = 1280,
        [ValidateRange(90,1440)][int]$Height = 720
    )

    $engine = Get-Item -LiteralPath $EnginePath -ErrorAction Stop
    if ($engine.PSIsContainer -or $engine.Name -notin 'wallpaper32.exe','wallpaper64.exe' -or
        $engine.Directory.Name -ne 'wallpaper_engine' -or $engine.Directory.Parent.Name -ne 'common' -or
        $engine.Directory.Parent.Parent.Name -ne 'steamapps') {
        throw '请选择 Steam 安装目录里的 Wallpaper Engine。'
    }
    # A companion launched from Codex can inherit PowerShell 7's PSModulePath.
    # Its Security module cannot load in Windows PowerShell 5.1.
    $securityModule = Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Security/Microsoft.PowerShell.Security.psd1'
    $security = Import-Module -Name $securityModule -Scope Local -PassThru -ErrorAction Stop
    $signature = & $security.ExportedCommands['Get-AuthenticodeSignature'] -LiteralPath $engine.FullName
    if ($signature.Status -ne 'Valid' -or
        $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false) -ne 'Skutta Software GmbH') {
        throw [Security.SecurityException]::new('无法验证 Wallpaper Engine 的发行商签名，请在 Steam 中检查文件完整性。')
    }

    # A 32-bit Engine can be running on 64-bit Windows. Always send pop-out controls
    # to the active installation. Both architecture variants must pass signature checks.
    $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $running = @(Get-Process -Name 'wallpaper32','wallpaper64' -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $sessionId -and $_.Path -and [IO.Path]::GetDirectoryName($_.Path) -eq $engine.DirectoryName })
    if (-not $running.Count) { throw '请先在 Steam 中启动 Wallpaper Engine，再选择这张壁纸。' }
    if ($engine.FullName -notin $running.Path) {
        return New-PrismEnginePlayer -EnginePath $running[0].Path -ProjectPath $ProjectPath -Width $Width -Height $Height
    }

    $project = Resolve-PrismEngineProject -ProjectPath $ProjectPath
    if (-not ('CodexPrism.PrismEnginePlayer' -as [type])) {
        Add-Type -AssemblyName WindowsBase,PresentationCore
        $references = @([Windows.Media.Imaging.WriteableBitmap].Assembly.Location, [Windows.Threading.Dispatcher].Assembly.Location, 'System.dll')
        Add-Type -Path (Join-Path $PSScriptRoot 'PrismEngineNative.cs') -ReferencedAssemblies $references -ErrorAction Stop
    }
    return [CodexPrism.PrismEnginePlayer]::new($engine.FullName, $project, $Width, $Height)
}
