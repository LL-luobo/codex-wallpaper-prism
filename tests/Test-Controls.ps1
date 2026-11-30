# Run in a separate Windows PowerShell 5.1 STA process with no companion already running.
[CmdletBinding()]
param([switch]$Workshop)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName WindowsBase,PresentationFramework,PresentationCore
$app = [Windows.Application]::new()
$app.ShutdownMode = 'OnExplicitShutdown'
$root = Split-Path -Parent $PSScriptRoot
$testFile = Join-Path ([IO.Path]::GetTempPath()) (([guid]::NewGuid().ToString()) + '.json')
$run = [pscustomobject]@{ Stage = 0; Opened = $false; Failure = ''; Finished = $false; Limit = [datetime]::UtcNow.AddSeconds(15) }
$pick = [pscustomobject]@{ Item = $null; Failure = '' }
$pickerDriver = [Windows.Threading.DispatcherTimer]::new()
$pickerDriver.Interval = [timespan]::FromMilliseconds(120)
$pickerDriver.Add_Tick({
    $picker = @([Windows.PresentationSource]::CurrentSources |
        ForEach-Object RootVisual | Where-Object { $_ -is [Windows.Window] -and $_.FindName('Results') }) | Select-Object -First 1
    if (-not $picker) { return }
    try {
        $results = $picker.FindName('Results')
        if ($results.Items.Count -eq 0) {
            if ([datetime]::UtcNow -lt $run.Limit) { return }
            throw ('Workshop list is empty. ' + $picker.FindName('Status').Text)
        }
        $row = $results.Items | Where-Object { $_.Item.Source -eq 'workshop' -and $_.Item.Type -eq 'video' -and $_.Selectable } | Select-Object -First 1
        if (-not $row) { throw 'The integration test requires at least one downloaded video wallpaper.' }
        $picker.FindName('Search').Text = $row.Item.WorkshopId
        $pick.Item = $results.SelectedItem.Item
        $pickerDriver.Stop()
        $picker.FindName('Confirm').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    } catch {
        $pick.Failure = $_.Exception.Message
        $pickerDriver.Stop()
        $picker.Close()
    }
}.GetNewClosure())
$driver = [Windows.Threading.DispatcherTimer]::new()
$driver.Interval = [timespan]::FromMilliseconds(180)
$driver.Add_Tick({
    $window = $null
    foreach ($candidate in $app.Windows) {
        if ($candidate.Title -eq 'Codex Wallpaper Prism') {
            $window = $candidate
            break
        }
    }
    if (-not $window) { return }
    try {
        if ([datetime]::UtcNow -gt $run.Limit) { throw "Timed out at step $($run.Stage)." }
        $preset = $window.FindName('Preset')
        $strength = $window.FindName('Strength')
        $blur = $window.FindName('Blur')
        $start = $window.FindName('Start')
        $stop = $window.FindName('Stop')
        $click = [Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent)
        switch ($run.Stage) {
            0 {
                if ($preset.SelectedValue -ne 'Crystal' -or $strength.Value -ne 20) { throw 'Default config was not applied.' }
                if ((-not $run.Opened -and $window.IsVisible) -or $window.ShowInTaskbar) { throw 'Background launch exposed a settings window.' }
                if ($Workshop) {
                    if (-not $run.Opened) {
                        $chip = $app.Windows | Where-Object { $_.IsVisible -and $_.FindName('PrismEntry') } | Select-Object -First 1
                        if (-not $chip) { return }
                        $chip.FindName('PrismEntry').RaiseEvent($click)
                        $run.Opened = $true
                        return
                    }
                    if (-not $window.IsVisible) { return }
                    if (-not $pick.Item) {
                        $run.Limit = [datetime]::UtcNow.AddSeconds(35)
                        $pickerDriver.Start()
                        $window.FindName('Library').RaiseEvent($click)
                        if ($pick.Failure) { throw $pick.Failure }
                        if (-not $pick.Item) { throw 'No Workshop item was confirmed.' }
                    }
                    if ($window.FindName('SourceLabel').ToolTip -ne $pick.Item.ProjectPath) { return }
                }
                $preset.SelectedValue = 'Crisp'
                if ($strength.Value -ne 10 -or $blur.Value -ne 0) { throw 'The preset did not change both sliders.' }
                $stop.RaiseEvent($click)
                if (-not $start.IsEnabled -or $stop.IsEnabled) { throw 'Pause did not release the overlay.' }
                $start.RaiseEvent($click)
                if ($start.IsEnabled -or -not $stop.IsEnabled) { throw 'Resume did not recreate the session.' }
                $preset.SelectedValue = 'Fluted'
                if ($strength.Value -ne 26 -or $blur.Value -ne 3) { throw 'Fluted defaults were not applied.' }
                $strength.Value = 25
                if ($preset.SelectedIndex -ne -1) { throw 'A custom blend was labeled as a preset.' }
                $run.Stage = 1
            }
            1 {
                if (-not [IO.File]::Exists($testFile)) { return }
                $firstSave = [IO.File]::ReadAllText($testFile) | ConvertFrom-Json
                if ($firstSave.Strength -ne 25 -or $firstSave.Material -ne 'fluted') { throw 'Slider edit lost its glass material.' }
                $preset.SelectedValue = 'Prism'
                $run.Stage = 2
            }
            2 {
                $saved = [IO.File]::ReadAllText($testFile) | ConvertFrom-Json
                if ($saved.Preset -ne 'Prism') { return }
                if ($saved.Strength -ne 28 -or $saved.Blur -ne 4 -or $saved.Material -ne 'prism') { throw 'Saved config is inconsistent.' }
                $run.Finished = $true
                $driver.Stop()
                $window.FindName('Quit').RaiseEvent($click)
            }
        }
    } catch {
        $run.Failure = $_.Exception.Message
        $driver.Stop()
        $window.FindName('Quit').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    }
}.GetNewClosure())
try {
    $driver.Start()
    & (Join-Path $root 'Start-Prism.ps1') -Background -SettingsPath $testFile -ErrorAction Stop
    if ($run.Failure) { throw $run.Failure }
    if (-not $run.Finished) { throw 'The panel did not open. Close the other running Prism instance and retry.' }
    . (Join-Path $root 'src/PrismSettings.ps1')
    $loaded = Read-PrismSettings $testFile
    if ($loaded.Preset -ne 'Prism' -or $loaded.Material -ne 'prism') { throw 'Preferences did not round-trip.' }
    if ($Workshop -and $loaded.ProjectPath -ne $pick.Item.ProjectPath) { throw 'The selected Workshop project was not persisted.' }
    'PASS: production startup, preset selection, pause/resume, custom sliders, first and repeat saves, preference reload, and clean exit.'
} finally {
    $pickerDriver.Stop()
    $driver.Stop()
    if ([IO.File]::Exists($testFile)) { [IO.File]::Delete($testFile) }
}
