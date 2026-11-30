function Select-PrismWallpaperFile {
    param([System.Windows.Window]$Owner)

    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Title = '选择壁纸'
    $dialog.Filter = '支持的图片和视频|*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff;*.mp4;*.m4v;*.wmv;*.mov;*.webm|图片|*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff|视频|*.mp4;*.m4v;*.wmv;*.mov;*.webm'
    $dialog.CheckFileExists = $true
    $dialog.Multiselect = $false
    $accepted = if ($Owner) { $dialog.ShowDialog($Owner) } else { $dialog.ShowDialog() }
    if ($accepted) { return $dialog.FileName }
}

function Set-PrismPanelCustomMaterial {
    param(
        [Parameter(Mandatory)]$Panel,
        [Parameter(Mandatory)][ValidateSet('classic','frost','prism','smoke','fluted')][string]$Material
    )
    if ($Material -eq 'classic') {
        $label = '经典玻璃'
        $hint = '沿用经典玻璃的斜向反光与细边高光。'
    } else {
        $materialPreset = $Panel.Preset.Items | Where-Object { $_.Material -eq $Material } | Select-Object -First 1
        $label = $materialPreset.Label
        $hint = $materialPreset.Description
    }
    $Panel.CustomPresetName.Text = "自定义 · $label"
    $Panel.PresetDescription.Text = $hint
    [Windows.Automation.AutomationProperties]::SetItemStatus($Panel.Preset, $Panel.CustomPresetName.Text)
    [Windows.Automation.AutomationProperties]::SetHelpText($Panel.Preset, $hint)
}

