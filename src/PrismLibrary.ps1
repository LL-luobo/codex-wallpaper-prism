# Query the Codex wallpaper scanner over private stdio.
# Encoding the request preserves non-ASCII paths on any PowerShell 5.1 console code page.
$script:PrismLibraryBridge = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../scripts/codex-library.mjs'))
$script:PrismScanCancellation = [Threading.CancellationToken]::None

# The worker owns its runspace until the pipeline finishes, even if the picker
# is closed or refreshed. Its result contains plain data and no WPF objects.
function Start-PrismLibraryWork([scriptblock]$Work, $Argument) {
    if (-not ('CodexPrism.LibraryWork' -as [type])) {
        Add-Type -ReferencedAssemblies ([PowerShell].Assembly.Location) -TypeDefinition @'
using System;
using System.Management.Automation;
using System.Threading;
using System.Threading.Tasks;
namespace CodexPrism {
    public sealed class LibraryWork {
        readonly CancellationTokenSource cancel = new CancellationTokenSource();
        public Task<PSDataCollection<PSObject>> Result { get; private set; }
        public LibraryWork(string library, string bridge, string script, object argument) {
            var shell = PowerShell.Create();
            try {
                shell.AddScript("$ErrorActionPreference='Stop'; . $args[0]; $script:PrismLibraryBridge=$args[1]; $script:PrismScanCancellation=$args[2]")
                    .AddArgument(library).AddArgument(bridge).AddArgument(cancel.Token).AddStatement();
                shell.AddScript(script).AddArgument(argument);
                Result = Task.Factory.FromAsync(shell.BeginInvoke(), ar => {
                    try { return shell.EndInvoke(ar); }
                    finally { shell.Dispose(); }
                });
            } catch { shell.Dispose(); throw; }
        }
        public void Cancel() {
            cancel.Cancel();
            // A closed picker no longer consumes the result of its abandoned scan.
            Result.ContinueWith(t => t.Exception.Handle(e => true),
                TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously);
        }
    }
}
'@ -ErrorAction Stop
    }
    return [CodexPrism.LibraryWork]::new((Join-Path $PSScriptRoot 'PrismLibrary.ps1'), $script:PrismLibraryBridge, $Work.ToString(), $Argument)
}

function Invoke-PrismLibraryQuery([hashtable]$Request) {
    $script:PrismScanCancellation.ThrowIfCancellationRequested()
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
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not $child.WaitForExit(100)) {
            $script:PrismScanCancellation.ThrowIfCancellationRequested()
            if ($clock.ElapsedMilliseconds -ge 45000) { throw 'Wallpaper library discovery timed out.' }
        }
        if ($child.ExitCode -ne 0) { throw ('Wallpaper scanner: ' + $err.GetAwaiter().GetResult().Trim()) }
        $json = $out.GetAwaiter().GetResult()
        if ($json -ne 'null') { $json | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ } }
    } finally {
        try { if (-not $child.HasExited) { $child.Kill() } }
        finally { $child.Dispose() }
    }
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
    $request = @{action='list';steamRoot=$SteamRoot}
    if ($WorkshopRoot) { $request.workshopRoot = $WorkshopRoot }
    Invoke-PrismLibraryQuery $request
}
function Test-PrismDirectVideo($Item) {
    return ($Item.Type -eq 'video' -and [IO.Path]::GetExtension($Item.FilePath) -in '.mp4','.m4v','.wmv','.mov','.webm')
}
function Get-PrismLibraryItem {
    param([Parameter(Mandatory)][string]$Directory, [ValidateSet('workshop','builtin','local')][string]$Source)
    Invoke-PrismLibraryQuery @{action='item';directory=$Directory;source=$Source}
}
function Get-PrismCurrentWallpaperProject {
    param([string[]]$SteamRoot)
    Invoke-PrismLibraryQuery @{action='current';steamRoot=$SteamRoot}
}
