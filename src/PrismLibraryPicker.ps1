function New-PrismLibraryPickerView {
    param([Windows.Window]$Owner)

    $markup = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Wallpaper Engine 壁纸库" Width="824" Height="566" MinWidth="620" MinHeight="435"
        WindowStartupLocation="CenterOwner" Background="#141A1C" Foreground="#F0F4F2"
        FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" UseLayoutRounding="True">
    <Window.Resources>
        <Style TargetType="ListBoxItem">
            <Setter Property="Foreground" Value="#ECF6F0"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template">
                <Setter.Value><ControlTemplate TargetType="ListBoxItem">
                    <Border x:Name="ItemSurface" Background="Transparent" Padding="{TemplateBinding Padding}" CornerRadius="4">
                        <ContentPresenter/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ItemSurface" Property="Background" Value="#26332F"/></Trigger>
                        <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemSurface" Property="Background" Value="#31493E"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate></Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Grid Margin="22,18,22,15">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/><RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="ChooseFolder" Content="指定目录…" Margin="0,0,6,0"/>
                <Button x:Name="Refresh" Content="刷新"/>
            </StackPanel>
            <TextBlock Text="Wallpaper Engine 壁纸库" TextTrimming="CharacterEllipsis" FontSize="21" FontWeight="SemiBold" VerticalAlignment="Center"/>
        </DockPanel>
        <DockPanel Grid.Row="1" Margin="0,6,0,0">
            <Button x:Name="AutoFind" Content="恢复自动查找" DockPanel.Dock="Right" Visibility="Collapsed" Padding="8,1" MinHeight="24"/>
            <TextBlock x:Name="Location" Text="自动查找本机 Steam 库" TextTrimming="CharacterEllipsis"
                       VerticalAlignment="Center" Foreground="#AEC1BA" FontSize="12"/>
        </DockPanel>
        <DockPanel Grid.Row="2" Margin="0,12,0,12">
            <TextBlock DockPanel.Dock="Left" Text="标题或创意工坊 ID" VerticalAlignment="Center" Margin="0,0,9,0"/>
            <TextBox x:Name="Search" AutomationProperties.Name="按标题或创意工坊 ID 搜索"
                     ToolTip="按标题或创意工坊 ID 搜索" Background="#202A29" BorderBrush="#4E625C"
                     Foreground="#F2F7F4" CaretBrush="#B7F1D2" Padding="9,5" VerticalContentAlignment="Center"/>
        </DockPanel>
        <Grid Grid.Row="3" x:Name="ResultGrid">
            <Grid.ColumnDefinitions><ColumnDefinition Width="1.2*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Grid>
                <ListBox x:Name="Results" Padding="3" Background="#192220" BorderThickness="1" BorderBrush="#364640"
                         ScrollViewer.HorizontalScrollBarVisibility="Disabled" ScrollViewer.CanContentScroll="True"
                         VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling"
                         AutomationProperties.Name="壁纸项目">
                    <ListBox.ItemTemplate><DataTemplate>
                        <StackPanel>
                            <TextBlock Text="{Binding Title}" TextTrimming="CharacterEllipsis"/>
                            <TextBlock Text="{Binding Subtitle}" TextTrimming="CharacterEllipsis" Foreground="#ADC2B7" FontSize="12" Margin="0,2,0,0"/>
                        </StackPanel>
                    </DataTemplate></ListBox.ItemTemplate>
                </ListBox>
                <TextBlock x:Name="EmptyText" Margin="16" VerticalAlignment="Center" HorizontalAlignment="Center" TextWrapping="Wrap" TextAlignment="Center" IsHitTestVisible="False" Foreground="#B3C6BB"/>
            </Grid>
            <Grid Grid.Column="2" x:Name="PreviewPane">
                <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <Border Background="#202A29" BorderBrush="#364640" BorderThickness="1" CornerRadius="5" Padding="3">
                    <Grid ClipToBounds="True">
                        <Image x:Name="Preview" Stretch="Uniform" AutomationProperties.Name="所选壁纸封面"/>
                        <TextBlock x:Name="PreviewHint" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="#B1C4B9" Text="预览图"/>
                    </Grid>
                </Border>
                <TextBlock x:Name="SelectedTitle" Grid.Row="1" Margin="0,9,0,0" FontSize="15" FontWeight="SemiBold" TextWrapping="Wrap" MaxHeight="46" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="SelectedDetail" Grid.Row="2" Margin="0,2,0,0" TextWrapping="Wrap" Foreground="#ADC2B7" FontSize="12"/>
            </Grid>
        </Grid>
        <DockPanel Grid.Row="4" Margin="0,14,0,0">
            <StackPanel Orientation="Horizontal" DockPanel.Dock="Right">
                <Button x:Name="Cancel" Content="取消" IsCancel="True" Margin="8,0,6,0"/>
                <Button x:Name="Confirm" Content="使用此壁纸" Background="#A8E8C9" Foreground="#12291E"
                        BorderBrush="#A8E8C9" FontWeight="SemiBold" IsEnabled="False" IsDefault="True"/>
            </StackPanel>
            <TextBlock x:Name="Status" TextWrapping="Wrap" VerticalAlignment="Center" Foreground="#B4C8BC" FontSize="12"/>
        </DockPanel>
    </Grid>
</Window>
'@
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    if ($Owner) {
        $window.Owner = $Owner
        $window.Resources.MergedDictionaries.Add($Owner.Resources)
        if (Get-Command Initialize-PrismDockDialog -CommandType Function -ErrorAction SilentlyContinue) {
            Initialize-PrismDockDialog -Window $window -Owner $Owner
        }
    }
    $columns = $window.FindName('ResultGrid').ColumnDefinitions
    $preview = $window.FindName('PreviewPane')
    $previewGap = $columns[1].Width
    $previewWidth = $columns[2].Width
    $window.add_SizeChanged({
        param($sender, $eventArgs)
        if (-not $eventArgs.WidthChanged) { return }
        if ($eventArgs.NewSize.Width -lt 540) {
            $preview.Visibility = 'Collapsed'
            $columns[1].Width = 0
            $columns[2].Width = 0
        } else {
            $preview.Visibility = 'Visible'
            $columns[1].Width = $previewGap
            $columns[2].Width = $previewWidth
        }
    }.GetNewClosure())
    $view = [ordered]@{ Window = $window }
    foreach ($name in 'ChooseFolder','Refresh','AutoFind','Location','Search','Results','EmptyText',
        'Preview','PreviewHint','SelectedTitle','SelectedDetail','Cancel','Confirm','Status') {
        $view[$name] = $window.FindName($name)
    }
    return [pscustomobject]$view
}