function New-PrismPanel {
    param($Presets = (Get-PrismPresets))

    $markup = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Codex Wallpaper Prism" Width="418" Height="640" MinWidth="360" MinHeight="360"
        WindowStartupLocation="CenterScreen" Background="#141A1C" Foreground="#F0F4F2"
        FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" UseLayoutRounding="True">
    <Window.Resources>
        <SolidColorBrush x:Key="Muted" Color="#B0C1BC"/>
        <Style TargetType="Button">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Foreground" Value="#F0F4F2"/>
            <Setter Property="Background" Value="#293534"/>
            <Setter Property="BorderBrush" Value="#455450"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="13,7"/>
            <Setter Property="MinHeight" Value="34"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Shell" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Shell" Property="BorderBrush" Value="#ABF2CC"/></Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Shell" Property="BorderBrush" Value="White"/></Trigger>
                            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Shell" Property="Opacity" Value="0.78"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Shell" Property="Opacity" Value="0.48"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="Slider"><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="IsSnapToTickEnabled" Value="True"/><Setter Property="TickFrequency" Value="1"/></Style>
        <Style x:Key="Divider" TargetType="Border"><Setter Property="Height" Value="1"/><Setter Property="Background" Value="#33403E"/><Setter Property="Margin" Value="0,17,0,17"/></Style>
    </Window.Resources>
    <DockPanel>
        <Grid DockPanel.Dock="Top" Margin="20,17,20,0">
            <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel Margin="0,0,8,0">
                <TextBlock Text="壁纸设置" FontSize="22" FontWeight="SemiBold"/>
                <TextBlock x:Name="Status" Text="已暂停" Margin="0,3,0,0" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
            </StackPanel>
            <Button x:Name="CloseSettings" Content="×" Grid.Column="1" Width="32" Height="32" MinHeight="0" Padding="0" FontSize="20"
                    VerticalAlignment="Top" ToolTip="收起设置，继续播放壁纸" AutomationProperties.Name="收起壁纸设置"/>
        </Grid>
        <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
        <StackPanel Margin="20,0,20,18">
            <Border Style="{StaticResource Divider}"/>
            <TextBlock Text="壁纸来源" FontSize="15" FontWeight="SemiBold"/>
            <TextBlock x:Name="SourceLabel" Text="内置极光" TextTrimming="CharacterEllipsis" Margin="0,5,0,9" Foreground="{StaticResource Muted}"/>
            <WrapPanel>
                <Button x:Name="Library" Content="Wallpaper Engine 壁纸库" Margin="0,0,8,6" Background="#28453D" BorderBrush="#60977F"/>
                <Button x:Name="CurrentWallpaper" Content="使用当前壁纸" ToolTip="读取 Wallpaper Engine 保存的当前壁纸，首选 Monitor0。" Margin="0,0,0,6"/>
            </WrapPanel>
            <WrapPanel><Button x:Name="Browse" Content="选择本地文件…" Margin="0,0,8,0"/><Button x:Name="BuiltIn" Content="内置极光"/></WrapPanel>
            <Border Style="{StaticResource Divider}"/>
            <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="164"/></Grid.ColumnDefinitions>
                <TextBlock Text="玻璃预设" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
                <Grid Grid.Column="1">
                    <ComboBox x:Name="Preset" Height="30" Padding="7,2" VerticalContentAlignment="Center" Foreground="#142421"
                              DisplayMemberPath="Label" SelectedValuePath="Id" TextSearch.TextPath="Label" AutomationProperties.Name="玻璃预设"/>
                    <TextBlock x:Name="CustomPresetName" Text="自定义" Margin="10,0,25,0" Foreground="#142421"
                               VerticalAlignment="Center" IsHitTestVisible="False" TextTrimming="CharacterEllipsis">
                        <TextBlock.Style>
                            <Style TargetType="TextBlock">
                                <Setter Property="Visibility" Value="Collapsed"/>
                                <Style.Triggers>
                                    <DataTrigger Binding="{Binding ElementName=Preset, Path=SelectedIndex}" Value="-1">
                                        <Setter Property="Visibility" Value="Visible"/>
                                    </DataTrigger>
                                </Style.Triggers>
                            </Style>
                        </TextBlock.Style>
                    </TextBlock>
                </Grid>
            </Grid>
            <TextBlock x:Name="PresetDescription" Margin="0,6,0,0" FontSize="13" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
            <Grid Margin="0,8,0,0">
                <Grid.ColumnDefinitions><ColumnDefinition Width="86"/><ColumnDefinition/><ColumnDefinition Width="46"/></Grid.ColumnDefinitions>
                <Grid.RowDefinitions><RowDefinition Height="32"/><RowDefinition Height="32"/></Grid.RowDefinitions>
                <TextBlock Text="壁纸强度" VerticalAlignment="Center"/>
                <Slider x:Name="Strength" Grid.Column="1" Minimum="3" Maximum="42" Value="20" AutomationProperties.Name="壁纸强度"/>
                <TextBlock x:Name="StrengthDisplay" Grid.Column="2" Text="20%" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                <TextBlock Grid.Row="1" Text="壁纸模糊" VerticalAlignment="Center"/>
                <Slider x:Name="Blur" Grid.Row="1" Grid.Column="1" Minimum="0" Maximum="32" Value="12" AutomationProperties.Name="壁纸模糊"/>
                <TextBlock x:Name="BlurDisplay" Grid.Row="1" Grid.Column="2" Text="12" HorizontalAlignment="Right" VerticalAlignment="Center"/>
            </Grid>
            <TextBlock Text="强度越高，壁纸越明显，Codex 里的文字也会变淡。" Margin="0,8,0,0" FontSize="12" TextWrapping="Wrap" Foreground="{StaticResource Muted}"/>
            <Border Style="{StaticResource Divider}"/>
            <WrapPanel>
                <Button x:Name="Start" Content="启用壁纸" Background="#A8E8C9" Foreground="#12291E" BorderBrush="#A8E8C9" FontWeight="SemiBold" Margin="0,0,8,0"/>
                <Button x:Name="Stop" Content="暂停并恢复外观"/>
            </WrapPanel>
            <CheckBox x:Name="AutoStart" Margin="0,17,0,0" Padding="4,0,0,0" VerticalContentAlignment="Center"
                      Foreground="#F0F4F2" Content="打开 Codex 时自动显示壁纸"
                      ToolTip="登录 Windows 后在后台等待 Codex 打开。"/>
            <Button x:Name="Quit" Content="退出后台" HorizontalAlignment="Left" Margin="0,13,0,0"
                    ToolTip="结束本次壁纸播放。下次登录仍按自动启动设置执行。"/>
        </StackPanel>
        </ScrollViewer>
    </DockPanel>
</Window>
'@
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    $panel = [ordered]@{ Window = $window }
    foreach ($name in 'Start','Stop','BuiltIn','Browse','Library','CurrentWallpaper','Preset','CustomPresetName','PresetDescription','Strength','Blur','SourceLabel','Status','CloseSettings','AutoStart','Quit') {
        $panel[$name] = $window.FindName($name)
    }
    foreach ($preset in $Presets.Values) {
        [void]$panel.Preset.Items.Add($preset)
    }
    $presetDescription = $panel.PresetDescription
    $panel.Preset.Add_SelectionChanged({
        param($sender, $eventArgs)
        $item = $sender.SelectedItem
        if ($null -eq $item) { return }
        $presetDescription.Text = $item.Description
        [Windows.Automation.AutomationProperties]::SetItemStatus($sender, $item.Label)
        [Windows.Automation.AutomationProperties]::SetHelpText($sender, $item.Description)
    }.GetNewClosure())
    $panel.Preset.SelectedValue = 'Crystal'

    $strengthDisplay = $window.FindName('StrengthDisplay')
    $blurDisplay = $window.FindName('BlurDisplay')
    $panel.Strength.Add_ValueChanged({
        param($sender, $eventArgs)
        $strengthDisplay.Text = ('{0:0}%' -f $eventArgs.NewValue)
    }.GetNewClosure())
    $panel.Blur.Add_ValueChanged({
        param($sender, $eventArgs)
        $blurDisplay.Text = ('{0:0}' -f $eventArgs.NewValue)
    }.GetNewClosure())
    return [pscustomobject]$panel
}
