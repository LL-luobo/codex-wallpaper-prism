# Exercise the actual packaged controller from an extracted ZIP in a disposable settings file.
# Run in a Windows STA session with the normal companion closed.
#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RuntimeRoot)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $RuntimeRoot).Path
$controller = Join-Path $root 'scripts/prism-control.ps1'
$entry = Join-Path $root 'Start-Prism.ps1'
$psExe = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
$config = Join-Path ([IO.Path]::GetTempPath()) ("prism-verify-" + [guid]::NewGuid() + '.json')
$child = $null

function Invoke-Control([string[]]$Arguments) {
    $text = & $psExe -NoProfile -STA -ExecutionPolicy Bypass -File $controller @Arguments
    if ($LASTEXITCODE) { throw "Controller failed for $($Arguments[0]): $text" }
    $text | ConvertFrom-Json -ErrorAction Stop
}

try {
    $idle = Invoke-Control @('Status')
    if (-not $idle.ok -or $idle.running) { throw 'Close the other companion before running this test.' }
    $list = Invoke-Control @('Presets')
    if ($list.presets.Count -ne 7) { throw 'The packaged catalog is incomplete.' }
    # An existing config also keeps this test independent of the user's Steam preferences.
    [IO.File]::WriteAllText($config, '{"Version":1,"Preset":"Crystal","Strength":20,"Blur":12}')
    $arguments = @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $entry),'-Background','-SettingsPath',('"{0}"' -f $config))
    $child = Start-Process $psExe -ArgumentList $arguments -PassThru -WindowStyle Hidden
    $limit = [datetime]::UtcNow.AddSeconds(25)
    do {
        if ($child.HasExited) { throw 'The packaged companion exited at startup.' }
        Start-Sleep -Milliseconds 150
        $state = Invoke-Control @('Status')
    } until ($state.running -or [datetime]::UtcNow -gt $limit)
    if (-not $state.running -or $state.processId -ne $child.Id) { throw 'Could not reach the test companion.' }
    if ($state.settingsVisible -or $state.settingsRequested) { throw 'Background launch unexpectedly opened settings.' }

    foreach ($effect in 'Frost','Prism','Smoke','Fluted') {
        $state = Invoke-Control @('SetPreset','-Preset',$effect)
        if (-not $state.ok -or $state.preset -ne $effect) { throw "Could not apply $effect." }
    }
    $state = Invoke-Control @('Tune','-Strength','17','-Blur','8')
    if ($state.material -ne 'fluted' -or $state.strength -ne 17 -or $state.blur -ne 8) { throw 'Tuning lost the material.' }
    if ((Invoke-Control @('Pause')).enabled) { throw 'The panel did not pause.' }
    if (-not (Invoke-Control @('Resume')).enabled) { throw 'The panel did not resume.' }
    $list = Invoke-Control @('Search','-Limit','3')
    if (-not $list.ok -or $list.items.Count -gt 3) { throw 'The packaged Steam library search failed.' }
    $null = Invoke-Control @('Quit')
    if (-not $child.WaitForExit(5000)) { throw 'The explicit background exit command did not stop the helper.' }
    'PASS: hidden startup, live status, four material switches, tuning, pause/resume, Steam search and background exit.'
} finally {
    if ($child) {
        if (-not $child.HasExited) {
            $child.Refresh()
            [void]$child.CloseMainWindow()
            if (-not $child.WaitForExit(4000)) { $child.Kill(); $child.WaitForExit() }
        }
        $child.Dispose()
    }
    if ([IO.File]::Exists($config)) { [IO.File]::Delete($config) }
}
