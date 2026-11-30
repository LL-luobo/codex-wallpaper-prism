[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName WindowsBase,PresentationFramework,PresentationCore
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $src 'PrismLibrary.ps1')
. (Join-Path $src 'PrismLibraryPicker.ps1')

# Exercise real discovery under ShowDialog, with enough I/O delay to interact during scans.
$fixture = Join-Path $PSScriptRoot ('picker-' + [guid]::NewGuid().ToString('N'))
$workshop = Join-Path $fixture 'steamapps/workshop/content/431960'
$owner = [Windows.Window]::new()
$owner.WindowStartupLocation = 'Manual'
$owner.Left = -24000
$owner.Top = -24000
$owner.ShowInTaskbar = $false
$probe = @{ Error = ''; Checked = $false; FolderOpened = $false }
function Wait-PickerRows($dialog) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($dialog.FindName('Results').Items.Count -eq 0) {
        if ($clock.ElapsedMilliseconds -gt 7000) { throw ('Scan did not finish: ' + $dialog.FindName('Status').Text) }
        $frame = [Windows.Threading.DispatcherFrame]::new()
        [void]$dialog.Dispatcher.BeginInvoke([Action]{ $frame.Continue = $false },[Windows.Threading.DispatcherPriority]::ApplicationIdle)
        [Windows.Threading.Dispatcher]::PushFrame($frame)
        Start-Sleep -Milliseconds 10
    }
}
try {
    foreach ($id in '101','202','303') {
        $dir = [IO.Directory]::CreateDirectory((Join-Path $workshop $id)).FullName
        $manifest = if ($id -eq '303') { @{type='application'; file='sample.exe'} } else { @{type='video'; file='sample.mp4'} }
        $manifest.title = 'Wallpaper ' + $id
        [IO.File]::WriteAllText((Join-Path $dir 'project.json'), ($manifest | ConvertTo-Json))
        [IO.File]::WriteAllText((Join-Path $dir $manifest.file), 'inert fixture')
    }
    $bridge = [Uri]::new($script:PrismLibraryBridge).AbsoluteUri | ConvertTo-Json -Compress
    $script:PrismLibraryBridge = Join-Path $fixture 'delayed.mjs'
    [IO.File]::WriteAllText($script:PrismLibraryBridge, "import {writeFileSync} from 'node:fs'; writeFileSync(new URL('./child-pid',import.meta.url),String(process.pid)); await new Promise(done => setTimeout(done,650)); await import($bridge);")
    $owner.Show()
    $abort = [Action]{
        $dialog = $owner.OwnedWindows | Select-Object -First 1
        try {
            $file = Join-Path $fixture 'child-pid'
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (-not [IO.File]::Exists($file) -and $clock.ElapsedMilliseconds -lt 4000) { Start-Sleep -Milliseconds 10 }
            $probe.Child = [Diagnostics.Process]::GetProcessById([int][IO.File]::ReadAllText($file))
            if ($dialog.FindName('Confirm').IsEnabled -or $dialog.FindName('Results').Items.Count) { throw 'A scan blocked the dispatcher or allowed a stale selection.' }
            $dialog.FindName('Search').Text = 'still responsive'
        } catch { $probe.Error = $_.Exception.Message }
        finally { $dialog.Close() }
    }
    [void]$owner.Dispatcher.BeginInvoke($abort,[Windows.Threading.DispatcherPriority]::ApplicationIdle)
    $cancelled = Select-PrismLibraryWallpaper -Owner $owner -InitialRoot $workshop
    if ($probe.Error) { throw $probe.Error }
    if ($cancelled -or -not $probe.Child.WaitForExit(2000) -or $probe.Child.ExitCode -eq 0) { throw 'Closing the picker did not cancel its running scanner.' }
    $probe.Child.Dispose()
    $check = [Action]{
        $dialog = $owner.OwnedWindows | Select-Object -First 1
        try {
            $results = $dialog.FindName('Results')
            $search = $dialog.FindName('Search')
            $confirm = $dialog.FindName('Confirm')
            Wait-PickerRows $dialog
            if ($results.Items.Count -ne 3) { throw ('Expected three rows: ' + $dialog.FindName('Status').Text) }
            if ($results.SelectedItem.Item.WorkshopId -ne '202') { throw 'The active project was not selected on opening.' }
            $closeFolder = [Action]{
                $child = $dialog.OwnedWindows | Select-Object -First 1
                if ($child) {
                    try { $probe.FolderOpened = $null -ne $child.FindName('Address') }
                    finally { $child.Close() }
                }
            }.GetNewClosure()
            [void]$dialog.Dispatcher.BeginInvoke($closeFolder,[Windows.Threading.DispatcherPriority]::ApplicationIdle)
            $dialog.FindName('ChooseFolder').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            if (-not $probe.FolderOpened -or $results.SelectedItem.Item.WorkshopId -ne '202') {
                throw ('The folder chooser did not return to the same selection: ' + $dialog.FindName('Status').Text)
            }
            $results.SelectedIndex = 0
            $dialog.FindName('Refresh').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Wait-PickerRows $dialog
            if ($results.SelectedItem.Item.WorkshopId -ne '101') { throw 'Rescan lost the selected project.' }
            $results.SelectedIndex = 1
            $dialog.FindName('Refresh').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Wait-PickerRows $dialog
            if ($results.SelectedItem.Item.WorkshopId -ne '202') { throw 'Rescan reset a manual selection to the first row.' }
            $search.Text = 'missing'
            if ($results.Items.Count -or $confirm.IsEnabled) { throw 'Empty search left a stale selectable project.' }
            $dialog.FindName('ClearSearch').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            if ($results.Items.Count -ne 3 -or $search.Text) { throw 'Clearing the search did not restore the library.' }
            $search.Text = '303'
            if ($results.Items.Count -ne 1 -or $confirm.IsEnabled) { throw 'An unsupported project was selectable.' }
            $search.Text = '202'
            if ($results.SelectedItem.Item.WorkshopId -ne '202' -or -not $confirm.IsEnabled) { throw 'Search did not select the requested wallpaper.' }
            $dialog.FindName('Refresh').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            $dialog.FindName('Refresh').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Wait-PickerRows $dialog
            if ($results.Items.Count -ne 1 -or $results.SelectedItem.Item.WorkshopId -ne '202') { throw 'Refresh lost the active search.' }
            $probe.Checked = $true
            $confirm.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        } catch { $probe.Error = $_.Exception.GetBaseException().Message }
        finally { if ($dialog -and $dialog.IsVisible) { $dialog.Close() } }
    }
    [void]$owner.Dispatcher.BeginInvoke($check,[Windows.Threading.DispatcherPriority]::ApplicationIdle)
    $picked = Select-PrismLibraryWallpaper -Owner $owner -InitialRoot $workshop -InitialProjectPath (Join-Path $workshop '202/project.json')
    if ($probe.Error) { throw $probe.Error }
    if (-not $probe.Checked -or $picked.Item.WorkshopId -ne '202' -or $picked.Root -ne $workshop) {
        throw 'Confirm did not return the selected project and library.'
    }
    $controls = [IO.File]::ReadAllText((Join-Path $src 'PrismPanelControls.xaml'))
    $owner.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($controls))
    Set-PrismPanelPalette -Window $owner -Appearance Light -Material prism
    $view = New-PrismLibraryPickerView -Owner $owner
    try {
        $view.Window.Show()
        foreach ($appearance in 'Light','Dark','HighContrast') {
            Set-PrismPanelPalette -Window $owner -Appearance $appearance -Material prism
            $view.Window.UpdateLayout()
            if ($view.Search.Foreground -ne $owner.Resources['PanelInk'] -or $view.Confirm.Style -ne $owner.FindResource('PanelPrimaryButton')) {
                throw "The picker did not follow the owner theme: $appearance."
            }
        }
        $view.Window.Width = 430
        $view.Window.Height = 480
        $view.Window.UpdateLayout()
        $preview = $view.Window.FindName('PreviewPane')
        if ([Windows.Controls.Grid]::GetRow($preview) -ne 1 -or $preview.ActualHeight -lt 50 -or $view.Results.ActualHeight -lt 80) {
            throw 'The narrow picker did not keep the list and cover visible.'
        }
    } finally { $view.Window.Close() }
    'Library scan, current selection, rescan, unsupported item, search, clear, confirmation, three appearances and compact layout passed.'
} finally {
    $owner.Close()
    $resolved = [IO.Path]::GetFullPath($fixture)
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetFullPath($PSScriptRoot) -and [IO.Path]::GetFileName($resolved) -match '^picker-[0-9a-f]{32}$' -and [IO.Directory]::Exists($resolved)) {
        [IO.Directory]::Delete($resolved, $true)
    }
}
