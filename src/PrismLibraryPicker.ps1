. (Join-Path $PSScriptRoot 'PrismPathPicker.ps1')
. (Join-Path $PSScriptRoot 'PrismPanelGlass.ps1')

function New-PrismLibraryPickerView {
    param([Windows.Window]$Owner)

    $markup = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PrismLibraryPicker.xaml'))
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    if ($Owner) {
        $window.Owner = $Owner
        $window.Resources.MergedDictionaries.Add($Owner.Resources)
    }
    if (-not $window.TryFindResource('PanelInk')) {
        $controls = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PrismPanelControls.xaml'))
        $window.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($controls))
        $appearance = if ([Windows.SystemParameters]::HighContrast) { 'HighContrast' } else { 'Dark' }
        Set-PrismPanelPalette -Window $window -Appearance $appearance
    }
    $view = [ordered]@{ Window = $window }
    foreach ($name in 'ChooseFolder','Refresh','AutoFind','Location','Search','ClearSearch','Results','EmptyText',
        'Preview','PreviewHint','SelectedTitle','SelectedDetail','Cancel','Confirm','Status') {
        $view[$name] = $window.FindName($name)
    }

    # On narrow, tall hosts keep the selected cover next to its caption below the list.
    $body = $window.FindName('ResultGrid')
    $preview = $window.FindName('PreviewPane')
    $previewLayout = $window.FindName('PreviewLayout')
    $list = $window.FindName('ListPane')
    $caption = $window.FindName('Caption')
    $folderLabel = $window.FindName('FolderLabel')
    $headingIcon = $window.FindName('HeadingIcon')
    $heading = $window.FindName('Heading')
    $body.Add_SizeChanged({
        param($sender,$eventArgs)
        $narrow = $eventArgs.NewSize.Width -lt 485
        $stack = $narrow -and $eventArgs.NewSize.Height -ge 192
        $preview.Visibility = if ($narrow -and -not $stack) { 'Collapsed' } else { 'Visible' }
        $folderLabel.Visibility = if ($narrow) { 'Collapsed' } else { 'Visible' }
        $headingIcon.Visibility = if ($narrow) { 'Collapsed' } else { 'Visible' }
        $heading.Text = if ($narrow) { '壁纸库' } else { 'Wallpaper Engine 壁纸库' }
        if ($narrow) { [Windows.Controls.Grid]::SetColumnSpan($list, 3) }
        else { [Windows.Controls.Grid]::SetColumnSpan($list, 1) }
        if ($stack) {
            [Windows.Controls.Grid]::SetRow($preview, 1)
            [Windows.Controls.Grid]::SetColumn($preview, 0)
            [Windows.Controls.Grid]::SetColumnSpan($preview, 3)
            $body.RowDefinitions[1].Height = 95
            $preview.Margin = [Windows.Thickness]::new(0,7,0,0)
            $previewLayout.ColumnDefinitions[1].Width = [Windows.GridLength]::new(1.3,'Star')
            [Windows.Controls.Grid]::SetRow($caption, 0)
            [Windows.Controls.Grid]::SetColumn($caption, 1)
            $caption.Margin = [Windows.Thickness]::new(10,0,0,0)
        } else {
            [Windows.Controls.Grid]::SetRow($preview, 0)
            [Windows.Controls.Grid]::SetColumn($preview, 2)
            [Windows.Controls.Grid]::SetColumnSpan($preview, 1)
            $body.RowDefinitions[1].Height = 0
            $preview.Margin = [Windows.Thickness]::new(0)
            $previewLayout.ColumnDefinitions[1].Width = 0
            [Windows.Controls.Grid]::SetRow($caption, 1)
            [Windows.Controls.Grid]::SetColumn($caption, 0)
            $caption.Margin = [Windows.Thickness]::new(2,9,2,0)
        }
    }.GetNewClosure())

    if ($Owner -and (Get-Command Initialize-PrismDockDialog -CommandType Function -ErrorAction SilentlyContinue)) {
        Initialize-PrismDockDialog -Window $window -Owner $Owner
    }
    return [pscustomobject]$view
}

