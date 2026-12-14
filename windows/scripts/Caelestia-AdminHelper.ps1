[CmdletBinding()]
param(
    [ValidateSet('Status', 'Enable', 'Disable', 'Uninstall')][string]$Action = 'Status',
    [ValidatePattern('^S-1-[0-9-]+$')][string]$ExpectedSid
)

# -NoProfile does not prevent cmdlet autoload from user-writable directories.
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')

$script:AdminTaskName = 'Caelestia-AdminHelper'
$script:ProtectedAdminRoot = [IO.Path]::Combine(
    [Environment]::GetFolderPath('CommonApplicationData'), 'Caelestia\admin-helper')
$script:ProtectedAdminLogDir = [IO.Path]::Combine($script:ProtectedAdminRoot, 'logs')
$script:ProtectedAdminSids = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')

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

function Assert-CaelestiaProtectedAdminItem([string]$Path, [bool]$ExpectDirectory, [switch]$Ancestor) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ([bool]$item.PSIsContainer -ne $ExpectDirectory) {
        throw "Protected admin helper path type mismatch: $Path"
    }
    if ([int]$item.Attributes -band [int][IO.FileAttributes]::ReparsePoint) {
        throw "Admin helper refuses a reparse point at $Path."
    }
    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    $ownerSid = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($ownerSid -notin $script:ProtectedAdminSids) {
        throw "Protected admin helper path $Path is not owned by SYSTEM or Administrators."
    }
    $forbidden = [int]([Security.AccessControl.FileSystemRights]::Write -bor
        [Security.AccessControl.FileSystemRights]::Delete -bor
        [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
        [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
        [Security.AccessControl.FileSystemRights]::TakeOwnership)
    foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { continue }
        if ($rule.IdentityReference.Value -in $script:ProtectedAdminSids) { continue }
        if ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
        $rights = [int]$rule.FileSystemRights
        if ($Ancestor) {
            # ProgramData allows non-admin CreateDirectories/AppendData; only disallow deleting/modifying existing children or permissions.
            $ancestorForbidden = [int]([Security.AccessControl.FileSystemRights]::Delete -bor
                [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
                [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
                [Security.AccessControl.FileSystemRights]::TakeOwnership)
            if (($rights -band $ancestorForbidden) -ne 0) {
                throw "Ancestor directory $Path grants unsafe permissions to $($rule.IdentityReference.Value)."
            }
        } elseif (($rights -band $forbidden) -ne 0) {
            throw "Protected admin helper path $Path grants write/modify access to $($rule.IdentityReference.Value)."
        }
    }
}

function Assert-CaelestiaProtectedAdminDeployment([string]$ProtectedRoot) {
    $full = [IO.Path]::GetFullPath($ProtectedRoot)
    if ($full -ne $ProtectedRoot -or $full.EndsWith('\')) {
        throw 'Protected admin helper root must be a canonical path.'
    }
    $root = [IO.Path]::GetPathRoot($full)
    $current = $root
    Assert-CaelestiaProtectedAdminItem $current $true -Ancestor
    foreach ($part in $full.Substring($root.Length).Split('\')) {
        $current = [IO.Path]::Combine($current, $part)
        Assert-CaelestiaProtectedAdminItem $current $true -Ancestor:($current -ne $full)
    }
    $exe = [IO.Path]::Combine($full, 'caelestia-admin-helper.exe')
    if (-not [IO.File]::Exists($exe)) {
        throw "Protected admin helper executable is missing: $exe"
    }
    Assert-CaelestiaProtectedAdminItem $exe $false
    $logDir = [IO.Path]::Combine($full, 'logs')
    if ([IO.Directory]::Exists($logDir)) {
        Assert-CaelestiaProtectedAdminItem $logDir $true
    }
}

function New-CaelestiaProtectedDirectorySecurity([string]$OwnerSid, [bool]$AllowExecute) {
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
    $acl.SetGroup([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
    $acl.SetAccessRuleProtection($true, $false)
    $inherit = [Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit
    $prop = [Security.AccessControl.PropagationFlags]::None
    $allow = [Security.AccessControl.AccessControlType]::Allow
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.SecurityIdentifier]'S-1-5-18',
        [Security.AccessControl.FileSystemRights]::FullControl, $inherit, $prop, $allow)))
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.SecurityIdentifier]'S-1-5-32-544',
        [Security.AccessControl.FileSystemRights]::FullControl, $inherit, $prop, $allow)))
    $userRights = if ($AllowExecute) {
        [Security.AccessControl.FileSystemRights]::ReadAndExecute
    } else {
        [Security.AccessControl.FileSystemRights]::Read
    }
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.SecurityIdentifier]$OwnerSid, $userRights, $inherit, $prop, $allow)))
    return $acl
}

