[CmdletBinding()]
param(
    [ValidateSet('Status', 'Enable', 'Disable', 'Trigger')][string]$Action = 'Status',
    [ValidatePattern('^S-1-[0-9-]+$')][string]$ExpectedSid,
    [switch]$SkipIfRunning
)

# -NoProfile does not prevent cmdlet autoload from user-writable directories.
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')

# This file is deliberately self-contained. Only its protected installed copy
# is used for the elevation handoff; no profile, PATH lookup or dot-source is
# part of that handoff. The scheduled action runs the native helper directly.
function Test-CaelestiaProtectedDescriptor($Descriptor, [switch]$Ancestor) {
    $trusted = @('S-1-5-18', 'S-1-5-32-544',
        'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464') # TrustedInstaller
    $inheritanceFlags = [int][Security.AccessControl.AceFlags]::ContainerInherit -bor [int][Security.AccessControl.AceFlags]::ObjectInherit
    if (-not $Descriptor.Owner -or $Descriptor.Owner.Value -notin $trusted -or
        $null -eq $Descriptor.DiscretionaryAcl) { return $false }
    foreach ($ace in $Descriptor.DiscretionaryAcl) {
        if ([int]$ace.AceFlags -band [int][Security.AccessControl.AceFlags]::InheritOnly) { continue }
        if ($ace.AceType -eq [Security.AccessControl.AceType]::AccessDenied) { continue }
        if ($ace.AceType -ne [Security.AccessControl.AceType]::AccessAllowed) { return $false }
        # Generic write/all, DELETE, WRITE_DAC, WRITE_OWNER, write data, append
        # (add subdirectory), write EA/attributes and DELETE_CHILD. Any grant to
        # an untrusted SID is a refusal, even if another ACE might deny it.
        $writeMask = 0x500D0156
        if ($Ancestor -and -not ([int]$ace.AceFlags -band $inheritanceFlags)) {
            # Creating new siblings cannot alter an existing protected child.
            # The exception never applies to the runtime or to inheriting ACEs.
            $writeMask = $writeMask -band (-bnot 0x6)
        }
        if (($ace.AccessMask -band $writeMask) -and $ace.SecurityIdentifier.Value -notin $trusted) {
            return $false
        }
    }
    return $true
}

function Get-CaelestiaProtectedAcl([string]$Path, [bool]$Directory) {
    $acl = if ($PSVersionTable.PSEdition -eq 'Desktop') {
        if ($Directory) { [IO.Directory]::GetAccessControl($Path) } else { [IO.File]::GetAccessControl($Path) }
    } elseif ($Directory) {
        [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($Path))
    } else {
        [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($Path))
    }
    return [Security.AccessControl.RawSecurityDescriptor]::new($acl.GetSecurityDescriptorBinaryForm(), 0)
}

function Assert-CaelestiaProtectedItem([string]$Path, [bool]$Directory, [switch]$Ancestor) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -ne $Directory -or ([int]$item.Attributes -band [int][IO.FileAttributes]::ReparsePoint)) {
        throw "Elevated window support refuses a link or unexpected file type: $Path"
    }
    if (-not (Test-CaelestiaProtectedDescriptor (Get-CaelestiaProtectedAcl $Path $Directory) -Ancestor:($Directory -and $Ancestor))) {
        throw "Elevated window support requires administrator-only writes and ownership: $Path"
    }
}

function Assert-CaelestiaProtectedVolume([string]$Root) {
    $drive = [IO.DriveInfo]::new($Root)
    if ($drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -ne 'NTFS') {
        throw 'Elevated window support requires a fixed local NTFS volume.'
    }
    # Resolve a real volume mount point, not a SUBST or network drive alias.
    $mountvol = [IO.Path]::Combine([Environment]::SystemDirectory, 'mountvol.exe')
    $name = (& $mountvol $Root /L | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $name -notmatch '^\\\\\?\\Volume\{[a-f0-9-]{36}\}\\$') {
        throw 'Elevated window support requires a volume mount point, not a mapped drive alias.'
    }
}