function Select-PrismLibraryWallpaper {
    param(
        [Windows.Window]$Owner,
        [string]$InitialRoot,
        [string]$InitialProjectPath
    )

    $view = New-PrismLibraryPickerView -Owner $Owner
    $state = [pscustomobject]@{
        Root = $InitialRoot
        Rows = @()
        Selection = $null
        PreferredProject = $InitialProjectPath
        Scan = $null
        Filtering = $false
    }

    $showSelection = {
        if ($state.Filtering) { return }
        $row = $view.Results.SelectedItem
        $view.Preview.Source = $null
        $view.PreviewHint.Visibility = 'Visible'
        $view.PreviewHint.Text = '选择壁纸以查看封面'
        $view.SelectedTitle.Text = ''
        $view.SelectedTitle.ToolTip = $null
        $view.SelectedDetail.Text = ''
        $view.Confirm.IsEnabled = $false
        if (-not $row) { return }
        $view.SelectedTitle.Text = $row.Title
        $view.SelectedTitle.ToolTip = $row.Title
        $view.SelectedDetail.Text = $row.Detail
        $view.Confirm.IsEnabled = $row.Selectable
        $view.PreviewHint.Text = '没有可用的预览图'
        $poster = $row.Item.PreviewPath
        if ($poster -and [IO.File]::Exists($poster)) {
            $stream = $null
            try {
                $stream = [IO.File]::Open($poster, 'Open', 'Read', 'ReadWrite')
                $bitmap = New-Object Windows.Media.Imaging.BitmapImage
                $bitmap.BeginInit()
                $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                $bitmap.DecodePixelWidth = 480
                $bitmap.StreamSource = $stream
                $bitmap.EndInit()
                $bitmap.Freeze()
                $view.Preview.Source = $bitmap
                $view.PreviewHint.Visibility = 'Collapsed'
            } catch {
                $view.PreviewHint.Text = '此预览图无法读取'
            } finally {
                if ($stream) { $stream.Dispose() }
            }
        }
    }.GetNewClosure()

    $filterRows = {
        if ($state.Scan) { return }
        $state.Filtering = $true
        try {
            $query = $view.Search.Text.Trim()
            $previous = $view.Results.SelectedItem
            $view.ClearSearch.Visibility = if ($view.Search.Text.Length) { 'Visible' } else { 'Collapsed' }
            $visibleRows = if ($query) {
                @($state.Rows | Where-Object { $_.SearchText.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
            } else { $state.Rows }
            $visibleRows = @($visibleRows | Where-Object { $null -ne $_ })
            $view.Results.ItemsSource = $visibleRows
            if ($visibleRows.Count) {
                $preferred = if ($previous) { [string]$previous.Item.ProjectPath } else { $state.PreferredProject }
                $target = if ($preferred) { $visibleRows | Where-Object { $_.Item.ProjectPath -eq $preferred } | Select-Object -First 1 }
                if (-not $target) { $target = $visibleRows | Where-Object Selectable | Select-Object -First 1 }
                if (-not $target) { $target = $visibleRows[0] }
                $view.Results.SelectedItem = $target
                $view.Results.ScrollIntoView($target)
            }
            if ($visibleRows.Count) {
                $view.EmptyText.Text = ''
                $view.Status.Text = if ($query) { '显示 {0} / {1} 项' -f $visibleRows.Count,$state.Rows.Count } else { '共 {0} 项' -f $state.Rows.Count }
            } elseif ($query -and $state.Rows.Count) {
                $view.EmptyText.Text = '没有匹配的壁纸'
                $view.Status.Text = '请尝试其他标题或创意工坊 ID。'
            } else {
                $view.EmptyText.Text = '没有找到已安装的壁纸'
                $view.Status.Text = '点击「指定目录」选择已下载壁纸所在的文件夹。'
            }
        } finally {
            $state.Filtering = $false
        }
        & $showSelection
    }.GetNewClosure()

    $scanRows = {
        param($root)
        $types = @{ video = '视频'; scene = '场景'; web = '网页'; application = '应用程序' }
        $origins = @{ workshop = '创意工坊'; local = '本地项目'; builtin = '内置壁纸' }
        $items = @(Get-PrismLibraryItems -WorkshopRoot $root)
        $rows = foreach ($entry in $items) {
            $script:PrismScanCancellation.ThrowIfCancellationRequested()
            if (-not $entry) { continue }
            $kind = [string]$entry.Type
            $origin = [string]$entry.Source
            $title = [string]$entry.Title
            $workshopId = [string]$entry.WorkshopId
            $kindName = if ($types.ContainsKey($kind)) { $types[$kind] } else { $kind }
            $originName = if ($origins.ContainsKey($origin)) { $origins[$origin] } else { $origin }
            $subtitle = "$kindName · $originName"
            if ($workshopId) { $subtitle += " · $workshopId" }
            $detail = $subtitle
            $selectable = $true
            if ($kind -eq 'application') {
                $selectable = $false
                $subtitle += ' · 不可用'
                $detail += '。暂不支持运行应用程序壁纸。'
            } elseif (-not $entry.FilePath) {
                $selectable = $false
                $subtitle += ' · 文件缺失'
                $detail += '。项目内容文件缺失，请在 Steam 中检查下载状态。'
            }
            [pscustomobject]@{
                Item = $entry
                Title = $title
                Subtitle = $subtitle
                Detail = $detail
                Selectable = $selectable
                SourceRank = if ($origin -eq 'workshop') { 0 } elseif ($origin -eq 'local') { 1 } else { 2 }
                SearchText = "$title $workshopId"
            }
        }
        $rows | Sort-Object SourceRank,Title
    }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(65)
    $timer.Add_Tick({
        $scan = $state.Scan
        if (-not $scan -or -not $scan.Result.IsCompleted) { return }
        $timer.Stop()
        $state.Scan = $null
        $scanError = ''
        try { $state.Rows = @($scan.Result.GetAwaiter().GetResult()) }
        catch { $scanError = '读取壁纸库失败。' + $_.Exception.GetBaseException().Message }
        & $filterRows
        if ($scanError) { $view.Status.Text = $scanError }
    }.GetNewClosure())
    $startScan = Get-Command Start-PrismLibraryWork -CommandType Function -ErrorAction Stop
    $reload = {
        if ($state.Scan) { $state.Scan.Cancel(); $state.Scan = $null }
        $timer.Stop()
        if ($view.Results.SelectedItem) { $state.PreferredProject = $view.Results.SelectedItem.Item.ProjectPath }
        $state.Rows = @()
        $view.Results.ItemsSource = $null
        & $showSelection
        $view.Location.Text = if ($state.Root) { '已指定壁纸目录' } else { '自动查找本机 Steam 库' }
        $view.Location.ToolTip = if ($state.Root) { $state.Root } else { $view.Location.Text }
        $view.AutoFind.Visibility = if ($state.Root) { 'Visible' } else { 'Collapsed' }
        $view.EmptyText.Text = '正在扫描壁纸库…'
        $view.Status.Text = '正在读取本机壁纸项目…'
        try {
            $state.Scan = & $startScan -Work $scanRows -Argument $state.Root
            $timer.Start()
        } catch {
            & $filterRows
            $view.Status.Text = '读取壁纸库失败。' + $_.Exception.GetBaseException().Message
        }
    }.GetNewClosure()

    $accept = {
        $row = $view.Results.SelectedItem
        if (-not $state.Scan -and $row -and $row.Selectable) {
            $state.Selection = $row.Item
            $view.Window.DialogResult = $true
        }
    }.GetNewClosure()
    $view.Search.Add_TextChanged($filterRows)
    $view.ClearSearch.Add_Click({ $view.Search.Clear(); [void]$view.Search.Focus() }.GetNewClosure())
    $view.Results.Add_SelectionChanged($showSelection)
    $view.Confirm.Add_Click($accept)
    $view.Results.Add_MouseDoubleClick({
        param($sender, $eventArgs)
        $source = $eventArgs.OriginalSource -as [Windows.DependencyObject]
        if ($source -and [Windows.Controls.ItemsControl]::ContainerFromElement($sender,$source)) {
            & $accept
        }
    }.GetNewClosure())
    $view.Refresh.Add_Click($reload)
    $view.AutoFind.Add_Click({ $state.Root = ''; & $reload }.GetNewClosure())
    $directoryPicker = Get-Command Select-PrismDirectory -CommandType Function -ErrorAction Stop
    $view.ChooseFolder.Add_Click({
        try {
            $chosen = & $directoryPicker -Owner $view.Window -InitialDirectory $state.Root
            if ($chosen) { $state.Root = $chosen; & $reload }
        } catch { $view.Status.Text = $_.Exception.Message }
    }.GetNewClosure())
    $view.Window.Add_ContentRendered({
        & $reload
        [void]$view.Search.Focus()
    }.GetNewClosure())
    try {
        if ($view.Window.ShowDialog() -and $state.Selection) {
            return [pscustomobject]@{ Item = $state.Selection; Root = $state.Root }
        }
    } finally {
        $timer.Stop()
        if ($state.Scan) { $state.Scan.Cancel(); $state.Scan = $null }
    }
}