function Assert-CaelestiaProtectedAncestors([string]$TargetDirectory) {
    $full = [IO.Path]::GetFullPath($TargetDirectory)
    $root = [IO.Path]::GetPathRoot($full)
    $current = $root
    Assert-CaelestiaProtectedAdminItem $current $true -Ancestor
    $parent = [IO.Path]::GetDirectoryName($full)
    if ($parent -and $parent.Length -gt $root.Length) {
        foreach ($part in $parent.Substring($root.Length).Split('\')) {
            $current = [IO.Path]::Combine($current, $part)
            Assert-CaelestiaProtectedAdminItem $current $true -Ancestor
        }
    }
}

function Ensure-CaelestiaProtectedDirectory([string]$Path, [string]$OwnerSid, [bool]$AllowExecute) {
    if ([IO.Directory]::Exists($Path) -or [IO.File]::Exists($Path)) {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if (-not $item.PSIsContainer -or ([int]$item.Attributes -band [int][IO.FileAttributes]::ReparsePoint)) {
            throw "Refusing pre-existing non-directory or reparse point at $Path. Delete it and retry Enable."
        }
        $existingAcl = Get-Acl -LiteralPath $Path -ErrorAction Stop
        $existingOwner = $existingAcl.GetOwner([Security.Principal.SecurityIdentifier]).Value
        if ($existingOwner -notin $script:ProtectedAdminSids) {
            throw "Refusing pre-existing directory $Path owned by $existingOwner (must be owned by SYSTEM or BUILTIN\Administrators). Delete it and retry Enable."
        }
        Assert-CaelestiaProtectedAdminItem $Path $true
        return
    }
    $acl = New-CaelestiaProtectedDirectorySecurity $OwnerSid $AllowExecute
    if ([IO.Directory].GetMethod('CreateDirectory', [type[]]@([string], [Security.AccessControl.DirectorySecurity]))) {
        $null = [IO.Directory]::CreateDirectory($Path, $acl)
    } else {
        $extType = [type]::GetType('System.IO.FileSystemAclExtensions, System.IO.FileSystem.AccessControl', $false)
        if ($extType -and $extType.GetMethod('CreateDirectory', [type[]]@([Security.AccessControl.DirectorySecurity], [string]))) {
            $null = $extType::CreateDirectory($acl, $Path)
        } else {
            $null = New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop
            Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
        }
    }
    Assert-CaelestiaProtectedAdminItem $Path $true
}

function Install-CaelestiaProtectedAdminBinary([string]$SourceRuntime, [string]$ProtectedRoot, [string]$OwnerSid) {
    $parent = [IO.Path]::GetDirectoryName($ProtectedRoot)
    $logDir = [IO.Path]::Combine($ProtectedRoot, 'logs')
    Assert-CaelestiaProtectedAncestors $parent
    Ensure-CaelestiaProtectedDirectory $parent $OwnerSid $true
    Ensure-CaelestiaProtectedDirectory $ProtectedRoot $OwnerSid $true
    Ensure-CaelestiaProtectedDirectory $logDir $OwnerSid $false

    $srcExe = [IO.Path]::Combine($SourceRuntime, 'caelestia-admin-helper.exe')
    $dstExe = [IO.Path]::Combine($ProtectedRoot, 'caelestia-admin-helper.exe')
    Stop-CaelestiaAdminHelperProcess $ProtectedRoot
    Stop-CaelestiaAdminHelperProcess $SourceRuntime
    Copy-Item -LiteralPath $srcExe -Destination $dstExe -Force -ErrorAction Stop

    $fileAcl = New-Object Security.AccessControl.FileSecurity
    $fileAcl.SetOwner([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
    $fileAcl.SetGroup([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
    $fileAcl.SetAccessRuleProtection($true, $false)
    $allow = [Security.AccessControl.AccessControlType]::Allow
    $fileAcl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.SecurityIdentifier]'S-1-5-18', [Security.AccessControl.FileSystemRights]::FullControl, $allow)))
    $fileAcl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.SecurityIdentifier]'S-1-5-32-544', [Security.AccessControl.FileSystemRights]::FullControl, $allow)))
    $fileAcl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.SecurityIdentifier]$OwnerSid, [Security.AccessControl.FileSystemRights]::ReadAndExecute, $allow)))
    Set-Acl -LiteralPath $dstExe -AclObject $fileAcl -ErrorAction Stop
    Assert-CaelestiaProtectedAdminDeployment $ProtectedRoot
}