function Assert-CaelestiaProtectedDirectory([string]$Directory) {
    # The drive colon is allowed, nowhere else. Percent is rejected because
    # Task Scheduler expands environment strings in actions.
    if ($Directory -notmatch '^[A-Za-z]:\\[^\\]' -or $Directory.Substring(3) -match '[/%:"<>|?*\x00-\x1f]') {
        throw 'Elevated window support requires an absolute local installation path.'
    }
    $full = [IO.Path]::GetFullPath($Directory)
    if ($full -ne $Directory -or $full.EndsWith('\') -or $full.Substring(3) -match '(?:[ .](?:\\|$)|\\\\)') {
        throw 'Elevated window support requires a canonical local installation path.'
    }
    if ($full -match '(?i)(?:^|\\)(?:\.git|\.local|build|staging|stage|staging-[^\\]+|[^\\]+\.staging-[^\\]+)(?:\\|$)') {
        throw 'Elevated window support is unavailable in a developer build or staging directory.'
    }
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    if ($localAppData -and ($full -eq $localAppData -or
        $full.StartsWith($localAppData + '\', [StringComparison]::OrdinalIgnoreCase))) {
        throw 'Elevated window support is unavailable in a per-user LocalAppData install.'
    }
    $root = [IO.Path]::GetPathRoot($full)
    Assert-CaelestiaProtectedVolume $root
    # Traverse root first and refuse unsafe ancestors before opening children.
    # Only ancestors can grant non-inheriting rights to create new entries.
    $current = $root
    Assert-CaelestiaProtectedItem $current $true -Ancestor
    foreach ($part in $full.Substring($root.Length).Split('\')) {
        $current = [IO.Path]::Combine($current, $part)
        Assert-CaelestiaProtectedItem $current $true -Ancestor:($current -ne $full)
        if (Test-Path -LiteralPath ([IO.Path]::Combine($current, '.git'))) {
            throw 'Elevated window support is unavailable inside a Git checkout.'
        }
    }
}

function Assert-CaelestiaProtectedDeployment([string]$Runtime, [switch]$ManagementOnly) {
    Assert-CaelestiaProtectedDirectory $Runtime
    if (Test-Path -LiteralPath ([IO.Path]::Combine($Runtime, '.caelestia-staging.json'))) {
        throw 'Elevated window support is unavailable in a staging directory.'
    }
    Assert-CaelestiaProtectedItem ([IO.Path]::Combine($Runtime, 'Caelestia-ElevatedHelper.ps1')) $false
    $recordPath = [IO.Path]::Combine($Runtime, 'install.json')
    Assert-CaelestiaProtectedItem $recordPath $false
    $record = [IO.File]::ReadAllText($recordPath) | ConvertFrom-Json -ErrorAction Stop
    if ($record.product -cne 'caelestia-windows' -or $record.version -ne 1 -or
        $record.protectedDeployment -ne 1 -or $record.prefix -ne $Runtime -or $record.installRoot) {
        throw 'Use an administrator-provisioned Caelestia deployment. Developer and per-user installs cannot enroll the helper.'
    }
    if ($ManagementOnly) { return }
    foreach ($name in @('qs.exe', 'caelestia-elevated-helper.exe')) {
        $path = [IO.Path]::Combine($Runtime, $name)
        if (-not [IO.File]::Exists($path)) { throw "Elevated window support requires $name beside its sibling executable." }
        Assert-CaelestiaProtectedItem $path $false
    }
    foreach ($dll in [IO.Directory]::EnumerateFiles($Runtime, '*.dll')) {
        Assert-CaelestiaProtectedItem $dll $false
    }
}

function Assert-CaelestiaProtectedTree([string]$Directory) {
    foreach ($item in Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop) {
        Assert-CaelestiaProtectedItem $item.FullName $item.PSIsContainer
        if ($item.PSIsContainer) { Assert-CaelestiaProtectedTree $item.FullName }
    }
}

function New-CaelestiaElevatedTaskXml([string]$Runtime, [string]$Sid) {
    $command = [Security.SecurityElement]::Escape([IO.Path]::Combine($Runtime, 'caelestia-elevated-helper.exe'))
    $workingDirectory = [Security.SecurityElement]::Escape($Runtime)
    $user = [Security.SecurityElement]::Escape($Sid)
    return @"
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Optional Caelestia elevated-window hotkeys and tiling.</Description></RegistrationInfo>
  <Principals><Principal id="InteractiveUser"><UserId>$user</UserId><LogonType>InteractiveToken</LogonType><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>StopExisting</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>false</Enabled>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
  </Settings>
  <Actions Context="InteractiveUser"><Exec><Command>$command</Command><WorkingDirectory>$workingDirectory</WorkingDirectory></Exec></Actions>
</Task>
"@
}

function Get-CaelestiaElevatedTaskFolder {
    $service = New-Object -ComObject 'Schedule.Service' -ErrorAction Stop
    $service.Connect()
    return $service.GetFolder('\')
}

function Test-CaelestiaSchedulerError($ErrorRecord, [int]$Code) {
    for ($exception = $ErrorRecord.Exception; $exception; $exception = $exception.InnerException) {
        if ($exception.HResult -eq $Code) { return $true }
    }
    return $false
}

function Get-CaelestiaElevatedTask($Folder) {
    try { return $Folder.GetTask('Caelestia-ElevatedHelper') }
    catch {
        if (-not (Test-CaelestiaSchedulerError $_ 0x80070002)) { throw }
    }
}

function Test-CaelestiaElevatedTask($Task, [string]$Runtime, [string]$Sid) {
    if (-not $Task) { return $false }
    $xml = [xml]$Task.Xml
    $principal = @($xml.Task.Principals.Principal)
    $actions = $xml.Task.Actions
    $action = $actions.Exec
    return ($principal.Count -eq 1 -and [string]$principal[0].UserId -ceq $Sid -and
        $principal[0].LogonType -ceq 'InteractiveToken' -and $principal[0].RunLevel -ceq 'HighestAvailable' -and
        $actions.ChildNodes.Count -eq 1 -and $action.Command -eq [IO.Path]::Combine($Runtime, 'caelestia-elevated-helper.exe') -and
        $action.WorkingDirectory -eq $Runtime -and -not $action.Arguments -and
        (-not $xml.Task.Triggers -or $xml.Task.Triggers.ChildNodes.Count -eq 0))
}

function Test-CaelestiaElevatedTaskSecurity($Task) {
    return (Test-CaelestiaProtectedDescriptor ([Security.AccessControl.RawSecurityDescriptor]::new(
        [string]$Task.GetSecurityDescriptor(7))))
}

function Test-CaelestiaSplitAdministrator {
    $whoami = [IO.Path]::Combine([Environment]::SystemDirectory, 'whoami.exe')
    # Includes the deny-only Administrators SID in a split administrator's
    # Medium token. Do not offer alternate administrator credentials.
    $groups = & $whoami /groups /fo csv /nh
    return ($LASTEXITCODE -eq 0 -and [bool]($groups -match '"S-1-5-32-544"'))
}

function Request-CaelestiaElevatedTaskChange([string]$ScriptPath, [string]$Operation, [string]$Sid) {
    if (-not (Test-CaelestiaSplitAdministrator)) {
        throw 'Elevated window support requires the interactive account to be a local administrator.'
    }
    $inbox = [IO.Path]::Combine([Environment]::SystemDirectory, 'WindowsPowerShell\v1.0\powershell.exe')
    $arguments = '-NoLogo -NoProfile -NonInteractive -File "' + $ScriptPath + '" -Action ' + $Operation + ' -ExpectedSid ' + $Sid
    $child = Start-Process -FilePath $inbox -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru -Wait `
        -WorkingDirectory ([Environment]::SystemDirectory) -ErrorAction Stop
    try {
        if ($child.ExitCode -ne 0) {
            throw 'The elevated task change failed. Use the same administrator account and check Task Scheduler.'
        }
    } finally { $child.Dispose() }
}

function Invoke-CaelestiaElevatedTaskOperation([string]$Operation, [string]$Runtime, [string]$Sid,
    [bool]$Administrator, [bool]$SkipRunning = $false, [int]$Session = 0) {
    # Do not even query Scheduler on ordinary shell startup or UI refresh.
    $deploymentFailure = ''
    if ($Operation -eq 'Uninstall') {
        if (-not $Administrator) { throw 'Quit the shell, then run the protected uninstaller as an administrator.' }
        Assert-CaelestiaProtectedDeployment $Runtime -ManagementOnly
    } elseif ($Operation -ne 'Disable') {
        try { Assert-CaelestiaProtectedDeployment $Runtime }
        catch {
            if ($Operation -eq 'Trigger') { return }
            if ($Operation -ne 'Status') { throw }
            $deploymentFailure = $_.Exception.Message
            try { Assert-CaelestiaProtectedDeployment $Runtime -ManagementOnly }
            catch {
                return [ordered]@{ eligible = $false; enrolled = $false; message = $deploymentFailure }
            }
        }
    }
    $folder = Get-CaelestiaElevatedTaskFolder
    $task = Get-CaelestiaElevatedTask $folder
    if ($task -and $Operation -eq 'Uninstall') {
        # An administrator removing the payload must not leave a task for
        # another account pointing at the deleted deployment.
        $Sid = [string]([xml]$task.Xml).Task.Principals.Principal.UserId
    }
    $ownsTask = Test-CaelestiaElevatedTask $task $Runtime $Sid
    if ($task -and $Operation -eq 'Uninstall' -and -not $ownsTask) {
        $expectedHelper = [IO.Path]::Combine($Runtime, 'caelestia-elevated-helper.exe')
        if ($expectedHelper -in @(([xml]$task.Xml).Task.Actions.Exec.Command)) {
            throw 'An unexpected task action points at this deployment. Remove it in Task Scheduler before uninstalling.'
        }
    }
    if ($Operation -eq 'Status') {
        $safeTask = $ownsTask -and (Test-CaelestiaElevatedTaskSecurity $task)
        $message = if ($task -and -not $ownsTask) { 'The task name is in use by a different deployment or account.' }
            elseif ($ownsTask -and -not $safeTask) { 'Task permissions are unsafe. Remove the task before enabling again.' }
            elseif ($ownsTask -and -not $task.Enabled) { 'The enrolled task is disabled in Task Scheduler. Remove it before enabling again.' }
            else { $deploymentFailure }
        return [ordered]@{ eligible = (-not $deploymentFailure -and (-not $task -or $ownsTask)); enrolled = $ownsTask; message = $message }
    }
    if ($Operation -eq 'Trigger') {
        if ($ownsTask -and $task.Enabled -and $Session -gt 0 -and (-not $SkipRunning -or $task.State -ne 4) -and
            (Test-CaelestiaElevatedTaskSecurity $task)) {
            # TASK_RUN_USE_SESSION_ID. The backend also verifies same session.
            $null = $task.RunEx($null, 4, $Session, $null)
        }
        return
    }
    if ($Operation -in @('Disable', 'Uninstall')) {
        if (-not $ownsTask) { return }
        if ($Administrator) {
            $task.Enabled = $false
            try { $task.Stop(0) }
            catch { if (-not (Test-CaelestiaSchedulerError $_ 0x8004130B)) { throw } }
            $folder.DeleteTask('Caelestia-ElevatedHelper', 0)
            return
        }
        Assert-CaelestiaProtectedDeployment $Runtime -ManagementOnly
    } elseif ($task) {
        if ($ownsTask -and $task.Enabled -and (Test-CaelestiaElevatedTaskSecurity $task)) { return }
        throw 'Caelestia-ElevatedHelper already exists. Remove the old enrollment before enabling.'
    } elseif ($Administrator) {
        # TASK_CREATE | TASK_DONT_ADD_PRINCIPAL_ACE. Explicit ownership prevents
        # the user's Medium token from changing the task action or security.
        # The interactive account gets read/run only, no write or delete.
        $sddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$Sid)"
        $created = $folder.RegisterTask('Caelestia-ElevatedHelper',
            (New-CaelestiaElevatedTaskXml $Runtime $Sid), 18, $Sid, $null, 3, $sddl)
        try {
            if (-not (Test-CaelestiaElevatedTask $created $Runtime $Sid) -or -not (Test-CaelestiaElevatedTaskSecurity $created)) {
                throw 'Task Scheduler did not preserve the requested enrollment settings.'
            }
            # No on-demand grant is usable until the task and its ACL pass
            # readback. A readback failure leaves the task disabled.
            $created.Enabled = $true
        } catch {
            $folder.DeleteTask('Caelestia-ElevatedHelper', 0)
            throw
        }
        return
    }
    Request-CaelestiaElevatedTaskChange ([IO.Path]::Combine($Runtime, 'Caelestia-ElevatedHelper.ps1')) $Operation $Sid
}

function Enter-CaelestiaElevatedTaskLock {
    $mutex = [Threading.Mutex]::new($false, 'Global\Caelestia-ElevatedHelper-Maintenance')
    try {
        try { $acquired = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $acquired = $true }
        if (-not $acquired) { throw 'Another elevated helper change is in progress.' }
        return $mutex
    } catch {
        $mutex.Dispose()
        throw
    }
}

function Remove-CaelestiaProtectedDeployment([string]$Runtime, [string]$Sid, [bool]$Administrator) {
    if (-not $Administrator) { throw 'Quit the shell, then run the protected uninstaller as an administrator.' }
    $helperLock = Enter-CaelestiaElevatedTaskLock
    try {
        Assert-CaelestiaProtectedDeployment $Runtime -ManagementOnly
        Assert-CaelestiaProtectedTree $Runtime
        Invoke-CaelestiaElevatedTaskOperation 'Uninstall' $Runtime $Sid $Administrator
        # Same protected parent, never a profile or user-writable tombstone.
        $tombstone = $Runtime + '.uninstall-' + [guid]::NewGuid().ToString('N')
        [IO.Directory]::Move($Runtime, $tombstone)
        Remove-Item -LiteralPath $tombstone -Recurse -Force -ErrorAction Stop
    } finally {
        $helperLock.ReleaseMutex()
        $helperLock.Dispose()
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $sid = $identity.User.Value
        $administrator = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($ExpectedSid -and ($sid -cne $ExpectedSid -or -not $administrator)) {
            throw 'Approve the request using the same interactive administrator account. No task was changed.'
        }
        $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
        $lock = $null
        try {
            if ($Action -eq 'Enable' -and $session -le 0) {
                throw 'Enroll from the interactive desktop session, not a service or remote shell.'
            }
            if ($administrator -and $Action -in @('Enable', 'Disable')) {
                $lock = Enter-CaelestiaElevatedTaskLock
            }
            $result = Invoke-CaelestiaElevatedTaskOperation $Action $PSScriptRoot $sid $administrator `
                $SkipIfRunning.IsPresent $session
        } finally {
            if ($lock) { $lock.ReleaseMutex(); $lock.Dispose() }
        }
        if ($Action -eq 'Status') {
            if ($result.eligible -and -not $result.enrolled -and
                ($session -le 0 -or (-not $administrator -and -not (Test-CaelestiaSplitAdministrator)))) {
                $result.eligible = $false
                $result.message = 'Elevated window support requires an interactive local administrator account.'
            }
            $result | ConvertTo-Json -Compress
        }
        if ($Action -eq 'Enable' -and -not $ExpectedSid) {
            Invoke-CaelestiaElevatedTaskOperation 'Trigger' $PSScriptRoot $sid $administrator $true $session
        }
        exit 0
    } catch {
        if ($Action -eq 'Trigger') { return }  # never block or fail shell startup
        [Console]::Error.WriteLine($_.Exception.Message)
        exit 1
    }
}
