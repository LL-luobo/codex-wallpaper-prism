#requires -Version 5.1
param()
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$tests = Join-Path $repo 'tests'
$scratch = Join-Path $repo ('dist/control-' + [guid]::NewGuid().ToString('N').Substring(0,8))
Add-Type -AssemblyName System.IO.Compression.FileSystem
try {
    [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $repo 'dist/codex-wallpaper-prism.zip'), $scratch)
    $runtime = Join-Path $scratch 'skills/codex-wallpaper-prism/runtime'
    # Probe the real single-instance controller first; it checks for a running
    # user companion before starting its own process with temporary preferences.
    & powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $tests 'Test-PluginControls.ps1') -RuntimeRoot $runtime
    if ($LASTEXITCODE) { throw 'Packaged controller integration test failed.' }
    & powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $tests 'Test-Controls.ps1')
    if ($LASTEXITCODE) { throw 'Settings panel integration test failed.' }
} finally {
    if ([IO.Directory]::Exists($scratch)) { [IO.Directory]::Delete($scratch, $true) }
}
