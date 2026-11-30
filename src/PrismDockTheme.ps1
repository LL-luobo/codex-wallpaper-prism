function New-PrismDockChip {
    if (-not ('CodexPrism.TitlebarAppearance' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace CodexPrism {
    public static class TitlebarAppearance {
        [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] private struct Point { public int X, Y; }

        // Inspect only the visible title strip immediately beside Prism's own control.
        // Wallpaper and independent Codex color themes can differ from the OS preference.
        public static string Read(IntPtr host, IntPtr chip) {
            if (host == IntPtr.Zero || chip == IntPtr.Zero) return null;
            IntPtr previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                Rect rect;
                if (GetWindowRect(chip, out rect)) {
                    int y = (rect.Top + rect.Bottom) / 2;
                    int gap = Math.Max(3, (int)(4 * GetDpiForWindow(host) / 96));
                    int light = 0, dark = 0;
                    IntPtr dc = GetDC(IntPtr.Zero);
                    if (dc != IntPtr.Zero) {
                        try {
                            for (int i = 1; i <= 3; i++) {
                                Point p = new Point { X = rect.Left - i * gap, Y = y };
                                IntPtr under = WindowFromPoint(p);
                                if (under != host && GetAncestor(under, 2) != host) continue;
                                uint color = GetPixel(dc, p.X, p.Y);
                                if (color == 0xffffffff) continue;
                                if (IsLight(color)) light++; else dark++;
                            }
                        } finally { ReleaseDC(IntPtr.Zero, dc); }
                    }
                    if (light >= 2) return "Light";
                    if (dark >= 2) return "Dark";
                }
                uint caption;
                if (DwmGetWindowAttribute(host, 35, out caption, 4) == 0 && caption <= 0xffffff)
                    return IsLight(caption) ? "Light" : "Dark";
                uint immersive;
                if (DwmGetWindowAttribute(host, 20, out immersive, 4) == 0 && immersive != 0)
                    return "Dark";
                return null;
            } finally {
                if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous);
            }
        }
        private static bool IsLight(uint colorRef) {
            // COLORREF stores RGB in the low, middle and high bytes respectively.
            return (colorRef & 255) * 213 + ((colorRef >> 8) & 255) * 715 + ((colorRef >> 16) & 255) * 72 >= 145000;
        }
        [DllImport("user32")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
        [DllImport("user32")] private static extern IntPtr WindowFromPoint(Point point);
        [DllImport("user32")] private static extern IntPtr GetAncestor(IntPtr window, uint flags);
        [DllImport("user32")] private static extern bool GetWindowRect(IntPtr window, out Rect rect);
        [DllImport("user32")] private static extern uint GetDpiForWindow(IntPtr window);
        [DllImport("user32")] private static extern IntPtr GetDC(IntPtr window);
        [DllImport("user32")] private static extern int ReleaseDC(IntPtr window, IntPtr dc);
        [DllImport("gdi32")] private static extern uint GetPixel(IntPtr dc, int x, int y);
        [DllImport("dwmapi")] private static extern int DwmGetWindowAttribute(IntPtr window, int id, out uint value, int size);
    }
}
'@
    }
    $chip = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Prism 壁纸入口" WindowStyle="None" AllowsTransparency="True"
        ShowActivated="False" ShowInTaskbar="False" Focusable="False" Background="Transparent"
        ResizeMode="NoResize" WindowStartupLocation="Manual" Left="-32000" Top="-32000"
        Width="54" Height="22" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
    <Button x:Name="PrismEntry" ToolTip="打开或收起壁纸设置" AutomationProperties.Name="壁纸设置"
            Cursor="Hand" Focusable="False" Foreground="{DynamicResource Ink}"
            FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="11">
        <Button.Template>
            <ControlTemplate TargetType="Button">
                <Border x:Name="Surface" CornerRadius="5" BorderThickness="1"
                        BorderBrush="{DynamicResource Edge}" Background="{DynamicResource Surface}">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <ControlTemplate.Triggers>
                    <Trigger Property="Tag" Value="Open">
                        <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Selected}"/>
                        <Setter TargetName="Surface" Property="BorderBrush" Value="{DynamicResource SelectedEdge}"/>
                    </Trigger>
                    <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Hover}"/>
                        <Setter TargetName="Surface" Property="BorderBrush" Value="{DynamicResource SelectedEdge}"/>
                    </Trigger>
                    <Trigger Property="IsPressed" Value="True">
                        <Setter TargetName="Surface" Property="Background" Value="{DynamicResource Selected}"/>
                        <Setter TargetName="Surface" Property="BorderBrush" Value="{DynamicResource SelectedEdge}"/>
                    </Trigger>
                </ControlTemplate.Triggers>
            </ControlTemplate>
        </Button.Template>
        <StackPanel Orientation="Horizontal" IsHitTestVisible="False">
            <Path Width="12" Height="12" VerticalAlignment="Center" Stretch="Uniform"
                  Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"
                  StrokeThickness="1.15" StrokeLineJoin="Round" StrokeEndLineCap="Round" StrokeStartLineCap="Round"
                  Data="M2.2,1.5 H11.8 Q13,1.5 13,2.8 V11.2 Q13,12.5 11.8,12.5 H2.2 Q1,12.5 1,11.2 V2.8 Q1,1.5 2.2,1.5 Z M1.4,9.7 L5,6.2 7.3,8.5 9.3,6.5 12.6,9.6 M9.6,4.3 H9.9"/>
            <TextBlock Margin="3,0,0,0" VerticalAlignment="Center" Text="壁纸"/>
        </StackPanel>
    </Button>
