# An isolated Startup folder and harmless stand-in renderer; never touch the user's Startup folder.
#requires -Version 5.1
[CmdletBinding()]
param([switch]$Launch)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/PrismAutostart.ps1')
$base = if ($Launch) { [Environment]::GetFolderPath('LocalApplicationData') } else {
    [IO.Directory]::CreateDirectory((Join-Path (Split-Path -Parent $PSScriptRoot) 'dist')).FullName
}
$scratch = Join-Path $base ('prism-startup-test-' + [guid]::NewGuid().ToString('N'))
$data = Join-Path $scratch 'local & data'
$startup = Join-Path $scratch 'Startup for test'
$source = Join-Path $scratch ('Source ' + [char]0x5BC6)
$argsForTest = @{ DataRoot = $data; StartupFolder = $startup }
$utf8 = [Text.UTF8Encoding]::new($false)
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Threading;
public static class PrismStartupSharingTest {
    public static void HoldAgainstRename(string path,int milliseconds) {
        FileStream stream=File.Open(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite);
        Thread releaser=new Thread(delegate() {
            try { Thread.Sleep(milliseconds); } finally { stream.Dispose(); }
        });
        releaser.IsBackground=true;
        releaser.Start();
    }
}
'@
try {
    [void][IO.Directory]::CreateDirectory((Join-Path $source 'scripts'))
    $entry = Join-Path $source 'Start-Prism.ps1'
    $entryCode = 'param([switch]$Background); [IO.File]::WriteAllText((Join-Path $PSScriptRoot "proof.txt"), [string]$Background.IsPresent)'
    [IO.File]::WriteAllText($entry, $entryCode, $utf8)
    [IO.File]::WriteAllText((Join-Path $source 'scripts/codex-runtime.json'), '["Start-Prism.ps1","scripts/codex-runtime.json"]', $utf8)
    if (Get-PrismAutostart @argsForTest) { throw 'Unexpected startup registration.' }
    if (-not (Set-PrismAutostart @argsForTest -Enabled $true -SourceRoot $source)) { throw 'Failed to enable startup.' }
    $first = Get-PrismAutostartEntry @argsForTest
    if (-not $first.Owned -or -not $first.Ready -or -not (Test-Path -LiteralPath $first.LauncherPath)) { throw 'Invalid startup shortcut.' }
    if (-not (Get-PrismAutostart @argsForTest)) { throw 'Missing startup status.' }
    if ([IO.File]::ReadAllText($first.EntryPath) -ne $entryCode) { throw 'Runtime copy mismatch.' }
    [void](Set-PrismAutostart @argsForTest -Enabled $true -SourceRoot $source)
    if ((Get-PrismAutostartEntry @argsForTest).EntryPath -ne $first.EntryPath) { throw 'An unchanged package must reuse its copy.' }
    [IO.File]::WriteAllText($first.EntryPath, '# changed', $utf8)
    [void](Set-PrismAutostart @argsForTest -Enabled $true -SourceRoot $source)
    $repaired = Get-PrismAutostartEntry @argsForTest
    if ($repaired.EntryPath -eq $first.EntryPath -or [IO.File]::ReadAllText($first.EntryPath) -ne '# changed' -or
        [IO.File]::ReadAllText($repaired.EntryPath) -ne $entryCode) { throw 'Repair must replace the shortcut and preserve the edited file.' }
    $first = $repaired

    [IO.File]::WriteAllText($entry, $entryCode + "`n# v2", $utf8)
    $attributes = [IO.File]::GetAttributes($first.ShortcutPath)
    $originalBytes = [Convert]::ToBase64String([IO.File]::ReadAllBytes($first.ShortcutPath))
    [IO.File]::SetAttributes($first.ShortcutPath,($attributes -bor [IO.FileAttributes]::ReadOnly))
    try {
        foreach ($enabled in $false,$true) {
            $refused = $false
            try { [void](Set-PrismAutostart @argsForTest -Enabled $enabled -SourceRoot $source) } catch { $refused = $true }
            if (-not $refused -or [Convert]::ToBase64String([IO.File]::ReadAllBytes($first.ShortcutPath)) -ne $originalBytes -or
                -not ([IO.File]::GetAttributes($first.ShortcutPath) -band [IO.FileAttributes]::ReadOnly)) {
                throw 'Updating or disabling must leave a read-only startup shortcut intact.'
            }
        }
    } finally {
        [IO.File]::SetAttributes($first.ShortcutPath,$attributes)
    }
    # Emulate Explorer or a scanner reading the shortcut without delete sharing.
    [PrismStartupSharingTest]::HoldAgainstRename($first.ShortcutPath,650)
    [void](Set-PrismAutostart @argsForTest -Enabled $true -SourceRoot $source)
    $second = Get-PrismAutostartEntry @argsForTest
    if ($second.EntryPath -eq $first.EntryPath -or [IO.File]::ReadAllText($first.EntryPath) -ne $entryCode) {
        throw 'An update must publish a new snapshot and retain the old runtime.'
    }
    $moved = Join-Path $scratch 'moved plugin'
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($source)) -ne $scratch -or [IO.Path]::GetDirectoryName($moved) -ne $scratch) {
        throw 'Source relocation must stay inside test area.'
    }
    [IO.Directory]::Move($source, $moved)
    if (-not (Get-PrismAutostart @argsForTest)) { throw 'Relocating the plugin must not break startup.' }
    if ($Launch) {
        $proof = Join-Path ([IO.Path]::GetDirectoryName($second.EntryPath)) 'proof.txt'
        Start-Process -FilePath $second.ShortcutPath -WindowStyle Hidden
        $limit = [datetime]::UtcNow.AddSeconds(12)
        while (-not [IO.File]::Exists($proof) -and [datetime]::UtcNow -lt $limit) { Start-Sleep -Milliseconds 100 }
        if (-not [IO.File]::Exists($proof) -or [IO.File]::ReadAllText($proof) -ne 'True') {
            throw 'The shortcut did not start the copied renderer with -Background.'
        }
    }
    if ((Set-PrismAutostart @argsForTest -Enabled $false -SourceRoot $source) -or (Get-PrismAutostart @argsForTest)) { throw 'Failed to disable startup.' }
    if (-not [IO.File]::Exists($second.EntryPath)) { throw 'Disable removed a possibly running renderer.' }

    # Existing shortcuts created by the user are never replaced or deleted.
    $shell = New-Object -ComObject WScript.Shell
    try {
        $unrelated = $shell.CreateShortcut($second.ShortcutPath)
        $unrelated.TargetPath = [Environment]::SystemDirectory + '\notepad.exe'
        $unrelated.Description = 'user-owned'
        $unrelated.Save()
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($unrelated)
    } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
    foreach ($enabled in $false,$true) {
        $refused = $false
        try { [void](Set-PrismAutostart @argsForTest -Enabled $enabled -SourceRoot $moved) } catch { $refused = $true }
        if (-not $refused -or -not [IO.File]::Exists($second.ShortcutPath)) { throw 'Unrelated shortcut was not preserved.' }
    }
    'PASS: stable runtime, repeat enable, atomic update through a sharing conflict, source relocation, disable, read-only and foreign shortcut handling.'
    if ($Launch) { 'PASS: Windows launched an isolated Startup shortcut with -Background from the relocated runtime.' }
} finally {
    $resolved = [IO.Path]::GetFullPath($scratch)
    if ([IO.Path]::GetDirectoryName($resolved).TrimEnd('\') -eq $base.TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved) -match '^prism-startup-test-[0-9a-f]{32}$' -and [IO.Directory]::Exists($resolved)) {
        Remove-Item -LiteralPath $resolved -Force -Recurse
    }
}
