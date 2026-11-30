#requires -Version 5.1
# Opt-in integration test for a running licensed Wallpaper Engine installation.
[CmdletBinding()]
param(
    [string]$ProjectPath, [string]$EnginePath,
    [string]$FirstVideoId, [string]$SceneId, [string]$SecondVideoId
)

$ErrorActionPreference = 'Stop'
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Run this test with powershell.exe -STA.' }
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. (Join-Path $src 'PrismEngine.ps1')
. (Join-Path $src 'PrismLibrary.ps1')
if (-not $EnginePath) {
    $EnginePath = Find-PrismWallpaperEngine
}
if (-not $EnginePath) { throw 'Wallpaper Engine was not found.' }
$engineDir = Split-Path -Parent $EnginePath
if (-not $ProjectPath) { $ProjectPath = Join-Path $engineDir 'projects\defaultprojects\neon_sunset\project.json' }

function Read-DesktopAssignments {
    $config = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $engineDir 'config.json') | ConvertFrom-Json
    $records = @(foreach ($account in $config.PSObject.Properties) {
        $selected = $account.Value.general.wallpaperconfig.selectedwallpapers
        if ($selected) {
            foreach ($location in $selected.PSObject.Properties) {
                [string]::Concat($account.Name, '|', $location.Name, '|', ($location.Value | ConvertTo-Json -Depth 10 -Compress))
            }
        }
    })
    if (-not $records.Count) { throw 'Cannot verify Wallpaper Engine desktop assignments on this installation.' }
    return ($records | Sort-Object) -join [Environment]::NewLine
}

