function Get-PrismAutostartEntry {
    [CmdletBinding()]
    param(
        [string]$DataRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism'),
        [string]$StartupFolder = [Environment]::GetFolderPath('Startup','DoNotVerify')
    )
    $path = Join-Path $StartupFolder 'Codex Wallpaper Prism (Background).lnk'
    if (-not [IO.File]::Exists($path)) { return }
    $entry = [ordered]@{ Owned = $false; Ready = $false; ShortcutPath = $path; EntryPath = ''; LauncherPath = '' }
    if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) { return [pscustomobject]$entry }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $null
    try {
        $shortcut = $shell.CreateShortcut($path)
        $wscript = Join-Path ([Environment]::SystemDirectory) 'wscript.exe'
        if ($shortcut.Description -eq 'Codex Wallpaper Prism background startup' -and
            $shortcut.TargetPath -eq $wscript -and $shortcut.Arguments -match '^//B //NoLogo "([^"]+)"$') {
            $launcher = [IO.Path]::GetFullPath($Matches[1])
            $folder = [IO.Path]::GetDirectoryName($launcher)
            $snapshots = [IO.Path]::GetFullPath((Join-Path $DataRoot 'autostart'))
            if ([IO.Path]::GetDirectoryName($folder) -eq $snapshots -and
                [IO.Path]::GetFileName($folder) -match '^[0-9a-f]{24}(?:-[0-9a-f]{12})?$' -and
                [IO.Path]::GetFileName($launcher) -eq 'start-background.js') {
                $entry.Owned = $true
                $entry.LauncherPath = $launcher
                $entry.EntryPath = Join-Path $folder 'Start-Prism.ps1'
                $entry.Ready = [IO.File]::Exists($entry.EntryPath) -and [IO.File]::Exists($launcher)
            }
        }
        return [pscustomobject]$entry
    } finally {
        if ($null -ne $shortcut) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
    }
}

function Get-PrismAutostart {
    [CmdletBinding()]
    param(
        [string]$DataRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism'),
        [string]$StartupFolder = [Environment]::GetFolderPath('Startup','DoNotVerify')
    )
    $entry = Get-PrismAutostartEntry -DataRoot $DataRoot -StartupFolder $StartupFolder
    return [bool]($null -ne $entry -and $entry.Ready)
}

function Install-PrismStartupRuntime {
    param([string]$SourceRoot, [string]$SnapshotRoot)
    # Keep the released ZIP and startup copy on the same explicit list. Copy from
    # memory so a package update cannot change a file between hashing and writing it.
    $manifestName = 'scripts/codex-runtime.json'
    $manifest = [IO.File]::ReadAllBytes((Join-Path $SourceRoot $manifestName))
    $paths = ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($manifest)) -ErrorAction Stop
    if ('Start-Prism.ps1' -notin $paths -or $manifestName -notin $paths) { throw 'Invalid Prism runtime manifest.' }
    $files = [ordered]@{}
    foreach ($path in $paths) {
        if ($path -isnot [string] -or $path -notmatch '^(?:[a-zA-Z0-9_.-]+/)*[a-zA-Z0-9_.-]+$' -or
            $path.Split('/') -contains '..' -or $path.Split('/') -contains '.' -or $files.Contains($path)) {
            throw 'Invalid Prism runtime member.'
        }
        if ($path -eq $manifestName) { $files[$path] = $manifest }
        else { $files[$path] = [IO.File]::ReadAllBytes((Join-Path $SourceRoot $path)) }
    }
    # wscript is a GUI host. ShellExecute passes the file argument directly to
    # powershell.exe, even when the profile path contains spaces or ampersands.
    $launcher = @'
var fs = new ActiveXObject("Scripting.FileSystemObject");
var dir = fs.GetParentFolderName(WScript.ScriptFullName);
var exe = fs.BuildPath(fs.GetSpecialFolder(0).Path, "System32\\WindowsPowerShell\\v1.0\\powershell.exe");
var entry = fs.BuildPath(dir, "Start-Prism.ps1");
var args = '-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + entry + '" -Background';
new ActiveXObject("Shell.Application").ShellExecute(exe, args, dir, "open", 0);
'@
    $files['start-background.js'] = [Text.Encoding]::ASCII.GetBytes($launcher)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hashes = [ordered]@{}
        foreach ($name in $files.Keys) {
            $hashes[$name] = [BitConverter]::ToString($sha.ComputeHash($files[$name])).Replace('-','')
        }
        $catalog = ($hashes.Keys | ForEach-Object { "$_ $($hashes[$_])" }) -join "`n"
        $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($catalog))).Replace('-','').ToLowerInvariant()
        # Keep paths short enough for Windows PowerShell 5.1's legacy file APIs.
        $prefix = $key.Substring(0, 24)
        $final = Join-Path $SnapshotRoot $prefix
        foreach ($candidate in [IO.Directory]::GetDirectories($SnapshotRoot, "$prefix*")) {
            if ([IO.Path]::GetFileName($candidate) -notmatch "^$prefix(?:-[0-9a-f]{12})?$") { continue }
            $ok = $true
            foreach ($name in $hashes.Keys) {
                $file = Join-Path $candidate $name
                if (-not [IO.File]::Exists($file) -or
                    [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($file))).Replace('-','') -ne $hashes[$name]) {
                    $ok = $false
                    break
                }
            }
            if ($ok) { return $candidate }
        }
        if ([IO.Directory]::Exists($final) -or [IO.File]::Exists($final)) {
            # Preserve a damaged or user-modified snapshot; move the shortcut only
            # once the replacement has been completely written.
            $final += '-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
        }
        $stage = Join-Path $SnapshotRoot ('.staging-' + [guid]::NewGuid().ToString('N').Substring(0, 16))
        try {
            foreach ($name in $files.Keys) {
                $file = Join-Path $stage $name
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
                [IO.File]::WriteAllBytes($file, $files[$name])
            }
            [IO.Directory]::Move($stage, $final)
        } finally {
            # Only remove the random staging directory created by this call.
            if ([IO.Directory]::Exists($stage) -and [IO.Path]::GetDirectoryName($stage) -eq $SnapshotRoot -and
                [IO.Path]::GetFileName($stage) -match '^\.staging-[0-9a-f]{16}$') {
                Remove-Item -LiteralPath $stage -Force -Recurse
            }
        }
        return $final
    } finally { $sha.Dispose() }
}

