function Get-PrismPresets {
    $presets = [ordered]@{}
    $definitions = @(
        @{ Id = 'Crisp'; Label = '清透'; Material = 'classic'; Strength = 10; Blur = 0; Description = '保留壁纸细节，边缘带一圈细微高光。' }
        @{ Id = 'Crystal'; Label = '水晶'; Material = 'classic'; Strength = 20; Blur = 12; Description = '柔和的壁纸模糊配上斜向反光。' }
        @{ Id = 'Focus'; Label = '专注'; Material = 'classic'; Strength = 6; Blur = 22; Description = '淡化壁纸纹理，让对话文字更突出。' }
        @{ Id = 'Frost'; Label = '雾面磨砂'; Material = 'frost'; Strength = 24; Blur = 20; Description = '细颗粒和漫散的边缘光，让壁纸呈现雾面质感。' }
        @{ Id = 'Prism'; Label = '虹彩棱镜'; Material = 'prism'; Strength = 28; Blur = 4; Description = '青紫色反光沿玻璃边缘展开。' }
        @{ Id = 'Smoke'; Label = '烟色玻璃'; Material = 'smoke'; Strength = 22; Blur = 7; Description = '烟灰色调压低壁纸亮度，四周渐暗。' }
        @{ Id = 'Fluted'; Label = '长虹竖纹'; Material = 'fluted'; Strength = 26; Blur = 3; Description = '平行的明暗竖纹，在动态壁纸上形成条状反光。' }
    )
    foreach ($definition in $definitions) { $presets[$definition.Id] = [pscustomobject]$definition }
    return $presets
}

function New-PrismSettings {
    [ordered]@{ Version = 1; Path = ''; ProjectPath = ''; WorkshopRoot = ''; Preset = 'Crystal'; Material = 'classic'; Strength = 20; Blur = 12 }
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
    # Settings written before glass materials all used the classic surface.
    $storedMaterial = $data.PSObject.Properties['Material']
    if ($storedMaterial -and $storedMaterial.Value -in $presets.Values.Material) {
        $result.Material = $storedMaterial.Value
    }
    $result.Preset = ''
    foreach ($preset in $presets.Values) {
        if ($result.Material -eq $preset.Material -and $result.Strength -eq $preset.Strength -and $result.Blur -eq $preset.Blur) {
            $result.Preset = $preset.Id
            break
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
