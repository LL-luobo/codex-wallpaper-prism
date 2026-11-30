# Verify the native preset popup and keyboard actions in Prism's own off-screen window.
#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName WindowsBase,PresentationFramework,PresentationCore,UIAutomationTypes
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $src 'PrismSettings.ps1')
. (Join-Path $src 'PrismPanel.ps1')
$panel = New-PrismPanel
$window = $panel.Window
$combo = $panel.Preset
function Sync-Layout {
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action]{}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
}
function Send-PresetKey([Windows.Input.Key]$Key) {
    $event = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice,
        [Windows.PresentationSource]::FromVisual($combo),0,$Key)
    $event.RoutedEvent = [Windows.Input.Keyboard]::KeyDownEvent
    $combo.RaiseEvent($event)
    Sync-Layout
}
try {
    $window.ShowInTaskbar = $false
    $window.ShowActivated = $false
    $window.WindowStartupLocation = 'Manual'
    $window.Left = -12000
    $window.Top = -12000
    $window.Show()
    Sync-Layout
    foreach ($mode in 'Dark','Light','HighContrast') {
        Set-PrismPanelPalette -Window $window -Material classic -Appearance $mode
        Sync-Layout
        Send-PresetKey F4
        $popup = $combo.Template.FindName('PART_Popup',$combo)
        if (-not $popup.IsOpen -or $popup.Child.ActualWidth -lt $combo.ActualWidth -or
            $popup.Child.Background -ne $window.Resources['PanelPopup'] -or $popup.Child.Background.Color.A -ne 255) {
            throw "The $mode preset menu did not open at full width with its own readable background."
        }
        foreach ($item in $combo.Items) {
            $row = $combo.ItemContainerGenerator.ContainerFromItem($item)
            if (-not $row -or $row.ActualHeight -lt 24 -or [Windows.Automation.AutomationProperties]::GetName($row) -ne $item.Label -or
                ($row.Foreground -ne $window.Resources['PanelInk'] -and $row.Foreground -ne $window.Resources['PanelAccentInk'])) {
                throw "A preset is missing or has the wrong text color in $mode."
            }
        }
        Send-PresetKey Escape
        if ($popup.IsOpen) { throw 'Escape did not dismiss the preset list.' }
        $combo.SelectedIndex = 0
        Send-PresetKey Down
        $selectedText = $combo.Template.FindName('SelectedLabel',$combo).Text
        if ($combo.SelectedIndex -ne 1 -or $panel.PresetDescription.Text -ne $combo.SelectedItem.Description -or $selectedText -ne $combo.SelectedItem.Label) {
            throw 'Down did not select the next preset or update its summary.'
        }
    }
    'PASS: native preset popup, contrast palettes, seven accessible rows, F4/Escape and arrow-key selection.'
} finally { $window.Close() }
