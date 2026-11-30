# Exercise the real controller and pipe using a delayed scanner and an isolated media sink.
#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'src/PrismLibrary.ps1')
. (Join-Path $root 'src/PrismCommands.ps1')
$tokens = $null
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Start-Prism.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) {
        Set-Item -LiteralPath ('Function:' + $statement.Name) -Value $statement.Body.GetScriptBlock()
    }
}
$fixture = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('prism-query-' + [guid]::NewGuid().ToString('N'))))
function Set-PrismWallpaper($Wallpaper, $Path, $BeforeApply) {
    if ($BeforeApply) { & $BeforeApply }
    $script:applied++
    $script:lastMedia = $Path
}
$script:PrismLibraryBridge = Join-Path $fixture.FullName 'bridge.mjs'
$settings = @{WorkshopRoot=$fixture.FullName; ProjectPath=''; Path=''}
$panel = @{SourceLabel=@{Text='previous'; ToolTip=''} }
$script:applied = 0
$script:sourceRevision = 0
$channel = [guid]::NewGuid()
$server = New-PrismCommandServer -ChannelId $channel
$dispatch = { param($request,$message) Invoke-PrismPanelCommand $request $message }
function Invoke-TestSwitch($Action, $Id, [int]$Timeout, [switch]$Disconnect) {
    $client = [PowerShell]::Create()
    try {
        $module = Join-Path $root 'src/PrismCommands.ps1'
        [void]$client.AddScript({
            param($module,$channel,$action,$id,$timeout)
            $ErrorActionPreference = 'Stop'
            . $module
            try { Send-PrismCommand -ChannelId $channel -Request @{action=$action;wallpaperId=$id} -TimeoutMs $timeout }
            catch { if ($_.Exception.GetBaseException() -is [TimeoutException]) { return 'timed-out' }; throw }
        }).AddArgument($module).AddArgument($channel).AddArgument($Action).AddArgument($Id).AddArgument($Timeout)
        $call = $client.BeginInvoke()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $ticksDuringScan = 0
        do {
            Update-PrismWallpaperRequest
            Invoke-PrismCommandPoll $server $dispatch
            if ($script:pendingWallpaper -and -not $script:pendingWallpaper.Scan.Result.IsCompleted) { $ticksDuringScan++ }
            Start-Sleep -Milliseconds 10
            if ($clock.ElapsedMilliseconds -gt $Timeout + 5000) { throw 'The test switch did not finish.' }
        } until ($call.IsCompleted -and -not $script:pendingWallpaper)
        $result = $client.EndInvoke($call)
        if ($client.Streams.Error.Count) { throw $client.Streams.Error[0] }
        if ($ticksDuringScan -lt 2) { throw "Library discovery blocked the dispatcher for $Action ($Timeout ms)." }
        if ($Disconnect -and $result[0] -ne 'timed-out') { throw 'A short-lived caller should time out before discovery completes.' }
        return $result[0]
    } finally { $client.Dispose() }
}
function Wait-TestScan {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($script:pendingWallpaper -and $clock.ElapsedMilliseconds -lt 7000) { Update-PrismWallpaperRequest; Start-Sleep -Milliseconds 15 }
    if ($script:pendingWallpaper) { throw 'The pending scan did not finish.' }
}
try {
    $media = Join-Path $fixture.FullName 'clip.mp4'
    $manifest = Join-Path $fixture.FullName 'project.json'
    [IO.File]::WriteAllText($media,'inert media sink')
    $item = @{Id='123';Type='video';Title='Fixture';ProjectPath=$manifest;FilePath=$media;Directory=$fixture.FullName;Source='workshop'}
    [IO.File]::WriteAllText($manifest,($item | ConvertTo-Json -Compress))
    [IO.File]::WriteAllText($script:PrismLibraryBridge, @'
import { readFileSync } from 'node:fs';
const request = JSON.parse(Buffer.from(readFileSync(0, 'utf8'), 'base64'));
const item = JSON.parse(readFileSync(new URL('./project.json', import.meta.url), 'utf8'));
await new Promise(done => setTimeout(done, item.Delay || 650));
if (request.action === 'engine') throw Error('Fixture Engine is offline.');
const result = {list: [item], current: item.ProjectPath, item}[request.action];
process.stdout.write(JSON.stringify(result));
'@)
    $warm = Start-PrismLibraryWork -Work { 'ready' } -Argument $null
    $null = $warm.Result.GetAwaiter().GetResult()
    $item.Delay = 2500
    [IO.File]::WriteAllText($manifest,($item | ConvertTo-Json -Compress))
    $null = Invoke-TestSwitch UseWallpaper 123 1200 -Disconnect
    $item.Remove('Delay')
    [IO.File]::WriteAllText($manifest,($item | ConvertTo-Json -Compress))
    if ($script:applied -or $settings.ProjectPath) { throw 'A disconnected scan changed the wallpaper.' }
    $bad = Invoke-TestSwitch UseWallpaper missing 4500
    if ($bad.ok -or -not $bad.error -or $script:applied) { throw 'A missing ID changed the wallpaper or reported success.' }
    foreach ($action in 'UseWallpaper','Current') {
        $reply = Invoke-TestSwitch $action 123 5000
        if (-not $reply.ok -or $reply.source -ne 'Fixture' -or $settings.ProjectPath -ne $manifest) { throw "Selection failed: $($reply.error)" }
    }
    Start-PrismWallpaperRequest
    $script:sourceRevision++
    $prior = $script:applied
    Wait-TestScan
    if ($script:applied -ne $prior) { throw 'An old settings scan overwrote a newer selection.' }

    $oldRow = [pscustomobject]($item.Clone())
    $item.FilePath = Join-Path $fixture.FullName 'updated.mp4'
    [IO.File]::WriteAllText($item.FilePath,'another media sink')
    [IO.File]::WriteAllText($manifest,($item | ConvertTo-Json -Compress))
    Start-PrismWallpaperRequest -Picked @{Item=$oldRow;Root=$fixture.FullName}
    Wait-TestScan
    if ($script:lastMedia -ne $item.FilePath) { throw 'Confirmation reused the stale file from the open library.' }
    $settings.ProjectPath = ''
    $item.Type = 'scene'
    [IO.File]::WriteAllText($manifest,($item | ConvertTo-Json -Compress))
    Start-PrismWallpaperRequest -Restoring
    Wait-TestScan
    if ($settings.ProjectPath -ne $manifest) { throw "First attach lost the known desktop project while Steam was unavailable: $script:notice" }

    # A slow, successful switch must receive its final reply beyond the old 12s/15s limits.
    $item.Type = 'video'
    $item.Delay = 15700
    [IO.File]::WriteAllText($manifest,($item | ConvertTo-Json -Compress))
    $reply = Invoke-TestSwitch UseWallpaper 123 25000
    if (-not $reply.ok -or $script:lastMedia -ne $item.FilePath) { throw 'Slow switch did not complete for its caller.' }
    'PASS: responsive ID/current switches, cancellation, a final reply after 15s, updated selection and startup recovery.'
} finally {
    if ($script:pendingWallpaper) { $script:pendingWallpaper.Scan.Cancel() }
    Close-PrismCommandServer $server
    $expectedParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    if ($fixture.Parent.FullName -eq $expectedParent -and $fixture.Name -match '^prism-query-[a-f0-9]{32}$') {
        $fixture.Delete($true)
    }
}
