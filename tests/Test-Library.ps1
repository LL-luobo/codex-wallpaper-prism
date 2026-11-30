[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/PrismLibrary.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/PrismEngine.ps1')

function Assert-Library([bool]$Value,[string]$Reason) { if (-not $Value) { throw $Reason } }
function Write-TextFile([string]$Path,[string]$Text) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllText($Path,$Text,[Text.UTF8Encoding]::new($false))
}
function New-FixtureProject([string]$Directory,[hashtable]$Manifest,[string[]]$Files) {
    Write-TextFile (Join-Path $Directory 'project.json') ($Manifest | ConvertTo-Json -Compress)
    foreach ($file in $Files) { Write-TextFile (Join-Path $Directory $file) 'inert test fixture' }
}

$temp = [IO.DirectoryInfo]::new([IO.Path]::GetTempPath()).FullName.TrimEnd('\')
# Windows PowerShell 5.1 still enforces MAX_PATH in some sandbox temp directories.
if ($temp.Length -gt 95) { $temp = [IO.DirectoryInfo]::new($PSScriptRoot).FullName }
$fixture = Join-Path $temp ('prism-library-' + [guid]::NewGuid().ToString('N'))
$unicode = ([string][char]0x661F) + [char]0x5149
$steam = Join-Path $fixture 'Main Steam'
$modern = Join-Path $fixture "Library $unicode"
$legacy = Join-Path $fixture 'Legacy Library'
$engine = Join-Path $legacy 'steamapps/common/wallpaper_engine'
$workshop = Join-Path $modern 'steamapps/workshop/content/431960'
$otherWorkshop = Join-Path $legacy 'steamapps/workshop/content/431960'
try {
    $modernEntry = $modern.Replace('\','\\')
    $legacyEntry = $legacy.Replace('\','\\')
    Write-TextFile (Join-Path $steam 'steamapps/libraryfolders.vdf') ('"libraryfolders" { "1" { "path" "' + $modernEntry + '" "apps" { "431960" "1024" } } }')
    Write-TextFile (Join-Path $steam 'config/libraryfolders.vdf') ("`"LibraryFolders`"`n{`n`"2`" `"" + $legacyEntry + "`"`n}")
    Write-TextFile (Join-Path $engine 'wallpaper64.exe') 'not executable'
    # The Codex host may put a different edition's Security module ahead of the
    # one shipped with Windows PowerShell. Still run the system signature check.
    $foreign = Join-Path $fixture 'modules/Microsoft.PowerShell.Security/Microsoft.PowerShell.Security.psm1'
    Write-TextFile $foreign "function Get-AuthenticodeSignature { throw 'Incompatible Security module loaded.' }"
    $foreignModule = Import-Module -Name $foreign -Scope Local -PassThru
    try {
        $signatureRejected = $false
        try {
            $null = New-PrismEnginePlayer -EnginePath (Join-Path $engine 'wallpaper64.exe') -ProjectPath (Join-Path $fixture 'project.json')
        } catch [Security.SecurityException] { $signatureRejected = $true }
        Assert-Library $signatureRejected 'The system publisher check must reject the unsigned fixture with a foreign Security module loaded.'
    } finally { Remove-Module -ModuleInfo $foreignModule }
    New-FixtureProject (Join-Path $workshop '100') @{type='video';file="media/$unicode.mp4";title=$unicode;preview='cover.jpg'} @("media/$unicode.mp4",'cover.jpg')
    New-FixtureProject (Join-Path $workshop '101') @{type='scene';file='scene.json'} @('scene.pkg')
    New-FixtureProject (Join-Path $workshop '102') @{type='web';file='index.html'} @('scene.pkg')
    New-FixtureProject (Join-Path $workshop '103') @{file='wall.exe'} @('wall.exe')
    New-FixtureProject (Join-Path $workshop '104') @{type='video';file='../other.mp4'} @()
    New-FixtureProject (Join-Path $workshop '105') @{type='web';file='missing.html';preview='../private.png'} @()
    New-FixtureProject (Join-Path $workshop '106') @{type='scene';file='assets/scene.json'} @('assets/scene.json')
    Write-TextFile (Join-Path $workshop '107/project.json') 'not json'
    New-FixtureProject (Join-Path $otherWorkshop '200') @{type='web';file='index.htm'} @('index.htm')
    New-FixtureProject (Join-Path $engine 'projects/defaultprojects/builtin') @{file='scene.json'} @('scene.json')
    New-FixtureProject (Join-Path $engine 'projects/myprojects/mine') @{type='video';file='draft.webm'} @('draft.webm')

    $roots = @(Get-PrismSteamLibraries -SteamRoot $steam)
    Assert-Library ($roots.Count -eq 3 -and $roots -contains $modern -and $roots -contains $legacy) 'Both modern and legacy Steam VDF libraries should be detected.'
    Assert-Library ((Find-PrismWallpaperEngine -SteamRoot $steam) -eq (Join-Path $engine 'wallpaper64.exe')) 'Could not locate Wallpaper Engine on a secondary library.'
    $items = @(Get-PrismLibraryItems -SteamRoot $steam)
    Assert-Library ($items.Count -eq 9) 'Expected 9 valid projects and no broken/traversing manifests.'
    $video = $items | Where-Object WorkshopId -eq '100'
    Assert-Library ($video.Title -ceq $unicode -and $video.FilePath -eq (Join-Path $workshop "100/media/$unicode.mp4") -and [IO.File]::Exists($video.PreviewPath)) 'Unicode metadata/path did not survive the PS 5.1 and Node bridge.'
    foreach ($entryId in '101','102') {
        $item = $items | Where-Object WorkshopId -eq $entryId
        Assert-Library ($item.IsPacked -and [IO.Path]::GetFileName($item.FilePath) -eq 'scene.pkg') 'Packed scene/web projects must point at the package.'
    }
    $missing = $items | Where-Object WorkshopId -eq '105'
    Assert-Library (-not $missing.FilePath -and -not $missing.PreviewPath) 'An incomplete project should not read external preview paths.'
    Assert-Library (($items | Where-Object WorkshopId -eq '103').Type -eq 'application') 'An executable wallpaper should remain identifiable as an application.'
    Assert-Library (@($items | Where-Object Source -eq 'local').Count -eq 1) 'User projects are missing.'
    Assert-Library (@($items | Where-Object Source -eq 'builtin').Count -eq 1) 'Bundled projects are missing.'
    $same = Get-PrismLibraryItem -Directory $video.Directory
    Assert-Library ($same.ProjectPath -eq $video.ProjectPath -and $same.WorkshopId -eq $video.WorkshopId) 'Resuming an individual project must preserve its identity.'
    Assert-Library (@(Get-PrismLibraryItems -WorkshopRoot $workshop).Count -eq 6) 'Explicit Workshop folder scan included unrelated libraries.'
    $config = @{ fixtureProfile = @{ general = @{ wallpaperconfig = @{ selectedwallpapers = @{
        Monitor1 = @{file=(Join-Path $workshop '101/scene.pkg')}; Monitor0 = @{file=$video.FilePath}
    } } } } }
    $configPath = Join-Path $engine 'config.json'
    Write-TextFile $configPath ($config | ConvertTo-Json -Depth 7)
    Assert-Library ((Get-PrismCurrentWallpaperProject -SteamRoot $steam) -eq $video.ProjectPath) 'Saved primary monitor was not preferred over secondary.'
    $config.fixtureProfile.general.wallpaperconfig.selectedwallpapers.Monitor0.file = Join-Path $fixture 'outside.mp4'
    Write-TextFile $configPath ($config | ConvertTo-Json -Depth 7)
    Assert-Library ((Get-PrismCurrentWallpaperProject -SteamRoot $steam) -eq (Join-Path $workshop '101/project.json')) 'Invalid saved primary should fall back to a valid secondary project.'
    Write-Output 'PASS: system publisher validation with a foreign Security module, library discovery, project types, packed web/scene, Unicode, missing entries, path fences and saved monitor selection.'
} finally {
    if ([IO.Directory]::Exists($fixture)) {
        $owned = [IO.DirectoryInfo]::new($fixture)
        if ($owned.Parent.FullName.TrimEnd('\') -eq $temp -and $owned.Name -match '^prism-library-[0-9a-f]{32}$') {
            Remove-Item -LiteralPath $owned.FullName -Recurse -Force
        }
    }
}
