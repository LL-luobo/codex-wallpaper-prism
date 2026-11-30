$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase
. (Join-Path $PSScriptRoot '../src/PrismDockTheme.ps1')
. (Join-Path $PSScriptRoot '../src/PrismSettings.ps1')
$chip = New-PrismDockChip
$button = $chip.FindName('PrismEntry')
$dock = [pscustomobject]@{ Chip=$chip; Button=$button; Requested=$false; Target=[IntPtr]::Zero }

try {
    if ($chip.Width -ne 54 -or $chip.Height -ne 22 -or $chip.ShowInTaskbar -or $chip.ShowActivated) {
        throw 'Unexpected title bar button dimensions or activation behavior.'
    }
    $materials = (Get-PrismPresets).Values.Material | Sort-Object -Unique
    foreach ($mode in 'Light','Dark') {
        $colors = @()
        $edges = @()
        foreach ($material in $materials) {
            Set-PrismDockTheme -Dock $dock -Material $material -Appearance $mode
            $resources = $chip.Resources
            $colors += $resources['Selected'].Color.ToString()
            $edges += $resources['Edge'].Color.ToString()
            $ink = $resources['Ink'].Color
            if (($mode -eq 'Light') -ne ($ink.R -lt 100) -or $resources['Surface'].Color.A -ge 200 -or
                $resources['Selected'].Color -eq $resources['Hover'].Color) { throw "Invalid $mode/$material palette" }
        }
        if (($colors | Sort-Object -Unique).Count -ne $materials.Count) { throw 'Materials have identical active brushes.' }
        if (($edges | Sort-Object -Unique).Count -ne $materials.Count) { throw 'Materials have identical resting borders.' }
    }
    $button.ApplyTemplate() | Out-Null
    $surface = $button.Template.FindName('Surface', $button)
    $dock.Requested = $true
    Set-PrismDockTheme $dock -Material frost -Appearance Light
    $size = [Windows.Size]::new(54,22)
    $button.Measure($size)
    $button.Arrange([Windows.Rect]::new($size))
    if ($button.Tag -ne 'Open' -or $surface.Background -ne $chip.Resources['Selected']) { throw 'The open state was not applied' }
    $active = $chip.Resources['Selected']
    Set-PrismDockTheme $dock -Material frost -Appearance Light
    if (-not [object]::ReferenceEquals($active, $chip.Resources['Selected'])) { throw 'The unchanged palette was rebuilt' }
    $dock.Requested = $false
    Set-PrismDockTheme $dock -Appearance HighContrast
    if ($button.Tag -ne 'Closed' -or $surface.Background -ne [Windows.SystemColors]::WindowBrush -or
        $button.Foreground -ne [Windows.SystemColors]::WindowTextBrush) { throw 'High contrast colors or closed state did not update.' }
    'PASS: compact button, dark/light and high contrast, glass material tints, open state and cached brushes.'
} finally {
    $chip.Close()
}
