. (Join-Path $PSScriptRoot 'PrismPathPicker.ps1')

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

. (Join-Path $PSScriptRoot 'PrismPanelGlass.ps1')

function New-PrismPanel {
    param($Presets = (Get-PrismPresets))

    $markup = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Codex Wallpaper Prism" Width="418" Height="530" MinWidth="290" MinHeight="300"
        WindowStartupLocation="CenterScreen" Background="{DynamicResource PanelPopup}" Foreground="{DynamicResource PanelInk}"
        FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="13" UseLayoutRounding="True"
        TextOptions.TextFormattingMode="Display">
    <Window.Resources>
        <Style x:Key="SectionHeading" TargetType="TextBlock">
            <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>
        <Style x:Key="Divider" TargetType="Border">
            <Setter Property="Height" Value="1"/><Setter Property="Background" Value="{DynamicResource PanelEdge}"/>
        </Style>
        <Style x:Key="LabelIcon" TargetType="Path">
            <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"/>
            <Setter Property="StrokeThickness" Value="1.35"/><Setter Property="StrokeLineJoin" Value="Round"/>
            <Setter Property="StrokeStartLineCap" Value="Round"/><Setter Property="StrokeEndLineCap" Value="Round"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>
    </Window.Resources>
    <DockPanel>
        <StackPanel DockPanel.Dock="Top" Margin="20,18,20,0">
            <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <Border Width="38" Height="38" VerticalAlignment="Top" CornerRadius="11"
                        Background="{DynamicResource PanelSoftAccent}" BorderBrush="{DynamicResource PanelEdge}" BorderThickness="1">
                    <Path HorizontalAlignment="Center" VerticalAlignment="Center" Stroke="{DynamicResource PanelAccent}"
                          StrokeThickness="1.45" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                          Data="M1,6 L10,1 19,6 10,11 Z M1,10 L10,15 19,10 M1,14 L10,19 19,14"/>
                </Border>
                <StackPanel Grid.Column="1" Margin="11,0,6,0">
                    <TextBlock Text="壁纸与玻璃" FontSize="20" FontWeight="SemiBold" LineHeight="24" LineStackingStrategy="BlockLineHeight"/>
                    <TextBlock x:Name="Status" Text="正在连接 Codex…" Margin="0,3,0,0" FontSize="12"
                               Foreground="{DynamicResource PanelMuted}" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"
                               MaxHeight="38" ToolTip="{Binding Text,RelativeSource={RelativeSource Self}}"/>
                </StackPanel>
                <Button x:Name="CloseSettings" Grid.Column="2" Style="{DynamicResource PanelQuietButton}"
                        HorizontalAlignment="Right" VerticalAlignment="Top" Width="30" Height="30" MinHeight="0" Padding="0"
                        ToolTip="收起设置，继续播放壁纸" AutomationProperties.Name="收起壁纸设置">
                    <Path Style="{StaticResource LabelIcon}" Data="M1,1 L10,10 M10,1 L1,10"/>
                </Button>
            </Grid>
            <Border Style="{StaticResource Divider}" Margin="0,16,0,0"/>
        </StackPanel>
        <StackPanel DockPanel.Dock="Bottom" Margin="20,0,20,12">
            <Border Style="{StaticResource Divider}" Margin="0,0,0,9"/>
            <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <Grid HorizontalAlignment="Left">
                    <Button x:Name="Start" Style="{DynamicResource PanelPlaybackButton}" AutomationProperties.Name="启用壁纸"
                            ToolTip="恢复壁纸和玻璃外观" IsEnabled="False">
                        <StackPanel Orientation="Horizontal"><Path Style="{StaticResource LabelIcon}" Data="M2,1 L10,6 2,11 Z"/>
                            <TextBlock Text="启用壁纸" Margin="6,0,0,0"/></StackPanel>
                    </Button>
                    <Button x:Name="Stop" Style="{DynamicResource PanelPlaybackButton}" AutomationProperties.Name="暂停壁纸"
                            ToolTip="暂停壁纸并恢复 Codex 外观">
                        <StackPanel Orientation="Horizontal"><Path Style="{StaticResource LabelIcon}" StrokeThickness="2" Data="M2,2 V10 M7,2 V10"/>
                            <TextBlock Text="暂停壁纸" Margin="6,0,0,0"/></StackPanel>
                    </Button>
                </Grid>
                <Button x:Name="Quit" Grid.Column="1" Style="{DynamicResource PanelQuietButton}" Content="退出后台"
                        ToolTip="结束本次壁纸播放。下次登录仍按自动启动设置执行。"/>
            </Grid>
        </StackPanel>
        <ScrollViewer x:Name="SettingsScroll" Style="{DynamicResource PanelScroll}" HorizontalScrollBarVisibility="Disabled" VerticalScrollBarVisibility="Auto"
                      Focusable="False" PanningMode="VerticalOnly">
            <StackPanel Margin="20,16,20,12">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/></Grid.ColumnDefinitions>
                    <TextBlock Text="壁纸来源" Style="{StaticResource SectionHeading}"/>
                    <TextBlock x:Name="SourceLabel" Grid.Column="1" Text="内置极光" Margin="12,0,0,0"
                               HorizontalAlignment="Right" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"
                               FontSize="12" Foreground="{DynamicResource PanelMuted}" AutomationProperties.Name="当前壁纸来源"/>
                </Grid>
                <Button x:Name="Library" Style="{DynamicResource PanelButton}" Margin="0,9,0,0" MinHeight="42"
                        HorizontalContentAlignment="Stretch" Padding="12,6"
                        Background="{DynamicResource PanelSoftAccent}" BorderBrush="{DynamicResource PanelEdge}"
                        Foreground="{DynamicResource PanelInk}" AutomationProperties.Name="Wallpaper Engine 壁纸库">
                    <Grid>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <Path Style="{StaticResource LabelIcon}" Stroke="{DynamicResource PanelAccent}" Data="M1,3 H12 Q13,3 13,4 V12 Q13,13 12,13 H1 Z M4,0 H15 Q16,0 16,1 V10 M2,10 L5.2,7 7.6,9 9.2,7.5 12,10"/>
                        <TextBlock Grid.Column="1" Text="Wallpaper Engine 壁纸库" VerticalAlignment="Center" Margin="9,0,4,0"
                                   FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                        <Path Grid.Column="2" Style="{StaticResource LabelIcon}" Data="M1,1 L5,5 1,9"/>
                    </Grid>
                </Button>
                <Grid Margin="0,5,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="5"/><ColumnDefinition/><ColumnDefinition Width="5"/><ColumnDefinition/></Grid.ColumnDefinitions>
                    <Button x:Name="CurrentWallpaper" Style="{DynamicResource PanelButton}" Content="当前壁纸" Padding="2,4"
                            ToolTip="使用 Wallpaper Engine 当前的壁纸，优先读取第一台显示器。"/>
                    <Button x:Name="Browse" Grid.Column="2" Style="{DynamicResource PanelButton}" Content="本地文件…" Padding="2,4"/>
                    <Button x:Name="BuiltIn" Grid.Column="4" Style="{DynamicResource PanelButton}" Content="内置极光" Padding="2,4"/>
                </Grid>
                <Border Style="{StaticResource Divider}" Margin="0,17,0,15"/>
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="1.3*" MaxWidth="178"/></Grid.ColumnDefinitions>
                    <TextBlock Text="玻璃预设" Style="{StaticResource SectionHeading}"/>
                    <Grid Grid.Column="1">
                        <ComboBox x:Name="Preset" Style="{DynamicResource PanelPreset}" Height="32"
                                  SelectedValuePath="Id" TextSearch.TextPath="Label" AutomationProperties.Name="玻璃预设">
                            <ComboBox.ItemTemplate><DataTemplate>
                                <DockPanel>
                                    <Viewbox Width="19" Height="19" Margin="0,0,8,0" VerticalAlignment="Center">
                                        <Border Width="19" Height="19" CornerRadius="5" BorderThickness="1"
                                                BorderBrush="{Binding Foreground,RelativeSource={RelativeSource AncestorType=ComboBoxItem}}">
                                            <Path x:Name="Cut" Width="12" Height="12" Stretch="Uniform" Data="M2,9 L9,2 M5,10 L10,5"
                                                  Stroke="{Binding Foreground,RelativeSource={RelativeSource AncestorType=ComboBoxItem}}"
                                                  StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                        </Border>
                                    </Viewbox>
                                    <TextBlock Text="{Binding Label}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                </DockPanel>
                                <DataTemplate.Triggers>
                                    <DataTrigger Binding="{Binding Id}" Value="Crisp"><Setter TargetName="Cut" Property="Data" Value="M2,9 L9,2"/></DataTrigger>
                                    <DataTrigger Binding="{Binding Id}" Value="Focus"><Setter TargetName="Cut" Property="Data" Value="M1,5 V2 H4 M7,2 H10 V5 M10,7 V10 H7 M4,10 H1 V7"/></DataTrigger>
                                    <DataTrigger Binding="{Binding Material}" Value="frost"><Setter TargetName="Cut" Property="Data" Value="M1,3 H3 M6,2 H8 M4,6 H6 M9,6 H11 M2,9 H4 M7,10 H9"/></DataTrigger>
                                    <DataTrigger Binding="{Binding Material}" Value="prism"><Setter TargetName="Cut" Property="Data" Value="M1,10 L6,1 11,10 Z M6,1 L7,10"/></DataTrigger>
                                    <DataTrigger Binding="{Binding Material}" Value="smoke"><Setter TargetName="Cut" Property="Data" Value="M1,6 Q4,2 7,5 T12,5 M1,9 Q4,5 7,8 T12,8"/></DataTrigger>
                                    <DataTrigger Binding="{Binding Material}" Value="fluted"><Setter TargetName="Cut" Property="Data" Value="M2,1 V10 M5,1 V10 M8,1 V10 M11,1 V10"/></DataTrigger>
                                </DataTemplate.Triggers>
                            </DataTemplate></ComboBox.ItemTemplate>
                        </ComboBox>
                        <TextBlock x:Name="CustomPresetName" Text="自定义" Foreground="{DynamicResource PanelInk}" Margin="12,0,26,0"
                                   VerticalAlignment="Center" IsHitTestVisible="False" TextTrimming="CharacterEllipsis">
                            <TextBlock.Style><Style TargetType="TextBlock">
                                <Setter Property="Visibility" Value="Collapsed"/>
                                <Style.Triggers><DataTrigger Binding="{Binding ElementName=Preset, Path=SelectedIndex}" Value="-1">
                                    <Setter Property="Visibility" Value="Visible"/>
                                </DataTrigger></Style.Triggers>
                            </Style></TextBlock.Style>
                        </TextBlock>
                    </Grid>
                </Grid>
                <TextBlock x:Name="PresetDescription" Margin="0,6,0,12" FontSize="12" Foreground="{DynamicResource PanelMuted}" TextWrapping="Wrap"/>
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <TextBlock Text="壁纸强度"/><TextBlock Grid.Column="1" x:Name="StrengthDisplay" Text="20%" FontWeight="SemiBold" Foreground="{DynamicResource PanelAccent}"/>
                </Grid>
                <Slider x:Name="Strength" Style="{DynamicResource PanelSlider}" Minimum="3" Maximum="42" Value="20" AutomationProperties.Name="壁纸强度"
                        ToolTip="提高强度会使壁纸更明显，Codex 文字也会变淡。"/>
                <Grid Margin="0,5,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <TextBlock Text="背景模糊"/><TextBlock Grid.Column="1" x:Name="BlurDisplay" Text="12" FontWeight="SemiBold" Foreground="{DynamicResource PanelAccent}"/>
                </Grid>
                <Slider x:Name="Blur" Style="{DynamicResource PanelSlider}" Minimum="0" Maximum="32" Value="12" AutomationProperties.Name="壁纸模糊"/>
                <Border Style="{StaticResource Divider}" Margin="0,12,0,8"/>
                <CheckBox x:Name="AutoStart" Style="{DynamicResource PanelSwitch}" Content="打开 Codex 时自动显示壁纸"
                          ToolTip="登录 Windows 后在后台等待 Codex 打开。"/>
            </StackPanel>
        </ScrollViewer>
    </DockPanel>
</Window>
'@
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    $styles = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PrismPanelControls.xaml'))
    $window.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse($styles))
    Set-PrismPanelPalette -Window $window -Appearance Dark -Material classic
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
