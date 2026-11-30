#requires -Version 5.1
# Uses inert Workshop fixtures. No Wallpaper Engine process or desktop changes required.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$src = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
. (Join-Path $src 'PrismLibrary.ps1')
. (Join-Path $src 'PrismEngine.ps1')

function Assert-NotPlayable([string]$ProjectPath) {
    try { $null = Resolve-PrismEngineProject -ProjectPath $ProjectPath }
    catch { return }
    throw "Player accepted an unsupported or incomplete fixture: $ProjectPath"
}

$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
if ($temp.Length -gt 95) { $temp = [IO.Path]::GetFullPath($PSScriptRoot) }
$fixture = Join-Path $temp ('prism-playback-' + [guid]::NewGuid().ToString('N'))
$steam = Join-Path $fixture 'Steam'
$workshop = Join-Path $steam 'steamapps/workshop/content/431960'
$engine = Join-Path $steam 'steamapps/common/wallpaper_engine'
try {
    $cases = @(
        @{ Id='100'; Type=' Wallpaper_Scene '; Entry='scene.json'; Asset='scene.pkg'; Kind='scene' }
        @{ Id='101'; Type=''; Entry='item.PKG'; Asset='item.PKG'; Kind='scene' }
        @{ Id='102'; Type='wallpaper_WEB'; Entry='index.htm'; Asset='web.pkg'; Kind='web' }
        @{ Id='103'; Type='wallpaper_video'; Entry='movie.mkv'; Asset='movie.mkv'; Kind='video' }
        @{ Id='104'; Type='wallpaper_application'; Entry='item.exe'; Asset='item.exe'; Kind='application' }
        @{ Id='105'; Type='scene'; Entry='missing.json'; Asset=''; Kind='scene' }
    )
    foreach ($case in $cases) {
        $dir = [IO.Directory]::CreateDirectory((Join-Path $workshop $case.Id))
        $manifest = @{ file=$case.Entry; title=$case.Id }
        if ($case.Type) { $manifest.type = $case.Type }
        [IO.File]::WriteAllText((Join-Path $dir.FullName 'project.json'), ($manifest | ConvertTo-Json))
        if ($case.Asset) { [IO.File]::WriteAllText((Join-Path $dir.FullName $case.Asset), 'fixture') }
    }
    $rows = @(Get-PrismLibraryItems -WorkshopRoot $workshop)
    foreach ($case in $cases) {
        $item = $rows | Where-Object WorkshopId -eq $case.Id
        if (-not $item -or $item.Type -ne $case.Kind) { throw "Unexpected library classification for $($case.Id)." }
        if ($case.Kind -eq 'application' -or -not $case.Asset) {
            Assert-NotPlayable $item.ProjectPath
            continue
        }
        if ([IO.Path]::GetFileName($item.FilePath) -ne $case.Asset -or
            (Resolve-PrismEngineProject $item.ProjectPath) -ne $item.ProjectPath) {
            throw "The selected library row did not resolve for playback: $($case.Id)"
        }
    }

    # The desktop shortcut and stored preferences both refer to project.json.
    $saved = $rows | Where-Object WorkshopId -eq '101'
    [void][IO.Directory]::CreateDirectory($engine)
    $config = @{ profile = @{ general = @{ wallpaperconfig = @{ selectedwallpapers = @{
        Monitor0 = @{ file=$saved.FilePath }
    } } } } }
    [IO.File]::WriteAllText((Join-Path $engine 'config.json'), ($config | ConvertTo-Json -Depth 8))
    $current = Get-PrismCurrentWallpaperProject -SteamRoot $steam
    if ($current -ne $saved.ProjectPath -or (Resolve-PrismEngineProject $current) -ne $saved.ProjectPath) {
        throw 'A saved desktop project with an inferred scene type could not be restored.'
    }

    # The catalog row remains in the picker while Steam updates the project on disk.
    [IO.File]::WriteAllText($saved.ProjectPath, '{"type":"application","file":"other.exe"}')
    [IO.File]::WriteAllText((Join-Path $saved.Directory 'other.exe'), 'fixture')
    Assert-NotPlayable $saved.ProjectPath
    'PASS: prefixed scene/web/video types, inferred package, current/stored project, and missing, application or changed selections.'
} finally {
    $owned = [IO.DirectoryInfo]::new($fixture)
    if ($owned.Exists -and $owned.Parent.FullName.TrimEnd('\') -eq $temp -and $owned.Name -match '^prism-playback-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $owned.FullName -Recurse -Force
    }
}