</Window>
'@)
    $chip.Tag = [pscustomobject]@{ Target = [IntPtr]::Zero; NextCheck = [datetime]::MinValue; Appearance = ''; Palette = '' }
    return $chip
}

function Set-PrismDockTheme {
    param([Parameter(Mandatory)]$Dock, [string]$Material = 'classic',
          [ValidateSet('Auto','Light','Dark','HighContrast')][string]$Appearance = 'Auto')
    $chip = $Dock.Chip
    $state = $chip.Tag
    if ($Appearance -eq 'Auto') {
        if (-not $chip.IsVisible -or $Dock.Target -eq [IntPtr]::Zero) { return }
        $now = [datetime]::UtcNow
        if ($Dock.Target -ne $state.Target -or $now -ge $state.NextCheck) {
            $state.Target = $Dock.Target
            $state.NextCheck = $now.AddSeconds(2)
            if ([Windows.SystemParameters]::HighContrast) {
                $state.Appearance = 'HighContrast'
            } else {
                $state.Appearance = [CodexPrism.TitlebarAppearance]::Read($Dock.Target, $Dock.ChipHandle)
                if (-not $state.Appearance) {
                    $preferLight = [Microsoft.Win32.Registry]::GetValue(
                        'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'AppsUseLightTheme', 1)
                    $state.Appearance = if ($preferLight -eq 0) { 'Dark' } else { 'Light' }
                }
            }
        }
        $Appearance = $state.Appearance
    }
    $open = if ($Dock.Requested) { 'Open' } else { 'Closed' }
    if ($Dock.Button.Tag -ne $open) { $Dock.Button.Tag = $open }
    $palette = "$Appearance/$Material"
    if ($state.Palette -eq $palette) { return }

    if ($Appearance -eq 'HighContrast') {
        $brushes = @{
            Ink = [Windows.SystemColors]::WindowTextBrush; Edge = [Windows.SystemColors]::WindowTextBrush
            Surface = [Windows.SystemColors]::WindowBrush; Hover = [Windows.SystemColors]::WindowBrush
            Selected = [Windows.SystemColors]::WindowBrush; SelectedEdge = [Windows.SystemColors]::HighlightBrush
        }
    } else {
        # Only the edges and interactive surfaces carry the glass material's tint.
        $tints = @{
            classic = @('#C43E434A','#CD4D535C','#737B8795','#DCE9ECF0','#DCE0E4EA','#75909AA6')
            frost   = @('#C43B4851','#CD485A65','#73879FAF','#DCE5EDF1','#DCD9E5EB','#758195A3')
            prism   = @('#C4444052','#CD554C65','#73978AAC','#DCEBE8F2','#DCE2DDED','#75978AA8')
            smoke   = @('#C43B3B3D','#CD49494D','#738A8A90','#DCE9E8E7','#DCDDDCDB','#75928E8B')
            fluted  = @('#C43A4944','#CD485A52','#738CA296','#DCE6ECE8','#DCDBE6DD','#7587998B')
        }
        if (-not $tints.ContainsKey($Material)) { $Material = 'classic' }
        $tint = $tints[$Material]
        $brushes = if ($Appearance -eq 'Light') {
            @{ Ink='#FF3B4249'; Edge=('#32' + $tint[5].Substring(3)); Surface='#72F8F9FA'; Hover=$tint[3]; Selected=$tint[4]; SelectedEdge=$tint[5] }
        } else {
            @{ Ink='#FFDADEE4'; Edge=('#3C' + $tint[2].Substring(3)); Surface='#72272A2E'; Hover=$tint[0]; Selected=$tint[1]; SelectedEdge=$tint[2] }
        }
    }
    foreach ($key in $brushes.Keys) {
        $brush = [Windows.Media.Brush]$brushes[$key]
        if (-not $brush.IsFrozen) { $brush.Freeze() }
        $chip.Resources[$key] = $brush
    }
    $state.Palette = $palette
}
