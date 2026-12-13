[CmdletBinding()]
param(
    [ValidateSet('Status', 'Enable', 'Disable', 'Uninstall')][string]$Action = 'Status',
    [ValidatePattern('^S-1-[0-9-]+$')][string]$ExpectedSid
)

# -NoProfile does not prevent cmdlet autoload from user-writable directories.
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')

$script:AdminTaskName = 'Caelestia-AdminHelper'

function Assert-CaelestiaAdminRuntime([string]$Runtime) {
    if ($Runtime -notmatch '^[A-Za-z]:\\[^\\]' -or $Runtime.Substring(3) -match '[/%:"<>|?*\x00-\x1f]') {
        throw 'Admin helper requires an absolute local installation path.'
    }
    $full = [IO.Path]::GetFullPath($Runtime)
    if ($full -ne $Runtime -or $full.EndsWith('\') -or $full.Substring(3) -match '(?:[ .](?:\\|$)|\\\\)') {
        throw 'Admin helper requires a canonical local installation path.'
    }
    $dirItem = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    if (-not $dirItem.PSIsContainer -or ([int]$dirItem.Attributes -band [int][IO.FileAttributes]::ReparsePoint)) {
        throw 'Admin helper refuses a reparse point or non-directory runtime path.'
    }
    foreach ($name in @('caelestia-admin-helper.exe', 'caelestia-admin.exe', 'Caelestia-AdminHelper.ps1')) {
        $file = [IO.Path]::Combine($full, $name)
        if (-not [IO.File]::Exists($file)) {
            throw "Admin helper requires $name in the installation directory."
        }
        $item = Get-Item -LiteralPath $file -Force -ErrorAction Stop
        if ($item.PSIsContainer -or ([int]$item.Attributes -band [int][IO.FileAttributes]::ReparsePoint)) {
            throw "Admin helper refuses a link or directory at $file."
        }
    }
}

function New-CaelestiaAdminTaskXml([string]$Runtime, [string]$Sid) {
    $command = [Security.SecurityElement]::Escape([IO.Path]::Combine($Runtime, 'caelestia-admin-helper.exe'))
    $workingDirectory = [Security.SecurityElement]::Escape($Runtime)
    $user = [Security.SecurityElement]::Escape($Sid)
    return @"
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Opt-in Caelestia admin helper for scoped elevated approvals.</Description></RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$user</UserId>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="InteractiveUser">
      <UserId>$user</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
  </Settings>
  <Actions Context="InteractiveUser">
    <Exec>
      <Command>$command</Command>
      <WorkingDirectory>$workingDirectory</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@
}

function Get-CaelestiaAdminTaskFolder {
    $service = New-Object -ComObject 'Schedule.Service' -ErrorAction Stop
    $service.Connect()
    return $service.GetFolder('\')
}

function Test-CaelestiaAdminSchedulerError($ErrorRecord, [int]$Code) {
    for ($exception = $ErrorRecord.Exception; $exception; $exception = $exception.InnerException) {
        if ($exception.HResult -eq $Code) { return $true }
    }
    return $false
}

function Get-CaelestiaAdminTask($Folder) {
    try { return $Folder.GetTask($script:AdminTaskName) }
    catch {
        if (-not (Test-CaelestiaAdminSchedulerError $_ 0x80070002)) { throw }
    }
}

function Resolve-CaelestiaUserSid([string]$Value) {
    if (-not $Value) { return '' }
    if ($Value -match '^S-1-[0-9-]+$') { return $Value }
    try {
        return ([Security.Principal.NTAccount]::new($Value).Translate([Security.Principal.SecurityIdentifier]).Value)
    } catch {
        return ''
    }
}

function Test-CaelestiaAdminTask($Task, [string]$Runtime, [string]$Sid) {
    if (-not $Task) { return $false }
    $xml = [xml]$Task.Xml
    $principal = @($xml.Task.Principals.Principal)
    $actions = $xml.Task.Actions
    $action = $actions.Exec
    $triggers = @($xml.Task.Triggers.LogonTrigger)
    $principalSid = if ($principal.Count -eq 1) { Resolve-CaelestiaUserSid ([string]$principal[0].UserId) } else { '' }
    $triggerSid = if ($triggers.Count -eq 1) { Resolve-CaelestiaUserSid ([string]$triggers[0].UserId) } else { '' }
    return ($principal.Count -eq 1 -and $principalSid -ceq $Sid -and
        $principal[0].LogonType -ceq 'InteractiveToken' -and $principal[0].RunLevel -ceq 'HighestAvailable' -and
        $triggers.Count -eq 1 -and $triggerSid -ceq $Sid -and
        $actions.ChildNodes.Count -eq 1 -and
        $action.Command -eq [IO.Path]::Combine($Runtime, 'caelestia-admin-helper.exe') -and
        $action.WorkingDirectory -eq $Runtime -and -not $action.Arguments)
}

function Test-CaelestiaAdminSplitAdministrator {
    $whoami = [IO.Path]::Combine([Environment]::SystemDirectory, 'whoami.exe')
    $groups = & $whoami /groups /fo csv /nh
    return ($LASTEXITCODE -eq 0 -and [bool]($groups -match '"S-1-5-32-544"'))
}

function Stop-CaelestiaAdminHelperProcess([string]$Runtime) {
    $expected = [IO.Path]::Combine($Runtime, 'caelestia-admin-helper.exe')
    foreach ($proc in @(Get-Process -Name 'caelestia-admin-helper' -ErrorAction SilentlyContinue)) {
        try {
            if ($proc.Path -and $proc.Path -ieq $expected) {
                $proc.Kill()
                $null = $proc.WaitForExit(3000)
            }
        } catch {}
    }
}

function Request-CaelestiaAdminTaskChange([string]$ScriptPath, [string]$Operation, [string]$Sid) {
    if (-not (Test-CaelestiaAdminSplitAdministrator)) {
        throw 'Admin helper requires the interactive account to be a local administrator.'
    }
    $inbox = [IO.Path]::Combine([Environment]::SystemDirectory, 'WindowsPowerShell\v1.0\powershell.exe')
    $arguments = '-NoLogo -NoProfile -NonInteractive -File "' + $ScriptPath + '" -Action ' + $Operation + ' -ExpectedSid ' + $Sid
    $child = Start-Process -FilePath $inbox -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru -Wait `
        -WorkingDirectory ([Environment]::SystemDirectory) -ErrorAction Stop
    try {
        if ($child.ExitCode -ne 0) {
            throw 'The elevated task change failed. Approve UAC with the same administrator account and retry.'
        }
    } finally { $child.Dispose() }
}

function Invoke-CaelestiaAdminTaskOperation([string]$Operation, [string]$Runtime, [string]$Sid,
    [bool]$Administrator, [int]$Session = 0) {
    $runtimeError = ''
    if ($Operation -ne 'Disable' -and $Operation -ne 'Uninstall') {
        try { Assert-CaelestiaAdminRuntime $Runtime }
        catch {
            if ($Operation -ne 'Status') { throw }
            $runtimeError = $_.Exception.Message
        }
    }

    $folder = Get-CaelestiaAdminTaskFolder
    $task = Get-CaelestiaAdminTask $folder
    $ownsTask = Test-CaelestiaAdminTask $task $Runtime $Sid

    if ($Operation -eq 'Status') {
        $running = $false
        if ($task -and $task.State -eq 4) { $running = $true }
        if (-not $running) {
            $running = @(Get-Process -Name 'caelestia-admin-helper' -ErrorAction SilentlyContinue).Count -gt 0
        }
        $message = if ($task -and -not $ownsTask) { 'The scheduled task Caelestia-AdminHelper belongs to another path or account.' }
            elseif ($ownsTask -and -not $task.Enabled) { 'The scheduled task is disabled in Task Scheduler.' }
            else { $runtimeError }
        return [ordered]@{
            eligible = (-not $runtimeError -and (-not $task -or $ownsTask))
            enrolled = ($ownsTask -and $task.Enabled)
            running = $running
            message = $message
        }
    }

    if ($Operation -in @('Disable', 'Uninstall')) {
        if (-not $task) {
            Stop-CaelestiaAdminHelperProcess $Runtime
            return
        }
        if (-not $ownsTask -and $Operation -eq 'Uninstall') { return }
        if ($Administrator) {
            try { $task.Enabled = $false } catch {}
            try { $task.Stop(0) }
            catch { if (-not (Test-CaelestiaAdminSchedulerError $_ 0x8004130B)) { throw } }
            $folder.DeleteTask($script:AdminTaskName, 0)
            Stop-CaelestiaAdminHelperProcess $Runtime
            return
        }
        Request-CaelestiaAdminTaskChange ([IO.Path]::Combine($Runtime, 'Caelestia-AdminHelper.ps1')) $Operation $Sid
        return
    }

    # Enable
    if ($Administrator) {
        if ($task -and -not $ownsTask) {
            throw 'Caelestia-AdminHelper already exists for another path or account. Remove it in Task Scheduler first.'
        }
        $sddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$Sid)"
        $created = $folder.RegisterTask($script:AdminTaskName,
            (New-CaelestiaAdminTaskXml $Runtime $Sid), 6, $Sid, $null, 3, $sddl)
        if (-not (Test-CaelestiaAdminTask $created $Runtime $Sid)) {
            $folder.DeleteTask($script:AdminTaskName, 0)
            throw 'Task Scheduler did not preserve the requested Caelestia-AdminHelper task settings.'
        }
        if ($Session -gt 0) {
            try { $null = $created.RunEx($null, 4, $Session, $null) } catch {}
        }
        return
    }

    Request-CaelestiaAdminTaskChange ([IO.Path]::Combine($Runtime, 'Caelestia-AdminHelper.ps1')) 'Enable' $Sid
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $sid = $identity.User.Value
        $administrator = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($ExpectedSid -and ($sid -cne $ExpectedSid -or -not $administrator)) {
            throw 'Approve the request using the same interactive administrator account.'
        }
        $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
        $result = Invoke-CaelestiaAdminTaskOperation $Action $PSScriptRoot $sid $administrator $session
        if ($Action -eq 'Status') {
            if ($result.eligible -and -not $result.enrolled -and
                ($session -le 0 -or (-not $administrator -and -not (Test-CaelestiaAdminSplitAdministrator)))) {
                $result.eligible = $false
                $result.message = 'Admin helper requires an interactive local administrator account.'
            }
            $result | ConvertTo-Json -Compress
        }
        exit 0
    } catch {
        [Console]::Error.WriteLine($_.Exception.Message)
        exit 1
    }
}
