#requires -Version 5.1
# Invoke only the caller's reviewed scanner definition, never artifact code.
function Invoke-CaelestiaReleasePrivacyScan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][IO.FileInfo[]]$Files,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$PrivateRoots,
        [Parameter(Mandatory)][string]$ScannerDefinition,
        [ValidateRange(1, 4)][int]$Jobs = [Math]::Min(4, [Math]::Max(2, [Environment]::ProcessorCount))
    )
    $ErrorActionPreference = 'Stop'
    if (-not $Files.Count) { return }
    $state = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $state.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
        'Get-ReleaseFilePrivacy', $ScannerDefinition))
    $pool = [RunspaceFactory]::CreateRunspacePool(1, $Jobs, $state, $Host)
    $queue = [Collections.Concurrent.ConcurrentQueue[object]]::new()
    for ($index = 0; $index -lt $Files.Count; $index++) {
        $queue.Enqueue([pscustomobject]@{
            Index = $index; Path = $Files[$index].FullName; Extension = $Files[$index].Extension
        })
    }
    $culture = [Threading.Thread]::CurrentThread.CurrentCulture.Name
    $uiCulture = [Threading.Thread]::CurrentThread.CurrentUICulture.Name
    $worker = {
        param($Queue, [string[]]$Roots, $Culture, $UiCulture)
        $ErrorActionPreference = 'Stop'
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Culture)
        [Threading.Thread]::CurrentThread.CurrentUICulture = [Globalization.CultureInfo]::GetCultureInfo($UiCulture)
        $item = $null
        while ($Queue.TryDequeue([ref]$item)) {
            $verdicts = @(Get-ReleaseFilePrivacy ([IO.File]::ReadAllBytes($item.Path)) $item.Extension $Roots)
            if ($verdicts.Count -ne 1 -or $verdicts[0].Sensitive -isnot [bool] -or
                $verdicts[0].GenericPath -isnot [bool]) {
                throw 'Release privacy worker did not return exactly one complete verdict.'
            }
            [pscustomobject]@{
                Index = $item.Index; Sensitive = $verdicts[0].Sensitive; GenericPath = $verdicts[0].GenericPath
            }
        }
    }
    $pending = [Collections.Generic.List[object]]::new()
    $workerCount = [Math]::Min($Jobs, $Files.Count)
    try {
        $pool.Open()
        for ($index = 0; $index -lt $workerCount; $index++) {
            $pipeline = [PowerShell]::Create()
            try {
                $pipeline.RunspacePool = $pool
                $null = $pipeline.AddScript($worker.ToString()).AddArgument($queue).
                    AddArgument($PrivateRoots).AddArgument($culture).AddArgument($uiCulture)
                $handle = $pipeline.BeginInvoke()
                $pending.Add([pscustomobject]@{ Pipeline = $pipeline; Handle = $handle })
            } catch {
                $pipeline.Dispose()
                throw
            }
        }
        $results = New-Object object[] $Files.Count
        $seen = New-Object bool[] $Files.Count
        $covered = 0
        foreach ($item in $pending) {
            $output = @($item.Pipeline.EndInvoke($item.Handle))
            if ($item.Pipeline.HadErrors) {
                throw 'Release privacy worker did not return exactly one complete verdict.'
            }
            foreach ($row in $output) {
                if ($null -eq $row -or $row.Index -isnot [int] -or $row.Index -lt 0 -or
                    $row.Index -ge $Files.Count -or $seen[$row.Index] -or
                    $row.Sensitive -isnot [bool] -or $row.GenericPath -isnot [bool]) {
                    throw 'Release privacy scan did not cover every file.'
                }
                $seen[$row.Index] = $true
                $covered++
                $results[$row.Index] = [pscustomobject]@{
                    FullName = $Files[$row.Index].FullName
                    Sensitive = $row.Sensitive
                    GenericPath = $row.GenericPath
                }
            }
            $item.Pipeline.Dispose()
        }
        $pending.Clear()
        if ($covered -ne $Files.Count -or @($results | Where-Object { $null -eq $_ }).Count) {
            throw 'Release privacy scan did not cover every file.'
        }
        # Return nothing until all workers and the complete input inventory pass.
        # Sensitive verdicts are data for the caller's unchanged vendor policy.
        $results
    } finally {
        try {
            foreach ($item in $pending) {
                try { $item.Pipeline.Stop() }
                catch { Write-Verbose 'Privacy worker cleanup reported an error after scan failure.' }
                finally { $item.Pipeline.Dispose() }
            }
        } finally { $pool.Dispose() }
    }
}