function New-CaelestiaAdminTaskXml([string]$ProtectedRoot, [string]$Sid) {
    $command = [Security.SecurityElement]::Escape([IO.Path]::Combine($ProtectedRoot, 'caelestia-admin-helper.exe'))
    $workingDirectory = [Security.SecurityElement]::Escape($ProtectedRoot)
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

function Test-CaelestiaAdminTask($Task, [string]$ProtectedRoot, [string]$Sid) {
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
        $action.Command -eq [IO.Path]::Combine($ProtectedRoot, 'caelestia-admin-helper.exe') -and
        $action.WorkingDirectory -eq $ProtectedRoot -and -not $action.Arguments)
}

function Test-CaelestiaAdminSplitAdministrator {
    $whoami = [IO.Path]::Combine([Environment]::SystemDirectory, 'whoami.exe')
    $groups = & $whoami /groups /fo csv /nh
    return ($LASTEXITCODE -eq 0 -and [bool]($groups -match '"S-1-5-32-544"'))
}

function Stop-CaelestiaAdminHelperProcess([string]$Directory) {
    $expected = [IO.Path]::Combine($Directory, 'caelestia-admin-helper.exe')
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
    [bool]$Administrator, [int]$Session = 0, [string]$ProtectedRoot = $script:ProtectedAdminRoot) {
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
    $ownsTask = Test-CaelestiaAdminTask $task $ProtectedRoot $Sid

    if ($Operation -eq 'Status') {
        $running = $false
        if ($task -and $task.State -eq 4) { $running = $true }
        if (-not $running) {
            $running = @(Get-Process -Name 'caelestia-admin-helper' -ErrorAction SilentlyContinue).Count -gt 0
        }
        $protectedError = ''
        if ($ownsTask) {
            try { Assert-CaelestiaProtectedAdminDeployment $ProtectedRoot }
            catch { $protectedError = $_.Exception.Message }
        }
        $message = if ($task -and -not $ownsTask) { 'The scheduled task Caelestia-AdminHelper belongs to another path or account.' }
            elseif ($protectedError) { $protectedError }
            elseif ($ownsTask -and -not $task.Enabled) { 'The scheduled task is disabled in Task Scheduler.' }
            else { $runtimeError }
        return [ordered]@{
            eligible = (-not $runtimeError -and (-not $task -or $ownsTask))
            enrolled = ($ownsTask -and $task.Enabled -and -not $protectedError)
            running = $running
            message = $message
        }
    }

    if ($Operation -in @('Disable', 'Uninstall')) {
        if (-not $task) {
            Stop-CaelestiaAdminHelperProcess $ProtectedRoot
            Stop-CaelestiaAdminHelperProcess $Runtime
            return
        }
        if (-not $ownsTask -and $Operation -eq 'Uninstall') { return }
        if ($Administrator) {
            try { $task.Enabled = $false } catch {}
            try { $task.Stop(0) }
            catch { if (-not (Test-CaelestiaAdminSchedulerError $_ 0x8004130B)) { throw } }
            $folder.DeleteTask($script:AdminTaskName, 0)
            Stop-CaelestiaAdminHelperProcess $ProtectedRoot
            Stop-CaelestiaAdminHelperProcess $Runtime
            if ($Operation -eq 'Uninstall') {
                $dstExe = [IO.Path]::Combine($ProtectedRoot, 'caelestia-admin-helper.exe')
                if ([IO.File]::Exists($dstExe)) {
                    Remove-Item -LiteralPath $dstExe -Force -ErrorAction SilentlyContinue
                }
            }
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
        Install-CaelestiaProtectedAdminBinary $Runtime $ProtectedRoot $Sid
        $sddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$Sid)"
        $created = $folder.RegisterTask($script:AdminTaskName,
            (New-CaelestiaAdminTaskXml $ProtectedRoot $Sid), 6, $Sid, $null, 3, $sddl)
        if (-not (Test-CaelestiaAdminTask $created $ProtectedRoot $Sid)) {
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
