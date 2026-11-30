# Exercise the actual WPF modal and its asynchronous directory listing.
#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $src 'PrismSettings.ps1')
. (Join-Path $src 'PrismPanel.ps1')

$fixture = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('prism-path-' + [guid]::NewGuid().ToString('N'))))
$sub = $fixture.CreateSubdirectory('夏日 [1]')
$imagePath = Join-Path $fixture.FullName '景色 [1].png'
$moviePath = Join-Path $fixture.FullName 'Movie.WEBM'
$hiddenPath = Join-Path $fixture.FullName 'private.tmp'
foreach ($p in $imagePath,$moviePath,$hiddenPath) { [IO.File]::WriteAllBytes($p,[byte[]]@()) }
$owner = (New-PrismPanel).Window
$owner.WindowStartupLocation = 'Manual'; $owner.Left = -12000; $owner.Top = -12000
$owner.ShowInTaskbar = $false; $owner.ShowActivated = $false
$driver = [pscustomobject]@{ Scenario=''; Step=0; Error=''; Ticks=0 }
function Click-PathButton($Button) {
    if (-not $Button.IsEnabled) { throw ('Button is disabled: ' + $Button.Name) }
    $Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}
# Use the registration point only to keep this test window off-screen and drive its own controls.
function Initialize-PrismDockDialog([Windows.Window]$Window, [Windows.Window]$Owner) {
    if ($Window.Owner -ne $Owner) { throw 'Dialog lost its WPF owner.' }
    $Window.WindowStartupLocation = 'Manual'; $Window.Left = -12000; $Window.Top = -12000
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(50)
    $timer.Add_Tick({
        try {
            $driver.Ticks++
            if ($driver.Ticks -gt 120) { throw ('Timed out in ' + $driver.Scenario + ' / ' + $driver.Step) }
            $list = $Window.FindName('Results')
            $address = $Window.FindName('Address')
            $confirm = $Window.FindName('Confirm')
            if ($null -eq $list.ItemsSource -or -not $list.IsEnabled) { return }
            if ($Window.TryFindResource('PanelInk') -ne $Owner.Resources['PanelInk'] -or -not $address.Style) {
                throw 'The file browser does not use its parent palette and controls.'
            }
            switch ($driver.Scenario) {
                'File' {
                    switch ($driver.Step) {
                        0 {
                            if ($list.Items.Count -ne 3 -or $list.Items[0].FullPath -ne $sub.FullName) { throw 'Expected folder first, plus the supported image and movie.' }
                            $Window.FindName('Filter').SelectedValue = 'video'
                            if ($list.Items.Count -ne 2 -or $list.Items[1].FullPath -ne $moviePath) {
                                throw ('The video filter failed: ' + $Window.FindName('Filter').SelectedValue + ' / ' + (($list.Items | ForEach-Object Kind) -join ','))
                            }
                            $Window.FindName('Filter').SelectedValue = 'image'
                            if ($list.Items.Count -ne 2 -or $list.Items[1].FullPath -ne $imagePath) { throw 'The image filter failed.' }
                            $address.Text = $sub.FullName
                            Click-PathButton $Window.FindName('Go')
                            $driver.Step++
                        }
                        1 {
                            if ($address.Text -ne $sub.FullName -or $list.Items.Count) { throw 'Navigating to the empty Unicode folder failed.' }
                            Click-PathButton $Window.FindName('Up')
                            $driver.Step++
                        }
                        2 {
                            if ($address.Text -ne $fixture.FullName) { throw 'Up did not return to the parent.' }
                            Click-PathButton $Window.FindName('Drives')
                            $driver.Step++
                        }
                        3 {
                            if (-not $list.Items.Count -or $list.Items[0].Kind -ne 'drive') { throw 'Drive switcher is empty.' }
                            Click-PathButton $Window.FindName('Back')
                            $driver.Step++
                        }
                        4 {
                            if ($address.Text -ne $fixture.FullName) { throw 'Back did not return to the fixture.' }
                            $address.Text = $hiddenPath
                            Click-PathButton $Window.FindName('Go')
                            $driver.Step++
                        }
                        5 {
                            if ($Window.FindName('Status').Text -notlike '*格式*') { throw 'An unsupported path should leave the chooser open.' }
                            $address.Text = $fixture.FullName
                            $list.SelectedIndex = 1
                            Click-PathButton $confirm
                            $driver.Step++
                        }
                    }
                }
                'Folder' {
                    if ($Window.FindName('Filter').Visibility -ne 'Collapsed' -or $list.Items.Count -ne 1) { throw 'Folder mode must list directories only.' }
                    $list.SelectedIndex = 0
                    Click-PathButton $confirm
                }
                'CurrentFolder' { Click-PathButton $confirm }
                'Cancel' { Click-PathButton $Window.FindName('CloseView') }
            }
        } catch {
            $driver.Error = $_.Exception.ToString()
            $Window.Close()
        }
    }.GetNewClosure())
    $Window.Add_Closed({ $timer.Stop() }.GetNewClosure())
    $timer.Start()
}
try {
    $owner.Show()
    foreach ($mode in 'Dark','Light','HighContrast') {
        Set-PrismPanelPalette -Window $owner -Material frost -Appearance $mode
        foreach ($scenario in 'File','Folder','CurrentFolder','Cancel') {
            $driver.Scenario = $scenario; $driver.Step = 0; $driver.Ticks = 0
            if ($scenario -in 'File','Cancel') {
                $result = Select-PrismWallpaperFile -Owner $owner -InitialDirectory $fixture.FullName
            } else { $result = Select-PrismDirectory -Owner $owner -InitialDirectory $fixture.FullName }
            if ($driver.Error) { throw $driver.Error }
            if (($scenario -eq 'File' -and $result -ne $imagePath) -or
                ($scenario -eq 'Folder' -and $result -ne $sub.FullName) -or
                ($scenario -eq 'CurrentFolder' -and $result -ne $fixture.FullName) -or
                ($scenario -eq 'Cancel' -and $null -ne $result)) { throw "Wrong $scenario result in $mode." }
        }
    }
    'PASS: themed file/folder modals, all three palettes, navigation, Unicode paths, media filters, invalid paths, apply and cancel.'
} finally {
    $owner.Close()
    foreach ($p in $imagePath,$moviePath,$hiddenPath) { [IO.File]::Delete($p) }
    $sub.Delete(); $fixture.Delete()
}
