param(
    [string]$Executable = 'src-tauri\target\release\fedorawin.exe',
    [int]$TargetIdleMb = 100,
    [int]$HardLimitMb = 300,
    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# The existing rounded MiB numbers are for reporting, not the pass/fail decision.
function Test-WorkingSetBudget {
    param([int64]$Bytes, [int]$LimitMb)
    return ($Bytes -lt ([int64]$LimitMb * 1MB))
}

# A reused parent PID must not adopt a process created before that parent.
function Select-LifetimeTree {
    param([object[]]$Rows, [int]$RootProcessId, [datetime]$RootStarted)
    $root = @($Rows | Where-Object { $_.ProcessId -eq $RootProcessId })
    if ($root.Count -ne 1 -or -not $root[0].CreationDate -or
        [Math]::Abs(($root[0].CreationDate - $RootStarted).TotalMilliseconds) -gt 1) {
        throw 'Root process lifetime could not be verified.'
    }
    $members = @{}
    $members[$RootProcessId] = $root[0].CreationDate
    do {
        $before = $members.Count
        foreach ($row in $Rows) {
            $id = [int]$row.ProcessId
            $parent = [int]$row.ParentProcessId
            if (-not $members.ContainsKey($id) -and $members.ContainsKey($parent) -and
                $row.CreationDate -and $row.CreationDate -ge $members[$parent]) {
                $members[$id] = $row.CreationDate
            }
        }
    } while ($members.Count -ne $before)
    return $members
}

function Get-ProcessTreeIds {
    param([int]$RootProcessId, [datetime]$RootStarted)
    $rows = @(Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId, CreationDate)
    return (Select-LifetimeTree -Rows $rows -RootProcessId $RootProcessId -RootStarted $RootStarted)
}

# Runs without a FedoraWin executable or touching the Windows desktop.
if ($SelfTest) {
    [int64]$limit = 300 * 1MB
    if (-not (Test-WorkingSetBudget -Bytes ($limit - 1) -LimitMb 300)) {
        throw 'The byte immediately below the memory ceiling must pass.'
    }
    if (Test-WorkingSetBudget -Bytes $limit -LimitMb 300) {
        throw 'An exact memory ceiling sample must fail.'
    }
    if (Test-WorkingSetBudget -Bytes ($limit + 1) -LimitMb 300) {
        throw 'A sample above the memory ceiling must fail.'
    }
    $t = [datetime]'2027-01-01T00:00:00'
    $rows = @(
        [pscustomobject]@{ ProcessId = 10; ParentProcessId = 1; CreationDate = $t }
        [pscustomobject]@{ ProcessId = 20; ParentProcessId = 10; CreationDate = $t.AddSeconds(-1) }
        [pscustomobject]@{ ProcessId = 21; ParentProcessId = 20; CreationDate = $t.AddSeconds(1) }
        [pscustomobject]@{ ProcessId = 30; ParentProcessId = 10; CreationDate = $t.AddSeconds(1) }
        [pscustomobject]@{ ProcessId = 31; ParentProcessId = 30; CreationDate = $t.AddSeconds(2) }
    )
    $members = Select-LifetimeTree -Rows $rows -RootProcessId 10 -RootStarted $t
    if ($members.Count -ne 3 -or $members.ContainsKey(20) -or $members.ContainsKey(21) -or -not $members.ContainsKey(31)) {
        throw 'Reused parent PID admitted an unrelated process or lost a valid descendant.'
    }
    Write-Host 'Memory budget boundary and process lifetime tests passed.'
    return
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$evidencePath = Join-Path $repoRoot 'memory-budget.json'
$exe = if ([IO.Path]::IsPathRooted($Executable)) { $Executable } else { Join-Path $repoRoot $Executable }
if (-not (Test-Path -LiteralPath $exe)) { throw "FedoraWin executable not found at $exe" }

function Get-TreeWorkingSetMb {
    param([Parameter(Mandatory)][int]$RootProcessId, [datetime]$RootStarted)
    $members = Get-ProcessTreeIds -RootProcessId $RootProcessId -RootStarted $RootStarted
    $ids = @($members.Keys)
    [int64]$bytes = 0
    [int]$alive = 0
    foreach ($id in $ids) {
        try {
            $process = Get-Process -Id $id -ErrorAction Stop
            if ([Math]::Abs(($process.StartTime - $members[$id]).TotalMilliseconds) -gt 1) {
                throw 'Process lifetime changed during memory sampling.'
            }
            $bytes += [int64]$process.WorkingSet64
            $alive++
        } catch {
            throw "Incomplete memory sample for PID $id`: $_"
        }
    }
    [pscustomobject]@{ Bytes = $bytes; Megabytes = [Math]::Ceiling($bytes / 1MB); ProcessCount = $alive; ProcessIds = $ids }
}

# Explorer remains the Windows shell. FedoraWin may reserve desktop work area and
# present shell surfaces, but a beta candidate must never replace/restart Explorer.
$explorerBefore = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
if ($explorerBefore.Count -eq 0) { throw 'Explorer is not running before the FedoraWin smoke test; preservation cannot be verified.' }
Write-Host ("Explorer baseline PID(s): {0}" -f ($explorerBefore -join ', '))

$env:FEDORAWIN_CAPTURE_VIEW = 'panel'
$env:FEDORAWIN_CAPTURE_MODE = ''
$env:FEDORAWIN_CAPTURE_THEME = 'dark'
$process = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
$rootStarted = $process.StartTime
$runtimeChecksPassed = $false
$preservedExplorer = @()

try {
    Start-Sleep -Seconds 3
    $samples = @()
    1..6 | ForEach-Object {
        if ($process.HasExited) { throw "FedoraWin exited during the memory smoke test with code $($process.ExitCode)." }
        $sample = Get-TreeWorkingSetMb -RootProcessId $process.Id -RootStarted $rootStarted
        $samples += $sample
        Write-Host ("MEMORY sample {0}: {1} MB across {2} processes" -f $_, $sample.Megabytes, $sample.ProcessCount)
        if ($_ -eq 1) {
            foreach ($id in $sample.ProcessIds) {
                try {
                    $item = Get-Process -Id $id -ErrorAction Stop
                    Write-Host ("MEMORY process: {0} pid={1} workingSet={2} MB" -f $item.ProcessName, $id, [Math]::Ceiling($item.WorkingSet64 / 1MB))
                } catch {}
            }
        }
        Start-Sleep -Milliseconds 350
    }

    $explorerAfter = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    $preservedExplorer = @($explorerBefore | Where-Object { $explorerAfter -contains $_ })
    if ($preservedExplorer.Count -eq 0) { throw 'FedoraWin did not preserve any pre-existing Explorer process during the runtime smoke test.' }
    Write-Host ("Explorer preservation verified for PID(s): {0}" -f ($preservedExplorer -join ', '))

    $peak = ($samples | Measure-Object -Property Megabytes -Maximum).Maximum
    [int64]$peakBytes = ($samples | Measure-Object -Property Bytes -Maximum).Maximum
    $withinHardLimit = Test-WorkingSetBudget -Bytes $peakBytes -LimitMb $HardLimitMb
    # Use the median of the final three samples as the idle estimate. A WebView2
    # utility process can appear/disappear between snapshots, so the final sample
    # alone is too sensitive to one short-lived child-process transition.
    $idleSamples = @(
        $samples |
            Select-Object -Last 3 |
            ForEach-Object { [int]$_.Megabytes } |
            Sort-Object
    )
    $idle = $idleSamples[[int][Math]::Floor($idleSamples.Count / 2)]
    $processCount = ($samples | Measure-Object -Property ProcessCount -Maximum).Maximum
    Write-Host ("FedoraWin idle working set (median of final {0} samples): {1} MB" -f $idleSamples.Count, $idle)
    Write-Host "FedoraWin sampled peak: $peak MB"
    Write-Host "Target idle budget: ~$TargetIdleMb MB"
    Write-Host "Hard memory ceiling: strictly below $HardLimitMb MiB (sampled peak: $peakBytes bytes)"

    [ordered]@{
        idle_working_set_mb = $idle
        idle_sample_count = $idleSamples.Count
        idle_samples_mb = $idleSamples
        sampled_peak_mb = $peak
        sampled_peak_bytes = $peakBytes
        sampled_working_set_bytes = @($samples | ForEach-Object { $_.Bytes })
        process_count_peak = $processCount
        target_idle_mb = $TargetIdleMb
        hard_limit_mb = $HardLimitMb
        hard_limit_bytes = [int64]$HardLimitMb * 1MB
        within_hard_limit = $withinHardLimit
        explorer_preserved = $true
        explorer_baseline_pids = $explorerBefore
        explorer_preserved_pids = $preservedExplorer
        explorer_preserved_after_shutdown = $false
        explorer_preserved_after_shutdown_pids = @()
    } | ConvertTo-Json | Set-Content -LiteralPath $evidencePath -Encoding UTF8

    if (-not $withinHardLimit) { throw "FedoraWin reached or exceeded the $HardLimitMb MiB hard memory ceiling (sampled peak: $peakBytes bytes)." }
    if ($idle -gt ($TargetIdleMb + 50)) { Write-Warning "FedoraWin is above the ~$TargetIdleMb MB idle target ($idle MB). The build is under the hard ceiling but needs further trimming." }
    $runtimeChecksPassed = $true
} finally {
    # Only terminate the launched process object, never arbitrary PID descendants.
    # Independent guardians must be allowed to perform their rollback.
    if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
    Remove-Item Env:FEDORAWIN_CAPTURE_VIEW -ErrorAction SilentlyContinue
    Remove-Item Env:FEDORAWIN_CAPTURE_MODE -ErrorAction SilentlyContinue
    Remove-Item Env:FEDORAWIN_CAPTURE_THEME -ErrorAction SilentlyContinue

    if ($runtimeChecksPassed) {
        # Re-check after FedoraWin teardown. Persist this separately from the live
        # check so release evidence cannot imply shutdown safety without proving it.
        Start-Sleep -Milliseconds 500
        $explorerAfterShutdown = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
        $preservedAfterShutdown = @($explorerBefore | Where-Object { $explorerAfterShutdown -contains $_ })
        if ($preservedAfterShutdown.Count -eq 0) { throw 'FedoraWin shutdown did not preserve any pre-existing Explorer process.' }

        $evidence = Get-Content -LiteralPath $evidencePath -Raw | ConvertFrom-Json
        $evidence.explorer_preserved_after_shutdown = $true
        $evidence.explorer_preserved_after_shutdown_pids = @($preservedAfterShutdown)
        $evidence | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $evidencePath -Encoding UTF8
        Write-Host ("Explorer shutdown preservation verified for PID(s): {0}" -f ($preservedAfterShutdown -join ', '))
    }
}
