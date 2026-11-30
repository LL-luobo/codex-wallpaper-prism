# Use Wallpaper Prism's scanner from both hosts. JSON travels over private stdio;
# encoding the request preserves non-ASCII paths regardless of the PS 5.1 console code page.
$script:PrismLibraryBridge = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../scripts/codex-library.mjs'))

function Invoke-PrismLibraryQuery([hashtable]$Request) {
    # Read registry strings through .NET's Unicode provider. A Steam path on a
    # custom drive can be corrupted by reg.exe's legacy console code page.
    if ($Request.action -ne 'item' -and -not $Request['steamRoot'] -and -not $Request['workshopRoot']) {
        $registered = foreach ($entry in @(
            @('HKCU:\Software\Valve\Steam','SteamPath'),
            @('HKLM:\Software\WOW6432Node\Valve\Steam','InstallPath'),
            @('HKLM:\Software\Valve\Steam','InstallPath')
        )) {
            try {
                $path = Get-ItemPropertyValue -LiteralPath $entry[0] -Name $entry[1] -ErrorAction Stop
                if ($path -and [IO.Directory]::Exists([IO.Path]::Combine($path,'steamapps'))) { $path }
            } catch {}
        }
        if ($registered) { $Request.steamRoot = @($registered | Sort-Object -Unique) }
    }
    $node = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $node) { throw 'Wallpaper library discovery requires Node.js 22 or later on PATH.' }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $node.Source
    $start.Arguments = '"' + $script:PrismLibraryBridge + '"'
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $start.StandardErrorEncoding = $start.StandardOutputEncoding
    foreach ($key in 'NODE_OPTIONS','ELECTRON_RUN_AS_NODE','ELECTRON_NO_ATTACH_CONSOLE') { $start.EnvironmentVariables.Remove($key) }
    $child = [Diagnostics.Process]::Start($start)
    try {
        $out = $child.StandardOutput.ReadToEndAsync()
        $err = $child.StandardError.ReadToEndAsync()
        $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Request | ConvertTo-Json -Compress)))
        $child.StandardInput.Write($payload)
        $child.StandardInput.Close()
        if (-not $child.WaitForExit(45000)) {
            $child.Kill()
            throw 'Wallpaper library discovery timed out.'
        }
        if ($child.ExitCode -ne 0) { throw ('Wallpaper scanner: ' + $err.GetAwaiter().GetResult().Trim()) }
        $json = $out.GetAwaiter().GetResult()
        if ($json -ne 'null') { $json | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ } }
    } finally { $child.Dispose() }
}

function Get-PrismSteamLibraries {
    param([string[]]$SteamRoot)
    Invoke-PrismLibraryQuery @{action='roots';steamRoot=$SteamRoot}
}
function Find-PrismWallpaperEngine {
    param([string[]]$SteamRoot)
    Invoke-PrismLibraryQuery @{action='engine';steamRoot=$SteamRoot}
}
function Get-PrismLibraryItems {
    param([string[]]$SteamRoot, [string[]]$WorkshopRoot)
    Invoke-PrismLibraryQuery @{action='list';steamRoot=$SteamRoot;workshopRoot=$WorkshopRoot}
}
function Get-PrismLibraryItem {
    param([Parameter(Mandatory)][string]$Directory, [ValidateSet('workshop','builtin','local')][string]$Source)
    Invoke-PrismLibraryQuery @{action='item';directory=$Directory;source=$Source}
}
function Get-PrismCurrentWallpaperProject {
    param([string[]]$SteamRoot)
    Invoke-PrismLibraryQuery @{action='current';steamRoot=$SteamRoot}
}