function Publish-PrismStartupShortcut {
    param([string]$Staged, [string]$Destination, $Previous, [hashtable]$EntryArgs)
    if (-not ('CodexPrism.StartupShortcut' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace CodexPrism {
    public static class StartupShortcut {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
        static extern bool MoveFileExW(string existing, string replacement, uint flags);
        public static int Publish(string staged, string destination, bool replace) {
            const uint ReplaceExisting=1, WriteThrough=8;
            return MoveFileExW(staged, destination, WriteThrough | (replace ? ReplaceExisting : 0))
                ? 0 : Marshal.GetLastWin32Error();
        }
    }
}
'@
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        if ($Previous) {
            # Revalidate ownership after a sharing conflict; an external writer may
            # have replaced the old link while our same-user install lock was held.
            $current = Get-PrismAutostartEntry @EntryArgs
            if (-not $current -or -not $current.Owned -or $current.LauncherPath -ne $Previous.LauncherPath) {
                throw 'The existing startup shortcut changed during the update.'
            }
            $flags = [IO.File]::GetAttributes($Destination)
            if ($flags -band ([IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::ReparsePoint)) {
                throw 'The Prism startup shortcut is read-only or a reparse point.'
            }
        }
        # A same-directory rename publishes the saved shortcut in one operation.
        # Omit REPLACE_EXISTING on initial install so a name collision is preserved.
        $errorCode = [CodexPrism.StartupShortcut]::Publish($Staged,$Destination,[bool]$Previous)
        if ($errorCode -eq 0) { return }
        if ($errorCode -notin 5,32,33 -or $timer.Elapsed.TotalSeconds -ge 3) {
            throw [ComponentModel.Win32Exception]::new($errorCode)
        }
        Start-Sleep -Milliseconds 100
    }
}

function Set-PrismAutostart {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][bool]$Enabled,
        [string]$SourceRoot = (Split-Path -Parent $PSScriptRoot),
        [string]$DataRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CodexWallpaperPrism'),
        [string]$StartupFolder = [Environment]::GetFolderPath('Startup','DoNotVerify')
    )
    $entryArgs = @{ DataRoot = $DataRoot; StartupFolder = $StartupFolder }
    $snapshotRoot = [IO.Path]::GetFullPath((Join-Path $DataRoot 'autostart'))
    if (-not $Enabled -and -not [IO.Directory]::Exists($snapshotRoot) -and -not (Get-PrismAutostartEntry @entryArgs)) { return $false }
    [void][IO.Directory]::CreateDirectory($snapshotRoot)
    # Synchronize competing app, CLI and plugin versions for the same user.
    $lockPath = Join-Path $snapshotRoot 'install.lock'
    $timeout = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None'); break }
        catch [IO.IOException] { if ($timeout.Elapsed.TotalSeconds -ge 8) { throw }; Start-Sleep -Milliseconds 80 }
    } while ($true)
    try {
        $previous = Get-PrismAutostartEntry @entryArgs
        if ($previous -and -not $previous.Owned) { throw 'The Prism startup shortcut name is already in use by another shortcut.' }
        if (-not $Enabled) {
            if ($previous) { [IO.File]::Delete($previous.ShortcutPath) }
            return $false
        }
        $wscript = Join-Path ([Environment]::SystemDirectory) 'wscript.exe'
        if (-not [IO.File]::Exists($wscript)) { throw 'Windows Script Host is required for hidden startup.' }
        $folder = Install-PrismStartupRuntime -SourceRoot ([IO.Path]::GetFullPath($SourceRoot)) -SnapshotRoot $snapshotRoot
        $launcher = Join-Path $folder 'start-background.js'
        if ($previous -and $previous.Ready -and $previous.LauncherPath -eq $launcher) { return $true }
        [void][IO.Directory]::CreateDirectory($StartupFolder)
        $destination = Join-Path $StartupFolder 'Codex Wallpaper Prism (Background).lnk'
        $tempLink = Join-Path $StartupFolder (([guid]::NewGuid().ToString('N')) + '.lnk')
        try {
            $shell = New-Object -ComObject WScript.Shell
            $shortcut = $null
            try {
                $shortcut = $shell.CreateShortcut($tempLink)
                $shortcut.TargetPath = $wscript
                $shortcut.Arguments = '//B //NoLogo "' + $launcher + '"'
                $shortcut.WorkingDirectory = $folder
                $shortcut.Description = 'Codex Wallpaper Prism background startup'
                $shortcut.Save()
            } finally {
                if ($null -ne $shortcut) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
            }
            Publish-PrismStartupShortcut -Staged $tempLink -Destination $destination -Previous $previous -EntryArgs $entryArgs
        } finally {
            if ([IO.File]::Exists($tempLink)) { [IO.File]::Delete($tempLink) }
        }
        return $true
    } finally { $lock.Dispose() }
}
