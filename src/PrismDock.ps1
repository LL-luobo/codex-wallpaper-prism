# Interactive controls are separate from the input-transparent wallpaper HWND.
. (Join-Path $PSScriptRoot 'PrismDockTheme.ps1')

function New-PrismDock {
    param([Parameter(Mandatory)]$Panel)
    if (-not ('CodexPrism.PrismDockNative' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'PrismDockNative.cs')
    }
    $chip = New-PrismDockChip
    $window = $Panel.Window
    $window.WindowStyle = 'None'
    $window.AllowsTransparency = $true
    $window.ShowInTaskbar = $false
    $window.ShowActivated = $false
    $window.ResizeMode = 'NoResize'
    $window.WindowStartupLocation = 'Manual'
    $window.MinWidth = 0
    $window.MinHeight = 0
    $window.Left = -32000
    $window.Top = -32000
    $border = [Windows.Controls.Border]::new()
    $border.Background = $window.Background
    $border.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#697F74')
    $border.BorderThickness = [Windows.Thickness]::new(1)
    $border.CornerRadius = [Windows.CornerRadius]::new(12)
    $content = $window.Content
    $window.Content = $null
    $border.Child = $content
    $window.Content = $border
    $window.Background = [Windows.Media.Brushes]::Transparent
    $chipHandle = [Windows.Interop.WindowInteropHelper]::new($chip).EnsureHandle()
    $panelHandle = [Windows.Interop.WindowInteropHelper]::new($window).EnsureHandle()
    [CodexPrism.PrismDockNative]::Prepare($chipHandle, $true)
    [CodexPrism.PrismDockNative]::Prepare($panelHandle, $false)
    $dock = [pscustomobject]@{
        Chip = $chip; Button = $chip.FindName('PrismEntry'); Panel = $Panel
        ChipHandle = $chipHandle; PanelHandle = $panelHandle; Target = [IntPtr]::Zero
        Requested = $false; Disposed = $false; FocusOnOpen = $false; Dialog = $null
        LastSearch = [datetime]::MinValue; SearchTarget = [IntPtr]::Zero
    }
    $window.Tag = $dock
    $dock.Button.Add_Click({
        $dock.Requested = -not $dock.Requested
        $dock.FocusOnOpen = $dock.Requested
    }.GetNewClosure())
    $window.Add_Closing({
        param($sender, $eventArgs)
        if (-not $dock.Disposed) {
            $eventArgs.Cancel = $true
            $dock.Requested = $false
            $dock.FocusOnOpen = $false
        }
    }.GetNewClosure())
    $window.Add_KeyDown({
        param($sender, $eventArgs)
        if ($eventArgs.Key -eq 'Escape' -and -not $eventArgs.Handled) {
            $dock.Requested = $false
            $dock.FocusOnOpen = $false
            $eventArgs.Handled = $true
        }
    }.GetNewClosure())
    return $dock
}

function Initialize-PrismDockDialog {
    param([Parameter(Mandatory)][Windows.Window]$Window, [Parameter(Mandatory)][Windows.Window]$Owner)
    $dock = $Owner.Tag
    if (-not $dock -or -not $dock.PSObject.Properties['ChipHandle'] -or $dock.Panel.Window -ne $Owner) { return }
    $Window.ShowInTaskbar = $false
    $Window.WindowStyle = 'None'
    $Window.ResizeMode = 'NoResize'
    $Window.MinWidth = 0
    $Window.MinHeight = 0
    $Window.WindowStartupLocation = 'Manual'
    $Window.Left = -32000
    $Window.Top = -32000
    $dock.Dialog = $Window
    $Window.Add_Loaded({
        $layout = [CodexPrism.PrismDockNative]::GetLayout($dock.Target, $false)
        if ($null -ne $layout) {
            $handle = [Windows.Interop.WindowInteropHelper]::new($Window).Handle
            [CodexPrism.PrismDockNative]::Place($handle, $dock.PanelHandle, $layout.Dialog)
        }
    }.GetNewClosure())
    $Window.Add_Closed({ $dock.Dialog = $null }.GetNewClosure())
}

function Show-PrismDock {
    param([Parameter(Mandatory)]$Dock)
    $Dock.Requested = $true
    $Dock.FocusOnOpen = $true
}

function Hide-PrismDock {
    param([Parameter(Mandatory)]$Dock)
    $Dock.Requested = $false
    $Dock.FocusOnOpen = $false
    if ($Dock.Panel.Window.IsVisible) {
        [CodexPrism.PrismDockNative]::ReturnFocus($Dock.Target, $Dock.PanelHandle)
        $Dock.Panel.Window.Hide()
    }
}

function Update-PrismDock {
    param([Parameter(Mandatory)]$Dock, [IntPtr]$Target = [IntPtr]::Zero, [IntPtr]$Overlay = [IntPtr]::Zero)
    if ($Dock.Disposed) { return }
    if ($Target -eq [IntPtr]::Zero) {
        # Even with wallpaper paused, keep the launcher available when Codex returns.
        $now = [datetime]::UtcNow
        if (($now - $Dock.LastSearch).TotalMilliseconds -ge 400) {
            $Dock.SearchTarget = [CodexPrism.PrismWindowSession]::FindTarget()
            $Dock.LastSearch = $now
        }
        $Target = $Dock.SearchTarget
    }
    $Dock.Target = $Target
    $modal = $Dock.Dialog -and $Dock.Dialog.IsVisible
    $layout = [CodexPrism.PrismDockNative]::GetLayout($Target, -not $modal)
    Set-PrismDockLayout -Dock $Dock -Layout $layout -Overlay $Overlay
}

function Set-PrismDockLayout {
    param([Parameter(Mandatory)]$Dock, $Layout, [IntPtr]$Overlay = [IntPtr]::Zero)
    if ($null -eq $layout) {
        if ($Dock.Dialog -and $Dock.Dialog.IsVisible) { $Dock.Dialog.Close() }
        if ($Dock.Panel.Window.IsVisible) { Hide-PrismDock $Dock }
        if ($Dock.Chip.IsVisible) { $Dock.Chip.Hide() }
        return
    }
    $anchor = [CodexPrism.PrismDockNative]::SurfaceAboveHost($Dock.Target, $Overlay)
    if ($layout.HasChip) {
        if (-not $Dock.Chip.IsVisible) { $Dock.Chip.Show() }
        [CodexPrism.PrismDockNative]::Place($Dock.ChipHandle, $anchor, $layout.Chip)
        $anchor = $Dock.ChipHandle
    } elseif ($Dock.Chip.IsVisible) {
        $Dock.Chip.Hide()
    }
    $window = $Dock.Panel.Window
    if ($Dock.Requested) {
        if (-not $window.IsVisible) { $window.Show() }
        [CodexPrism.PrismDockNative]::Place($Dock.PanelHandle, $anchor, $layout.Panel)
        if ($Dock.Dialog -and $Dock.Dialog.IsVisible) {
            $dialogHandle = [Windows.Interop.WindowInteropHelper]::new($Dock.Dialog).Handle
            [CodexPrism.PrismDockNative]::Place($dialogHandle, $Dock.PanelHandle, $layout.Dialog)
        }
        if ($Dock.FocusOnOpen) {
            $Dock.FocusOnOpen = $false
            [void]$window.Activate()
        }
    } elseif ($window.IsVisible) { Hide-PrismDock $Dock }
}

function Close-PrismDock {
    param([Parameter(Mandatory)]$Dock)
    if ($Dock.Disposed) { return }
    $Dock.Disposed = $true
    $Dock.Panel.Window.Close()
    $Dock.Chip.Close()
}
