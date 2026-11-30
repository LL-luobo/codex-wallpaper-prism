# Native WPF browsers for local media and Wallpaper Engine library folders.
function New-PrismPathPickerView {
    param([Windows.Window]$Owner, [switch]$Directory)
    if (-not ('CodexPrism.PrismPathEntry' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'PrismPathEntries.cs')
    }
    $window = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PrismPathPicker.xaml')))
    if ($Owner -and $Owner.TryFindResource('PanelButton')) {
        $window.Resources.MergedDictionaries.Add($Owner.Resources)
    } else {
        . (Join-Path $PSScriptRoot 'PrismPanelGlass.ps1')
        $styles = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PrismPanelControls.xaml'))
        $window.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($styles))
        $appearance = if ([Windows.SystemParameters]::HighContrast) { 'HighContrast' } else { 'Dark' }
        Set-PrismPanelPalette -Window $window -Appearance $appearance
    }
    $view = [ordered]@{ Window = $window }
    foreach ($name in 'Heading','CloseView','Back','Up','Address','Go','Drives','Pictures','Videos',
        'Filter','Results','Empty','Status','Cancel','Confirm') {
        $view[$name] = $window.FindName($name)
    }
    if ($Directory) {
        $window.Title = $view.Heading.Text = '选择壁纸库目录'
        $view.Filter.Visibility = $view.Pictures.Visibility = $view.Videos.Visibility = 'Collapsed'
        $view.Confirm.Content = '选择此目录'
        [Windows.Automation.AutomationProperties]::SetName($view.Results,'文件夹')
    } else {
        foreach ($item in @(@{Id='all'; Label='图片和视频'},@{Id='image'; Label='仅图片'},@{Id='video'; Label='仅视频'})) {
            [void]$view.Filter.Items.Add([pscustomobject]$item)
        }
        $view.Filter.SelectedValue = 'all'
    }
    if ($Owner) {
        $window.Owner = $Owner
        if (Get-Command Initialize-PrismDockDialog -CommandType Function -ErrorAction SilentlyContinue) {
            Initialize-PrismDockDialog -Window $window -Owner $Owner
        }
    }
    return [pscustomobject]$view
}

