function Get-PrismPresets {
    [ordered]@{
        Crisp   = @(10, 0)
        Crystal = @(20, 12)
        Focus   = @(6, 22)
    }
}

function New-PrismSettings {
    [ordered]@{ Version = 1; Path = ''; ProjectPath = ''; WorkshopRoot = ''; Preset = 'Crystal'; Strength = 20; Blur = 12 }
}

function Read-PrismSettings {
    param([string]$File)
    $result = New-PrismSettings
    if (-not [IO.File]::Exists($File)) { return $result }
    $data = [IO.File]::ReadAllText($File) | ConvertFrom-Json -ErrorAction Stop
    if ($null -eq $data -or $data.Version -ne 1) { throw '无法识别外观设置的版本。' }
    foreach ($key in 'Strength', 'Blur') {
        $value = 0
        $range = if ($key -eq 'Strength') { @(3, 42) } else { @(0, 32) }
        if ([int]::TryParse([string]$data.$key, [ref]$value) -and
            $value -ge $range[0] -and $value -le $range[1]) { $result[$key] = $value }
    }
    $presets = Get-PrismPresets
    $result.Preset = ''
    foreach ($key in $presets.Keys) {
        if ($result.Strength -eq $presets[$key][0] -and $result.Blur -eq $presets[$key][1]) {
            $result.Preset = $key
        }
    }
    foreach ($key in 'Path','ProjectPath','WorkshopRoot') {
        $property = $data.PSObject.Properties[$key]
        if ($property -and $property.Value -is [string]) { $result[$key] = $property.Value }
    }
    return $result
}

function Save-PrismSettings {
    param([string]$File, $Settings)
    $directory = [IO.Path]::GetDirectoryName($File)
    [void][IO.Directory]::CreateDirectory($directory)
    $temp = Join-Path $directory ([IO.Path]::GetRandomFileName())
    try {
        [IO.File]::WriteAllText($temp, ($Settings | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($File)) { [IO.File]::Replace($temp, $File, [System.Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($temp, $File) }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}
