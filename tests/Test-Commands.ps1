#requires -Version 5.1
[CmdletBinding()]
param([guid]$ClientChannel = [guid]::Empty)

$ErrorActionPreference = 'Stop'
$module = Join-Path (Split-Path $PSScriptRoot -Parent) 'src/PrismCommands.ps1'
. $module
if ($ClientChannel -ne [guid]::Empty) {
    $answer = Send-PrismCommand -ChannelId $ClientChannel -Request @{action='status';title='client'} -TimeoutMs 4000
    if (-not $answer.ok -or $answer.pid -eq $PID -or $answer.title -ne 'client') { throw 'Cross-process control failed.' }
    return
}
$channel = [guid]::NewGuid()
$server = New-PrismCommandServer -ChannelId $channel
$pipeName = [CodexPrism.CommandServer]::PipeName($channel)
$state = @{ Calls = 0 }
$dispatch = {
    param($request)
    $state.Calls++
    switch ($request.action) {
        'status' { return @{ ok = $true; title = $request.title; pid = $PID } }
        'large'  { return @{ ok = $true; data = ('a' * 100000) } }
        'overflow' { return @{ data = ('b' * 300000) } }
        default  { throw 'Unknown control.' }
    }
}

function Assert-CommandTest($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Send-TestRequest([string]$Json) {
    # The client needs its own thread while this thread stands in for the WPF dispatcher.
    $runner = [PowerShell]::Create()
    try {
        [void]$runner.AddScript({
            param($module,$channel,$json)
            $ErrorActionPreference = 'Stop'
            . $module
            if ($json.StartsWith('{')) {
                $request = ConvertFrom-Json -InputObject $json
                $hash = @{}
                foreach ($property in $request.PSObject.Properties) { $hash[$property.Name] = $property.Value }
                Send-PrismCommand -ChannelId $channel -Request $hash -TimeoutMs 6000 -ConnectTimeoutMs 3500
            } else {
                $reply = [CodexPrism.CommandServer]::Send($channel,$json,6000,3500)
                ConvertFrom-Json -InputObject $reply
            }
        }).AddArgument($module).AddArgument($channel).AddArgument($Json)
        $result = $runner.BeginInvoke()
        $limit = [Diagnostics.Stopwatch]::StartNew()
        while (-not $result.IsCompleted -and $limit.ElapsedMilliseconds -lt 8000) {
            Invoke-PrismCommandPoll -Server $server -Handler $dispatch
            Start-Sleep -Milliseconds 5
        }
        Assert-CommandTest $result.IsCompleted 'The client did not finish within the test deadline.'
        $answer = $runner.EndInvoke($result)
        if ($runner.HadErrors) { throw $runner.Streams.Error[0] }
        return $answer
    } finally { $runner.Dispose() }
}

$idle = $null
try {
    $idle = [IO.Pipes.NamedPipeClientStream]::new('.',$pipeName,[IO.Pipes.PipeDirection]::InOut)
    $idle.Connect(1000)
    $rights = $idle.GetAccessControl()
    $caller = [Security.Principal.WindowsIdentity]::GetCurrent().User
    Assert-CommandTest ($rights.AreAccessRulesProtected -and $caller.Equals($rights.GetOwner([Security.Principal.SecurityIdentifier]))) 'Pipe ACL must be protected and owned by the caller.'
    $allowed = @($rights.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object AccessControlType -eq 'Allow')
    Assert-CommandTest ($allowed.Count -eq 1 -and $caller.Equals($allowed[0].IdentityReference)) 'Only the current user may connect.'
    # Hold an incomplete frame. The dispatcher must remain responsive, and the worker
    # must evict the stalled connection even while the test keeps its client handle open.
    $idle.WriteByte(128)
    try {
        [void](Send-PrismCommand -Request @{action='status'} -ChannelId $channel -ConnectTimeoutMs 100)
        throw 'The busy pipe unexpectedly accepted a second connection.'
    } catch {
        Assert-CommandTest ($_.Exception.GetBaseException() -is [TimeoutException]) 'An occupied live listener was incorrectly reported as offline.'
    }
    $measure = [Diagnostics.Stopwatch]::StartNew()
    1..100 | ForEach-Object { Invoke-PrismCommandPoll -Server $server -Handler $dispatch }
    Assert-CommandTest ($measure.ElapsedMilliseconds -lt 600 -and $state.Calls -eq 0) 'An incomplete frame blocked or entered the GUI handler.'
    $label = [char]0x73BB + [string][char]0x7483
    $answer = Send-TestRequest (ConvertTo-Json -Compress -InputObject @{action='status';title=$label})
    Assert-CommandTest ($answer.ok -and $answer.title -ceq $label -and $answer.pid -eq $PID) 'Unicode request/response failed after stalled peer eviction.'
    $idle.Dispose(); $idle = $null

    $calls = $state.Calls
    $answer = Send-TestRequest '[1, 2]'
    Assert-CommandTest (-not $answer.ok -and $state.Calls -eq $calls) 'Non-object JSON must be rejected before dispatch.'
    $answer = Send-TestRequest '{"action":"unregistered"}'
    Assert-CommandTest (-not $answer.ok -and $answer.error -eq 'Unknown control.') 'Handler errors must be structured.'
    $answer = Send-TestRequest '{"action":"large"}'
    Assert-CommandTest ($answer.ok -and $answer.data.Length -eq 100000) 'A valid multi-buffer response was truncated.'
    $answer = Send-TestRequest '{"action":"overflow"}'
    Assert-CommandTest (-not $answer.ok -and $answer.error) 'Oversized responses must return an error.'

    $calls = $state.Calls
    try {
        [void](Send-PrismCommand -Request @{action='dropped'} -ChannelId $channel -TimeoutMs 250)
        throw 'The caller did not time out.'
    } catch {
        Assert-CommandTest ($_.Exception.GetBaseException() -is [TimeoutException]) 'A connected timeout was incorrectly reported as offline.'
    }
    Start-Sleep -Milliseconds 160
    $answer = Send-TestRequest '{"action":"status"}'
    Assert-CommandTest ($answer.ok -and $state.Calls -eq ($calls + 1)) 'A disconnected request was applied later.'

    $entry = [Diagnostics.ProcessStartInfo]::new()
    $entry.FileName = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $entry.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -ClientChannel ' + $channel
    $entry.UseShellExecute = $false
    $entry.CreateNoWindow = $true
    $child = [Diagnostics.Process]::Start($entry)
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not $child.HasExited -and $watch.ElapsedMilliseconds -lt 10000) {
            Invoke-PrismCommandPoll -Server $server -Handler $dispatch
            Start-Sleep -Milliseconds 10
        }
        Assert-CommandTest ($child.HasExited -and $child.ExitCode -eq 0) 'Independent PowerShell control client failed.'
    } finally { $child.Dispose() }
} finally {
    if ($idle) { $idle.Dispose() }
    Close-PrismCommandServer -Server $server
}

try {
    [void](Send-PrismCommand -ChannelId $channel -Request @{action='status'} -ConnectTimeoutMs 150)
    throw 'A disposed server accepted a request.'
} catch {
    Assert-CommandTest ($_.Exception.GetBaseException() -is [CodexPrism.CommandUnavailableException]) 'An unavailable listener must report a typed connection error.'
}
'PASS: independent PowerShell client, current-user ACL, nonblocking GUI polling, stalled-client eviction, Unicode, bounded framing, error replies, disconnect recovery and offline detection.'