function Select-PrismLibraryWallpaper {
    param(
        [Windows.Window]$Owner,
        [Parameter(Mandatory)][scriptblock]$LoadItems,
        [string]$InitialRoot
    )

    $view = New-PrismLibraryPickerView -Owner $Owner
    $state = [pscustomobject]@{
        Root = $InitialRoot
        Rows = @()
        Selection = $null
        Loading = $false
        Filtering = $false
    }
    $types = @{ video = '视频'; scene = '场景'; web = '网页'; application = '应用程序' }
    $origins = @{ workshop = '创意工坊'; local = '本地项目'; builtin = '内置壁纸' }

    $showSelection = {
        if ($state.Filtering) { return }
        $row = $view.Results.SelectedItem
        $view.Preview.Source = $null
        $view.PreviewHint.Visibility = 'Visible'
        $view.PreviewHint.Text = '预览图'
        $view.SelectedTitle.Text = ''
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
        if ($state.Loading) { return }
        $state.Filtering = $true
        try {
            $query = $view.Search.Text.Trim()
            $previous = $view.Results.SelectedItem
            $visibleRows = if ($query) {
                @($state.Rows | Where-Object { $_.SearchText.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
            } else { $state.Rows }
            $visibleRows = @($visibleRows | Where-Object { $null -ne $_ })
            $view.Results.ItemsSource = $visibleRows
            if ($previous -and $view.Results.Items.Contains($previous)) {
                $view.Results.SelectedItem = $previous
            } elseif ($visibleRows.Count) {
                $view.Results.SelectedIndex = 0
            }
            if ($visibleRows.Count) {
                $view.EmptyText.Text = ''
                $view.Status.Text = if ($query) { '显示 {0} / {1} 项' -f $visibleRows.Count,$state.Rows.Count } else { '共 {0} 项' -f $state.Rows.Count }
            } elseif ($query -and $state.Rows.Count) {
                $view.EmptyText.Text = '没有匹配的壁纸'
                $view.Status.Text = '请尝试其他标题或创意工坊 ID。'
            } else {
                $view.EmptyText.Text = '没有找到已安装的壁纸'
                $view.Status.Text = '可点击「指定目录」，选择 Steam 库中的 steamapps\workshop\content\431960 文件夹。'
            }
        } finally {
            $state.Filtering = $false
        }
        & $showSelection
    }.GetNewClosure()

    $reload = {
        if ($state.Loading) { return }
        $state.Loading = $true
        $scanError = ''
        $view.Window.Cursor = [Windows.Input.Cursors]::Wait
        $view.Location.Text = if ($state.Root) { $state.Root } else { '自动查找本机 Steam 库' }
        $view.Location.ToolTip = $view.Location.Text
        $view.AutoFind.Visibility = if ($state.Root) { 'Visible' } else { 'Collapsed' }
        $view.Status.Text = '正在读取本机壁纸项目…'
        try {
            $view.Window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::Render)
            $items = @(& $LoadItems $state.Root)
            $rows = foreach ($entry in $items) {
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
            $state.Rows = @($rows | Sort-Object SourceRank,Title)
        } catch {
            $state.Rows = @()
            $scanError = '读取壁纸库失败。' + $_.Exception.Message
        } finally {
            $view.Window.Cursor = $null
            $state.Loading = $false
        }
        & $filterRows
        if ($scanError) { $view.Status.Text = $scanError }
    }.GetNewClosure()

    $accept = {
        $row = $view.Results.SelectedItem
        if ($row -and $row.Selectable) {
            $state.Selection = $row.Item
            $view.Window.DialogResult = $true
        }
    }.GetNewClosure()
    $view.Search.Add_TextChanged($filterRows)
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
    $view.ChooseFolder.Add_Click({
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $folder = New-Object System.Windows.Forms.FolderBrowserDialog
            try {
                $folder.ShowNewFolderButton = $false
                $folder.Description = '选择 Wallpaper Engine 的创意工坊文件夹 steamapps\workshop\content\431960'
                if ($state.Root -and [IO.Directory]::Exists($state.Root)) { $folder.SelectedPath = $state.Root }
                if ($folder.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
                    $state.Root = $folder.SelectedPath
                    & $reload
                }
            } finally { $folder.Dispose() }
        } catch { $view.Status.Text = $_.Exception.Message }
    }.GetNewClosure())
    $view.Window.Add_ContentRendered({
        & $reload
        [void]$view.Search.Focus()
    }.GetNewClosure())
    if ($view.Window.ShowDialog() -and $state.Selection) {
        return [pscustomobject]@{ Item = $state.Selection; Root = $state.Root }
    }
}
