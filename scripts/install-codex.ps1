#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$MarketplaceRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism/marketplace'),
    [string]$ArchivePath,
    [string]$CodexCli
)
$ErrorActionPreference = 'Stop'
if (-not $ArchivePath) {
    $ArchivePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'dist/codex-wallpaper-prism.zip'
}
if (-not $CodexCli) {
    $cli = Get-Command codex.exe,codex.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cli) { throw 'Install a Codex CLI with the plugin command or import dist/codex-wallpaper-prism.zip in the Codex app.' }
    $CodexCli = $cli.Source
}
$name = 'codex-wallpaper-prism'
$market = 'wallpaper-prism-local'
$archive = (Resolve-Path -LiteralPath $ArchivePath).Path
$sha = [Security.Cryptography.SHA256]::Create()
try { $revision = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($archive))).Replace('-', '').ToLowerInvariant() }
finally { $sha.Dispose() }
$root = [IO.Directory]::CreateDirectory($MarketplaceRoot).FullName
$packages = [IO.Directory]::CreateDirectory((Join-Path $root 'packages')).FullName
$listing = [IO.Directory]::CreateDirectory((Join-Path $root '.agents/plugins')).FullName
$source = './packages/' + $revision
$snapshot = Join-Path $packages $revision
$staging = Join-Path $packages ('.staging-' + [guid]::NewGuid().ToString('N'))
$index = Join-Path $listing 'marketplace.json'
$newIndex = Join-Path $listing ('marketplace-' + [guid]::NewGuid().ToString('N') + '.tmp')

Add-Type -AssemblyName System.IO.Compression.FileSystem
$lock = [IO.File]::Open((Join-Path $root 'install.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    if (-not [IO.Directory]::Exists($snapshot)) {
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $staging)
        [IO.Directory]::Move($staging, $snapshot)
    }
    $manifest = [IO.File]::ReadAllText((Join-Path $snapshot '.codex-plugin/plugin.json')) | ConvertFrom-Json
    if ($manifest.name -ne $name) { throw 'Expected the Codex Wallpaper Prism package.' }
    $catalog = @{
        name = $market; interface = @{ displayName = 'Wallpaper Prism Local' }
        plugins = @(@{ name = $name; source = @{source = 'local'; path = $source} })
    }
    [IO.File]::WriteAllText($newIndex, ($catalog | ConvertTo-Json -Depth 6))
    if ([IO.File]::Exists($index)) { [IO.File]::Replace($newIndex, $index, [NullString]::Value) }
    else { [IO.File]::Move($newIndex, $index) }

    & $CodexCli plugin marketplace add $root
    if ($LASTEXITCODE) { throw 'Codex could not register the local plugin marketplace.' }
    & $CodexCli plugin add "$name@$market"
    if ($LASTEXITCODE) { throw 'Codex could not install the plugin from the local marketplace.' }
    Write-Output ("Installed {0} {1} in Codex." -f $name,$manifest.version)
} finally {
    $lock.Dispose()
    if ([IO.File]::Exists($newIndex)) { [IO.File]::Delete($newIndex) }
    if ([IO.Directory]::Exists($staging)) { [IO.Directory]::Delete($staging, $true) }
}