function Show-PrismPathPicker {
    param([Windows.Window]$Owner, [string]$InitialDirectory, [switch]$Directory)
    $view = New-PrismPathPickerView -Owner $Owner -Directory:$Directory
    $foldersOnly = [bool]$Directory
    $pictures = [Environment]::GetFolderPath('MyPictures')
    $videos = [Environment]::GetFolderPath('MyVideos')
    $view.Pictures.IsEnabled = [bool]$pictures
    $view.Videos.IsEnabled = [bool]$videos
    $startPath = $InitialDirectory
    if (-not $startPath -and -not $foldersOnly) { $startPath = $pictures }
    $state = [pscustomobject]@{
        Current = ''; Initialized = $false; Result = $null; Pending = $null
        History = [Collections.Generic.Stack[string]]::new()
    }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(45)

    $updateButtons = {
        $currentAddress = if ($state.Current) { $state.Current } else { '此电脑' }
        $typed = $view.Address.Text.Trim()
        $typedPath = $typed -and $typed -ne $currentAddress
        $selected = $view.Results.SelectedItem
        $view.Back.IsEnabled = $state.History.Count -gt 0
        $view.Up.IsEnabled = [bool]$state.Current
        $view.Confirm.IsEnabled = -not $state.Pending -and (
            $typedPath -or ($selected -and ($foldersOnly -or -not $selected.IsDirectory)) -or ($foldersOnly -and $state.Current))
    }.GetNewClosure()
    $filter = {
        if ($null -eq $view.Results.ItemsSource) { return }
        $itemsView = [Windows.Data.CollectionViewSource]::GetDefaultView($view.Results.ItemsSource)
        $kind = if ($view.Filter.SelectedItem) { $view.Filter.SelectedItem.Id }
        if ($kind -in 'image','video') {
            $itemsView.Filter = [Predicate[object]]{ param($row) $row.IsDirectory -or $row.Kind -eq $kind }.GetNewClosure()
        } else { $itemsView.Filter = $null }
        $view.Empty.Text = if ($itemsView.IsEmpty) {
            if ($foldersOnly) { '此处没有子文件夹' } else { '此处没有匹配的图片或视频' }
        } else { '' }
        $view.Status.Text = '{0} 项' -f $view.Results.Items.Count
        & $updateButtons
    }.GetNewClosure()

    # Resolve relative addresses against the displayed directory. Start a fresh
    # task for every navigation; late completions cannot replace the new listing.
    $navigate = {
        param([string]$path, [string]$intent = 'Browse')
        try {
            $path = [Environment]::ExpandEnvironmentVariables($path.Trim().Trim('"'))
            if ($path -eq '此电脑') { $path = '' }
            if ($path) {
                if ($path -match '^[A-Za-z]:$') { $path += '\' }
                if (-not [IO.Path]::IsPathRooted($path)) {
                    if (-not $state.Current) { throw '请输入包含驱动器或共享目录的完整路径。' }
                    $path = [IO.Path]::Combine($state.Current, $path)
                }
                $path = [IO.Path]::GetFullPath($path)
            }
            if ($state.Pending) { $state.Pending.Token.Cancel(); $state.Pending.Token.Dispose() }
            $token = [Threading.CancellationTokenSource]::new()
            $confirmFolder = $foldersOnly -and $intent -eq 'Accept' -and $path
            $task = [CodexPrism.PrismPathEntry]::ReadAsync($path,$foldersOnly,[bool]$confirmFolder,$token.Token)
            $state.Pending = [pscustomobject]@{ Path=$path; Intent=$intent; Task=$task; Token=$token }
            $view.Status.Text = '正在读取…'
            $view.Empty.Text = ''
            $view.Results.IsEnabled = $false
            & $updateButtons
            $timer.Start()
        } catch { $view.Status.Text = $_.Exception.GetBaseException().Message }
    }.GetNewClosure()

    $timer.Add_Tick({
        $request = $state.Pending
        if (-not $request -or -not $request.Task.IsCompleted) { return }
        $timer.Stop()
        $state.Pending = $null
        $request.Token.Dispose()
        $view.Results.IsEnabled = $true
        try {
            $listing = $request.Task.GetAwaiter().GetResult()
            if ($listing.IsFile) {
                if ($foldersOnly) { throw '请选择文件夹。' }
                if (-not [CodexPrism.PrismPathEntry]::MediaKind($request.Path)) { throw '这个文件格式无法用作本地壁纸。' }
                $state.Result = $request.Path
                $view.Window.DialogResult = $true
                return
            }
            if ($foldersOnly -and $request.Intent -eq 'Accept' -and $request.Path) {
                $state.Result = $request.Path
                $view.Window.DialogResult = $true
                return
            }
            if ($request.Intent -eq 'Back') { [void]$state.History.Pop() }
            elseif ($state.Initialized -and $request.Path -ne $state.Current) { $state.History.Push($state.Current) }
            $state.Current = $request.Path
            $state.Initialized = $true
            $view.Address.Text = if ($state.Current) { $state.Current } else { '此电脑' }
            $view.Results.ItemsSource = $listing.Entries
            & $filter
        } catch {
            $view.Status.Text = $_.Exception.GetBaseException().Message
            if (-not $state.Initialized) { $view.Empty.Text = '可从「此电脑」选择驱动器，或输入其他路径。' }
        }
        & $updateButtons
    }.GetNewClosure())

    $confirm = {
        $address = $view.Address.Text.Trim()
        $displayed = if ($state.Current) { $state.Current } else { '此电脑' }
        if ($address -and $address -ne $displayed) { & $navigate $address 'Accept'; return }
        $row = $view.Results.SelectedItem
        if ($row) { & $navigate $row.FullPath 'Accept' }
        elseif ($foldersOnly -and $state.Current) { & $navigate $state.Current 'Accept' }
    }.GetNewClosure()
    $back = { if ($state.History.Count) { & $navigate $state.History.Peek() 'Back' } }.GetNewClosure()
    $up = {
        if ($state.Current) {
            $parent = [IO.Directory]::GetParent($state.Current)
            & $navigate $(if ($parent) { $parent.FullName } else { '' })
        }
    }.GetNewClosure()
    $view.Go.Add_Click({ & $navigate $view.Address.Text }.GetNewClosure())
    $view.Back.Add_Click($back)
    $view.Up.Add_Click($up)
    $view.Drives.Add_Click({ & $navigate '' }.GetNewClosure())
    $view.Pictures.Add_Click({ & $navigate $pictures }.GetNewClosure())
    $view.Videos.Add_Click({ & $navigate $videos }.GetNewClosure())
    $view.Filter.Add_SelectionChanged($filter)
    $view.Results.Add_SelectionChanged($updateButtons)
    $view.Address.Add_TextChanged($updateButtons)
    $view.Confirm.Add_Click($confirm)
    $view.CloseView.Add_Click({ $view.Window.DialogResult = $false }.GetNewClosure())
    $view.Results.Add_MouseDoubleClick({
        param($sender,$eventArgs)
        $element = $eventArgs.OriginalSource -as [Windows.DependencyObject]
        if ($element) {
            $container = [Windows.Controls.ItemsControl]::ContainerFromElement($sender,$element)
            if ($container -is [Windows.Controls.ListBoxItem]) { & $navigate $container.Content.FullPath }
        }
    }.GetNewClosure())
    $view.Window.Add_PreviewKeyDown({
        param($sender,$eventArgs)
        $mods = [Windows.Input.Keyboard]::Modifiers
        $key = if ($eventArgs.Key -eq 'System') { $eventArgs.SystemKey } else { $eventArgs.Key }
        if ($mods -eq 'Control' -and $key -eq 'L') {
            [void]$view.Address.Focus(); $view.Address.SelectAll()
        } elseif ($mods -eq 'Alt' -and $key -eq 'Up') { & $up }
        elseif ($mods -eq 'Alt' -and $key -eq 'Left') { & $back }
        elseif ($key -eq 'Enter' -and $view.Address.IsKeyboardFocusWithin) { & $navigate $view.Address.Text }
        elseif ($key -eq 'Enter' -and $view.Results.IsKeyboardFocusWithin -and $view.Results.SelectedItem) {
            & $navigate $view.Results.SelectedItem.FullPath
        } else { return }
        $eventArgs.Handled = $true
    }.GetNewClosure())
    $view.Window.Add_ContentRendered({ & $navigate $startPath }.GetNewClosure())
    try {
        if ($view.Window.ShowDialog()) { return $state.Result }
    } finally {
        $timer.Stop()
        if ($state.Pending) { $state.Pending.Token.Cancel(); $state.Pending.Token.Dispose() }
    }
}

function Select-PrismWallpaperFile {
    param([Windows.Window]$Owner, [string]$InitialDirectory)
    Show-PrismPathPicker -Owner $Owner -InitialDirectory $InitialDirectory
}

function Select-PrismDirectory {
    param([Windows.Window]$Owner, [string]$InitialDirectory)
    Show-PrismPathPicker -Owner $Owner -InitialDirectory $InitialDirectory -Directory
}
