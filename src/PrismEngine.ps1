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

    $manifest = Get-Item -LiteralPath $ProjectPath -ErrorAction Stop
    if ($manifest.PSIsContainer -or $manifest.Name -ne 'project.json' -or $manifest.Length -gt 16MB -or
        $manifest.FullName.StartsWith('\\') -or ($manifest.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw '请选择本地场景、网页或视频壁纸目录里的 project.json。'
    }
    $metadata = Get-Content -LiteralPath $manifest.FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    $entryProperty = $metadata.PSObject.Properties['file']
    $typeProperty = $metadata.PSObject.Properties['type']
    if (-not $entryProperty -or $entryProperty.Value -isnot [string]) { throw '壁纸项目缺少入口文件。' }
    $entry = $entryProperty.Value
    if (-not $entry -or [IO.Path]::IsPathRooted($entry) -or $entry.Contains(':')) { throw '壁纸入口必须位于项目目录内。' }
    $resolved = [IO.Path]::GetFullPath([IO.Path]::Combine($manifest.DirectoryName, $entry))
    $projectRoot = $manifest.DirectoryName.TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($projectRoot, [StringComparison]::OrdinalIgnoreCase)) { throw '壁纸入口超出了项目目录。' }
    $ext = [IO.Path]::GetExtension($entry)
    $videoExtensions = '.mp4','.m4v','.mov','.wmv','.webm','.mkv','.ogv','.avi','.mpg','.mpeg'
    $kind = if ($typeProperty) { [string]$typeProperty.Value } else { '' }
    if (-not $kind -and $ext -eq '.json') { $kind = 'scene' }
    if (-not $kind -and $ext -in '.htm','.html') { $kind = 'web' }
    if (-not $kind -and $ext -in $videoExtensions) { $kind = 'video' }
    if (-not (($kind -eq 'scene' -and $ext -in '.json','.pkg') -or
              ($kind -eq 'web' -and $ext -in '.htm','.html','.pkg') -or
              ($kind -eq 'video' -and $ext -in $videoExtensions))) {
        throw '独立播放器支持场景、网页和视频壁纸，此项目类型或入口不受支持。'
    }
    # Workshop scenes and web projects can keep their declared entry inside a package.
    $candidates = @($resolved)
    if ($kind -in 'scene','web') { $candidates += Join-Path $manifest.DirectoryName 'scene.pkg' }
    if ($kind -eq 'web') { $candidates += Join-Path $manifest.DirectoryName 'web.pkg' }
    $present = @($candidates | Where-Object { [IO.File]::Exists($_) })
    if (-not $present.Count) { throw '壁纸入口或资源包缺失，请等待 Steam 完成下载。' }
    foreach ($asset in $present) {
        $component = $asset
        while ($component.Length -gt $projectRoot.Length) {
            if ([IO.File]::GetAttributes($component) -band [IO.FileAttributes]::ReparsePoint) {
                throw '壁纸项目的入口或资源包不能通过链接指向其他目录。'
            }
            $component = [IO.Path]::GetDirectoryName($component)
        }
    }
    if (-not ('CodexPrism.PrismEnginePlayer' -as [type])) {
        Add-Type -AssemblyName WindowsBase,PresentationCore
        $references = @([Windows.Media.Imaging.WriteableBitmap].Assembly.Location, [Windows.Threading.Dispatcher].Assembly.Location, 'System.dll')
        Add-Type -Path (Join-Path $PSScriptRoot 'PrismEngineNative.cs') -ReferencedAssemblies $references -ErrorAction Stop
    }
    return [CodexPrism.PrismEnginePlayer]::new($engine.FullName, $manifest.FullName, $Width, $Height)
}