function Wait-Paint([int]$Milliseconds) {
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds($Milliseconds)
    $timer.add_Tick({ $timer.Stop(); $frame.Continue = $false }.GetNewClosure())
    $timer.Start()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Get-FrameFingerprint($Frame) {
    $stride = $Frame.PixelWidth * 4
    $pixels = [byte[]]::new($stride * $Frame.PixelHeight)
    $Frame.CopyPixels($pixels, $stride, 0)
    $samples = [Collections.Generic.List[byte]]::new()
    $colors = [Collections.Generic.HashSet[int]]::new()
    for ($y = 4; $y -lt $Frame.PixelHeight; $y += 11) {
        for ($x = 4; $x -lt $Frame.PixelWidth; $x += 13) {
            $i = $y * $stride + $x * 4
            [void]$colors.Add(([int]$pixels[$i] -shl 16) + ([int]$pixels[$i+1] -shl 8) + $pixels[$i+2])
            $samples.Add($pixels[$i]); $samples.Add($pixels[$i+1]); $samples.Add($pixels[$i+2])
        }
    }
    if ($colors.Count -lt 4) { return '' }
    $hash = [Security.Cryptography.SHA256]::Create()
    try { return [Convert]::ToBase64String($hash.ComputeHash($samples.ToArray())) }
    finally { $hash.Dispose() }
}

$before = Read-DesktopAssignments
if ($FirstVideoId -or $SceneId -or $SecondVideoId) {
    $ids = @($FirstVideoId, $SceneId, $SecondVideoId)
    if (@($ids | Where-Object { $_ -notmatch '^\d+$' }).Count -or $FirstVideoId -eq $SecondVideoId) {
        throw 'Supply the Workshop IDs of two different downloaded videos and an installed scene.'
    }
    # Load the actual selection and playback functions without running the companion's
    # singleton, control pipe, saved settings, or live Codex window attachment.
    $tokens = $null
    $errors = $null
    $entry = Join-Path (Split-Path $src -Parent) 'Start-Prism.ps1'
    $ast = [Management.Automation.Language.Parser]::ParseFile($entry, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw $errors[0] }
    foreach ($statement in $ast.EndBlock.Statements) {
        if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) {
            Set-Item -LiteralPath ('Function:' + $statement.Name) -Value $statement.Body.GetScriptBlock()
        }
    }
    Add-Type -AssemblyName WindowsBase,PresentationCore,PresentationFramework
    . (Join-Path $src 'PrismSettings.ps1')
    . (Join-Path $src 'PrismWallpaper.ps1')
    $settings = New-PrismSettings
    $statusLabels = @{ Active='Active' }
    $session = [pscustomobject]@{Active=$true}
    $session | Add-Member -MemberType ScriptMethod -Name Tick -Value { param($opacity) 'Active' }
    $script:enabled = $true
    $panel = @{Status=[Windows.Controls.TextBlock]::new(); SourceLabel=[Windows.Controls.TextBlock]::new()}
    $wall = New-PrismWallpaper -OnMediaError ${function:Resolve-PrismMediaError}
    try {
        $wall.Window.Show() # Manual off-screen, non-activating window.
        $items = @(Get-PrismLibraryItems)
        foreach ($id in $ids) {
            $kind = if ($id -eq $SceneId) { 'scene' } else { 'video' }
            $matchingItems = @($items | Where-Object { $_.WorkshopId -eq $id -and $_.Type -eq $kind })
            if ($matchingItems.Count -ne 1) { throw "Missing or ambiguous $kind Workshop item $id." }
            Start-PrismWallpaperRequest -Picked ([pscustomobject]@{Item=$matchingItems[0]; Root=''})
            $deadline = [datetime]::UtcNow.AddSeconds(30)
            $previous = ''
            $advancing = $false
            do {
                Update-PrismWallpaperRequest
                Sync-Wallpaper
                Wait-Paint 150
                if ($settings.ProjectPath -ne $matchingItems[0].ProjectPath) { continue }
                if ($wall.Mode -eq 'Video') {
                    $advancing = $wall.Media.NaturalVideoWidth -gt 0 -and $wall.Media.Position.TotalSeconds -gt .25
                } elseif ($wall.Mode -eq 'Engine') {
                    $fingerprint = Get-FrameFingerprint $wall.Picture.Source
                    $advancing = $fingerprint -and $previous -and $fingerprint -ne $previous
                    $previous = $fingerprint
                }
            } until ($advancing -or [datetime]::UtcNow -ge $deadline)
            if (-not $advancing -or $settings.ProjectPath -ne $matchingItems[0].ProjectPath) { throw "Playback did not switch to $id. $script:notice" }
        }
    } finally {
        if ($script:pendingWallpaper) { $script:pendingWallpaper.Scan.Cancel() }
        Close-EnginePlayer
        Close-PrismWallpaper $wall
    }
    if ($before -cne (Read-DesktopAssignments)) { throw 'Desktop assignments changed while switching sources.' }
    'PASS: downloaded video, scene and second video produced advancing playback in sequence; desktop assignments unchanged.'
    return
}
$player = New-PrismEnginePlayer -EnginePath $EnginePath -ProjectPath $ProjectPath -Width 640 -Height 360
try {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $first = ''
    $changed = $false
    while ($clock.Elapsed.TotalSeconds -lt 25) {
        $player.Tick($true)
        Wait-Paint 180
        if ($clock.Elapsed.TotalMilliseconds -lt 850 -or -not $player.HasFrame) { continue }
        $fingerprint = Get-FrameFingerprint $player.Frame
        if ($fingerprint -and $first -and $fingerprint -ne $first) { $changed = $true; break }
        if ($fingerprint) { $first = $fingerprint }
    }
    if (-not $changed -or -not $player.HasPrivateWindow) { throw 'No changing rendered scene/web frames detected.' }
    $player.Tick($false)
    $clock.Restart()
    while ($player.HasPrivateWindow -and $clock.Elapsed.TotalSeconds -lt 5) { Wait-Paint 100 }
    if ($player.HasPrivateWindow) { throw 'Pausing left the private player open.' }
    $last = Get-FrameFingerprint $player.Frame
    $clock.Restart()
    $resumed = $false
    while ($clock.Elapsed.TotalSeconds -lt 20) {
        $player.Tick($true)
        Wait-Paint 150
        if ($player.HasPrivateWindow) {
            $next = Get-FrameFingerprint $player.Frame
            if ($next -and $next -ne $last) { $resumed = $true; break }
        }
    }
    if (-not $resumed) { throw 'The private player did not resume rendering.' }
} finally { $player.Dispose() }
$closeTimer = [Diagnostics.Stopwatch]::StartNew()
while ($player.HasPrivateWindow -and $closeTimer.Elapsed.TotalSeconds -lt 5) { Start-Sleep -Milliseconds 100 }
if ($player.HasPrivateWindow) { throw 'The private playback window is still open.' }
if ($before -cne (Read-DesktopAssignments)) { throw 'Desktop assignments changed while the test ran.' }
'PASS: distinct rendered frames, pause/resume, private window closed, desktop assignments unchanged.'
