# Interactive controls are separate from the input-transparent wallpaper HWND.
. (Join-Path $PSScriptRoot 'PrismDockTheme.ps1')
. (Join-Path $PSScriptRoot 'PrismPanelGlass.ps1')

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
    $glass = New-PrismPanelGlass -Window $window
    $chipHandle = [Windows.Interop.WindowInteropHelper]::new($chip).EnsureHandle()
    $panelHandle = [Windows.Interop.WindowInteropHelper]::new($window).EnsureHandle()
    [CodexPrism.PrismDockNative]::Prepare($chipHandle, $true)
    [CodexPrism.PrismDockNative]::Prepare($panelHandle, $false)
    $dock = [pscustomobject]@{
        Chip = $chip; Button = $chip.FindName('PrismEntry'); Panel = $Panel; Glass = $glass
        ChipHandle = $chipHandle; PanelHandle = $panelHandle; Target = [IntPtr]::Zero
        Requested = $false; Disposed = $false; FocusOnOpen = $false; Dialog = $null
        MotionSuppressed = $false; MotionHidden = $false
        Dialogs = [Collections.Generic.List[object]]::new()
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
    $root = $Owner
    while ($root.Owner) { $root = $root.Owner }
    $dock = $root.Tag
    if (-not $dock -or -not $dock.PSObject.Properties['ChipHandle'] -or $dock.Panel.Window -ne $root) { return }
    $Window.ShowInTaskbar = $false
    $Window.WindowStyle = 'None'
    $Window.AllowsTransparency = $true
    $Window.ResizeMode = 'NoResize'
    $Window.MinWidth = 0
    $Window.MinHeight = 0
    $Window.WindowStartupLocation = 'Manual'
    $Window.Left = -32000
    $Window.Top = -32000
    $surface = [pscustomobject]@{ Window=$Window; Glass=(New-PrismPanelGlass -Window $Window) }
    $dock.Dialogs.Add($surface)
    $dock.Dialog = $Window
    if ($dock.MotionHidden) {
        $Window.Opacity = 0
        $Window.IsHitTestVisible = $false
    }
    $Window.Add_Loaded({
        if ($dock.MotionHidden) { return }
        $layout = [CodexPrism.PrismDockNative]::GetLayout($dock.Target, $false)
        if ($null -ne $layout) {
            $handle = [Windows.Interop.WindowInteropHelper]::new($Window).Handle
            $parentHandle = [Windows.Interop.WindowInteropHelper]::new($Owner).Handle
            [CodexPrism.PrismDockNative]::Place($handle, $parentHandle, $layout.Dialog)
        }
    }.GetNewClosure())
    $Window.Add_Closed({
        $surface.Glass.Crop.Visual = $null
        [void]$dock.Dialogs.Remove($surface)
        $dock.Dialog = if ($dock.Dialogs.Count) { $dock.Dialogs[$dock.Dialogs.Count - 1].Window }
    }.GetNewClosure())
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

function Set-PrismDockMotion {
    param([Parameter(Mandatory)]$Dock, [bool]$Suppressed)
    if ($Dock.Disposed) { return }
    $Dock.MotionSuppressed = $Suppressed
    if ($Suppressed -and -not $Dock.MotionHidden) {
        $Dock.MotionHidden = $true
        # Hide() would unwind ShowDialog() and discard a user's in-progress choice.
        Set-PrismDockSurfacesVisible -Dock $Dock -Visible $false
    }
}

function Set-PrismDockSurfacesVisible {
    param($Dock, [bool]$Visible)
    foreach ($surfaceWindow in (@($Dock.Chip, $Dock.Panel.Window) + @($Dock.Dialogs | ForEach-Object Window))) {
        $surfaceWindow.IsHitTestVisible = $Visible
        $surfaceWindow.Opacity = [double]$Visible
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
    if ($Dock.MotionSuppressed) { return }
    $modal = $Dock.Dialog -and $Dock.Dialog.IsVisible
    $layout = [CodexPrism.PrismDockNative]::GetLayout($Target, -not $modal)
    Set-PrismDockLayout -Dock $Dock -Layout $layout -Overlay $Overlay
}

function Set-PrismDockLayout {
    param([Parameter(Mandatory)]$Dock, $Layout, [IntPtr]$Overlay = [IntPtr]::Zero)
    if ($Dock.MotionSuppressed) { return }
    if ($null -eq $layout) {
        # Closing the outer picker also closes its owned directory picker.
        if ($Dock.Dialogs.Count) { $Dock.Dialogs[0].Window.Close() }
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
        $anchor = $Dock.PanelHandle
        foreach ($dialog in $Dock.Dialogs) {
            if ($dialog.Window.IsVisible) {
                $dialogHandle = [Windows.Interop.WindowInteropHelper]::new($dialog.Window).Handle
                [CodexPrism.PrismDockNative]::Place($dialogHandle, $anchor, $layout.Dialog)
                $anchor = $dialogHandle
            }
        }
    } elseif ($window.IsVisible) { Hide-PrismDock $Dock }
    # Reveal only after every open surface occupies its new host-relative bounds.
    if ($Dock.MotionHidden) {
        Set-PrismDockSurfacesVisible -Dock $Dock -Visible $true
        $Dock.MotionHidden = $false
    }
    if ($Dock.Requested -and $Dock.FocusOnOpen) {
        $Dock.FocusOnOpen = $false
        if ($Dock.Dialog -and $Dock.Dialog.IsVisible) { [void]$Dock.Dialog.Activate() }
        else { [void]$window.Activate() }
    }
}

function Close-PrismDock {
    param([Parameter(Mandatory)]$Dock)
    if ($Dock.Disposed) { return }
    $Dock.Disposed = $true
    $Dock.Glass.Crop.Visual = $null
    $Dock.Panel.Window.Close()
    $Dock.Chip.Close()
}
