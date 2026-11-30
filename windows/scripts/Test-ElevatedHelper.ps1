[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$helperScript = [IO.Path]::Combine($PSScriptRoot, 'Caelestia-ElevatedHelper.ps1')
$originalModulePath = $env:PSModulePath
try { . $helperScript } finally { $env:PSModulePath = $originalModulePath }

$script:assertions = 0
function Assert($Condition, [string]$Message) {
    $script:assertions++
    if (-not $Condition) { throw $Message }
}
function Assert-Refused([scriptblock]$Block, [string]$Pattern) {
    $errorText = ''
    try { & $Block | Out-Null } catch { $errorText = $_.Exception.Message }
    Assert ($errorText -match $Pattern) "Expected refusal '$Pattern', got '$errorText'."
}

# The parser check covers defaults, validators and the order of entry
# statements without invoking the installer, uninstaller or Task Scheduler.
$modulePathLock = '$env:PSModulePath = [IO.Path]::Combine($PSHOME, ''Modules'')'
foreach ($name in @('Caelestia-ElevatedHelper.ps1', 'Install-CaelestiaRelease.ps1', 'Uninstall-Caelestia.ps1')) {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        ([IO.Path]::Combine($PSScriptRoot, $name)), [ref]$tokens, [ref]$errors)
    Assert ($errors.Count -eq 0) "$name did not parse."
    $parameterCode = $ast.ParamBlock.Find({
        param($node)
        $node -is [Management.Automation.Language.CommandAst] -or
            $node -is [Management.Automation.Language.ScriptBlockExpressionAst]
    }, $true)
    Assert ($null -eq $parameterCode) "$name can run a command during parameter binding."
    $statements = $ast.EndBlock.Statements
    if ($name -eq 'Install-CaelestiaRelease.ps1') {
        $guard = $statements[0]
        Assert ($guard -is [Management.Automation.Language.IfStatementAst] -and
            $guard.Clauses[0].Item1.Extent.Text -ceq '$DeployProtected' -and
            $guard.Clauses[0].Item2.Statements[0].Extent.Text -ceq $modulePathLock) `
            'Protected release installation must restrict module autoload before any command.'
    } elseif ($name -eq 'Uninstall-Caelestia.ps1') {
        Assert ($statements[0].Extent.Text -ceq '$previousModulePath = $env:PSModulePath' -and
            $statements[1].Extent.Text -ceq $modulePathLock) `
            'Uninstall must restrict module autoload before resolving the installation.'
    } else {
        Assert ($statements[0].Extent.Text -ceq $modulePathLock) `
            'The helper must restrict module autoload in its first statement.'
    }
}

$sid = 'S-1-5-21-1-2-3-1001'
$otherSid = 'S-1-5-21-1-2-3-1002'
$adminDacl = 'D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;BU)'
function New-Descriptor([string]$Sddl) {
    return [Security.AccessControl.RawSecurityDescriptor]::new($Sddl)
}
Assert (Test-CaelestiaProtectedDescriptor (New-Descriptor "O:BAG:BA$adminDacl")) 'Protected NTFS ACL was refused.'
Assert (-not (Test-CaelestiaProtectedDescriptor (New-Descriptor "O:${sid}G:BA$adminDacl"))) 'Medium owner can change an ACL.'
Assert (-not (Test-CaelestiaProtectedDescriptor (New-Descriptor 'O:BAG:BAD:NO_ACCESS_CONTROL'))) 'Null DACL was accepted.'
foreach ($writeGrant in @('DCLC', 'WD', 'DC', 'SD', 'WO', 'GW', 'GA', '0x100', '0x10')) {
    Assert (-not (Test-CaelestiaProtectedDescriptor (New-Descriptor "O:BAG:BA$adminDacl(A;;$writeGrant;;;$otherSid)"))) `
        "An unrelated non-admin SID got the $writeGrant write or replacement grant."
}
Assert (Test-CaelestiaProtectedDescriptor (New-Descriptor "O:BAG:BA$adminDacl(A;OICIIO;GA;;;CO)")) `
    'An inherit-only ACE was applied to the current object.'

# An isolated path walk with synthetic ACLs. No mount, ACL change, or task
# registration is needed to model a fully protected deployment.
& {
    $checked = [Collections.Generic.List[string]]::new()
    $root = 'P:\'
    $parent = 'P:\Protected'
    $runtime = 'P:\Protected\Release'
    $checkout = [pscustomobject]@{ Value = $false }
    $descriptors = @{
        $root = New-Descriptor "O:BAG:BA$adminDacl(A;OICIIO;0x1301bf;;;AU)(A;;0x4;;;AU)"
        $parent = New-Descriptor "O:BAG:BA$adminDacl(A;;0x2;;;AU)"
    }
    function Assert-CaelestiaProtectedVolume($Path) { Assert ($Path -eq $root) 'Wrong volume checked.' }
    function Get-Item { param($LiteralPath, [switch]$Force, $ErrorAction) [pscustomobject]@{ PSIsContainer = $true; Attributes = 0 } }
    function Get-CaelestiaProtectedAcl($Path, $Directory) {
        $checked.Add($Path)
        if ($descriptors.ContainsKey($Path)) { return $descriptors[$Path] }
        return New-Descriptor "O:BAG:BA$adminDacl"
    }
    function Test-Path { param($LiteralPath) return $checkout.Value -and $LiteralPath -eq "$parent\.git" }
    Assert-CaelestiaProtectedDirectory $runtime
    Assert (($checked -join '|') -eq "$root|$parent|$runtime") 'Protected path did not validate every ancestor, root first.'
    foreach ($path in @($root, $parent)) {
        $allowed = $descriptors[$path]
        foreach ($unsafeAce in @('(A;CI;0x4;;;AU)', '(A;OI;0x4;;;AU)', '(A;;0x44;;;AU)',
            '(A;;0x10004;;;AU)', '(A;;0x40004;;;AU)')) {
            $descriptors[$path] = New-Descriptor "O:BAG:BA$adminDacl$unsafeAce"
            Assert-Refused { Assert-CaelestiaProtectedDirectory $runtime } 'administrator-only'
        }
        $descriptors[$path] = New-Descriptor "O:${sid}G:BA$adminDacl(A;;0x4;;;AU)"
        Assert-Refused { Assert-CaelestiaProtectedDirectory $runtime } 'administrator-only'
        $descriptors[$path] = $allowed
    }
    foreach ($createGrant in @('0x2', '0x4')) {
        $descriptors[$runtime] = New-Descriptor "O:BAG:BA$adminDacl(A;;$createGrant;;;AU)"
        Assert-Refused { Assert-CaelestiaProtectedDirectory $runtime } 'administrator-only'
    }
    $descriptors.Remove($runtime)
    $checkout.Value = $true
    Assert-Refused { Assert-CaelestiaProtectedDirectory $runtime } 'Git checkout'
    Assert-Refused { Assert-CaelestiaProtectedDirectory "$parent\release.staging-7" } 'staging'
    Assert-Refused { Assert-CaelestiaProtectedDirectory "$runtime\" } 'canonical'
    Assert-Refused { Assert-CaelestiaProtectedDirectory "$parent\%TEMP%\Release" } 'absolute local'
    Assert-Refused { Assert-CaelestiaProtectedDirectory '\\server\share\release' } 'absolute local'
    function Get-Item { param($LiteralPath, [switch]$Force, $ErrorAction)
        [pscustomobject]@{ PSIsContainer = $true; Attributes = [IO.FileAttributes]::ReparsePoint }
    }
    Assert-Refused { Assert-CaelestiaProtectedDirectory $runtime } 'link'
}

$fixtureRoot = Join-Path ([IO.Path]::GetTempPath()) ('ceh-' + [guid]::NewGuid().ToString('N'))
$runtime = Join-Path $fixtureRoot 'Caelestia & fixture'
$profile = Join-Path $fixtureRoot 'profile'
[IO.Directory]::CreateDirectory($runtime) | Out-Null
[IO.Directory]::CreateDirectory($profile) | Out-Null
try {
    # An empty user-writable module path is enough to verify that the helper
    # discards the inherited path. Dot-sourcing avoids all task operations.
    $moduleFixture = [IO.Path]::Combine($fixtureRoot, 'modules')
    $null = [IO.Directory]::CreateDirectory($moduleFixture)
    $probe = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (($env:PSModulePath -split ';') -notcontains $env:CAELESTIA_TEST_MODULE_PATH) {
    throw 'The fresh PowerShell process did not inherit the fixture module path.'
}
. $env:CAELESTIA_TEST_HELPER_SCRIPT
if ($env:PSModulePath -cne [IO.Path]::Combine($PSHOME, 'Modules')) {
    throw 'The elevated helper did not discard the fixture module path.'
}
if (-not (Get-Item -LiteralPath $env:CAELESTIA_TEST_MODULE_PATH).PSIsContainer) {
    throw 'The inbox Get-Item cmdlet did not load.'
}
$descriptor = [Security.AccessControl.RawSecurityDescriptor]::new('O:BAG:BAD:P(A;;FA;;;BA)(A;;0x4;;;AU)')
if (-not (Test-CaelestiaProtectedDescriptor $descriptor -Ancestor) -or
    (Test-CaelestiaProtectedDescriptor $descriptor)) {
    throw 'Inbox PowerShell did not distinguish the ancestor and runtime ACLs.'
}
'@
    $childInfo = [Diagnostics.ProcessStartInfo]::new(
        [IO.Path]::Combine([Environment]::SystemDirectory, 'WindowsPowerShell\v1.0\powershell.exe'))
    $childInfo.Arguments = '-NoLogo -NoProfile -NonInteractive -EncodedCommand ' +
        [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($probe))
    $childInfo.UseShellExecute = $false
    $childInfo.CreateNoWindow = $true
    $childInfo.EnvironmentVariables['PSModulePath'] = $moduleFixture
    $childInfo.EnvironmentVariables['CAELESTIA_TEST_MODULE_PATH'] = $moduleFixture
    $childInfo.EnvironmentVariables['CAELESTIA_TEST_HELPER_SCRIPT'] = $helperScript
    $child = [Diagnostics.Process]::Start($childInfo)
    try {
        $child.WaitForExit()
        Assert ($child.ExitCode -eq 0) "Inbox PowerShell module path probe exited with $($child.ExitCode)."
    } finally { $child.Dispose() }

    [IO.File]::WriteAllText((Join-Path $profile 'keep'), 'profile')
    [IO.File]::WriteAllText((Join-Path $runtime 'Caelestia-ElevatedHelper.ps1'), 'inert')
    [IO.File]::WriteAllText((Join-Path $runtime 'caelestia-elevated-helper.exe'), 'inert')
    [IO.File]::WriteAllText((Join-Path $runtime 'install.json'), (@{
        product = 'caelestia-windows'; version = 1; prefix = $runtime; protectedDeployment = 1
    } | ConvertTo-Json))
    # No real ACL changes. Set the simulated volume/ACL boundary only.
    function Assert-CaelestiaProtectedDirectory($Path) { Assert ($Path -eq $runtime) 'Unexpected runtime path.' }
    $fixture = [pscustomobject]@{ Task = $null; Sid = $sid; FolderQueries = 0; Runs = 0; Stops = 0; Deletes = 0
        Registers = 0; Prompts = 0; UnsafeFile = ''; FailDelete = $false; BadTaskSecurity = $false }
    function Get-CaelestiaProtectedAcl($Path, $Directory) {
        if ([IO.Path]::GetFileName($Path) -eq $fixture.UnsafeFile) {
            return New-Descriptor "O:BAG:BA$adminDacl(A;;0x2;;;BU)"
        }
        return New-Descriptor "O:BAG:BA$adminDacl"
    }
    function Enter-CaelestiaElevatedTaskLock {
        return [Threading.Mutex]::new($true) # fixture-only unnamed mutex
    }
    $folder = [pscustomobject]@{ Fixture = $fixture }
    $folder | Add-Member ScriptMethod GetTask {
        param($Name)
        if ($Name -cne 'Caelestia-ElevatedHelper') { throw 'Unexpected task lookup.' }
        if (-not $this.Fixture.Task) { throw [Runtime.InteropServices.COMException]::new('not found', 0x80070002) }
        return $this.Fixture.Task
    }
    $folder | Add-Member ScriptMethod RegisterTask {
        param($Name, $Definition, $Flags, $User, $Password, $LogonType, $Sddl)
        $state = $this.Fixture
        Assert ($Name -ceq 'Caelestia-ElevatedHelper' -and $Flags -eq 18 -and $User -ceq $state.Sid -and
            $null -eq $Password -and $LogonType -eq 3) 'Wrong registered task name, flags or credentials.'
        Assert ($Sddl -ceq "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$User)") 'Medium task principal did not get read/run only.'
        $state.Registers++
        $task = [pscustomobject]@{ Xml = $Definition; Security = $Sddl; Enabled = $false; State = 3; Fixture = $state }
        $task | Add-Member ScriptMethod GetSecurityDescriptor {
            param($Flags)
            Assert ($Flags -eq 7) 'Expected the task owner, group and DACL.'
            if ($this.Fixture.BadTaskSecurity) {
                Assert (-not $this.Enabled) 'Unverified task was enabled.'
                throw 'Fixture task security readback failure.'
            }
            return $this.Security
        }
        $task | Add-Member ScriptMethod RunEx {
            param($Arguments, $Flags, $Session, $User)
            Assert ($null -eq $Arguments -and $Flags -eq 4 -and $Session -eq 7 -and $null -eq $User) `
                'Trigger changed the task arguments, principal or session.'
            $this.Fixture.Runs++
        }
        $task | Add-Member ScriptMethod Stop {
            param($Flags)
            Assert ($Flags -eq 0 -and -not $this.Enabled) 'Unenrollment must first disable new runs.'
            $this.Fixture.Stops++
        }
        $state.Task = $task
        return $task
    }
    $folder | Add-Member ScriptMethod DeleteTask {
        param($Name, $Flags)
        if ($this.Fixture.FailDelete) { throw 'Fixture task deletion failure.' }
        Assert ($Name -ceq 'Caelestia-ElevatedHelper' -and $Flags -eq 0) 'Wrong task removal.'
        Assert ([IO.File]::Exists((Join-Path $runtime 'qs.exe'))) 'Payload moved before task deletion.'
        $this.Fixture.Deletes++
        $this.Fixture.Task = $null
    }
    function Get-CaelestiaElevatedTaskFolder { $fixture.FolderQueries++; return $folder }
    function Request-CaelestiaElevatedTaskChange($Path, $Operation, $User) {
        Assert ($Path -eq (Join-Path $runtime 'Caelestia-ElevatedHelper.ps1') -and $User -ceq $sid -and
            $Operation -in @('Enable', 'Disable')) 'UAC handoff changed path, account, or action.'
        $fixture.Prompts++
    }

    Assert-Refused { Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true } 'requires qs.exe'
    Assert ($fixture.FolderQueries -eq 0) 'Missing qs.exe still reached the scheduler.'
    [IO.File]::WriteAllText((Join-Path $runtime 'qs.exe'), 'inert sibling')
    $stagingMarker = Join-Path $runtime '.caelestia-staging.json'
    [IO.File]::WriteAllText($stagingMarker, '{}')
    Assert-Refused { Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true } 'staging'
    [IO.File]::Delete($stagingMarker)
    foreach ($file in @('qs.exe', 'caelestia-elevated-helper.exe', 'Caelestia-ElevatedHelper.ps1')) {
        $fixture.UnsafeFile = $file
        Assert-Refused { Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true } 'administrator-only'
    }
    $fixture.UnsafeFile = ''
    $status = Invoke-CaelestiaElevatedTaskOperation Status $runtime $sid $false
    Assert ($status.eligible -and -not $status.enrolled) 'Fresh protected deployment is not eligible and off.'
    Invoke-CaelestiaElevatedTaskOperation Trigger $runtime $sid $false $false 7
    Assert ($fixture.Runs -eq 0 -and $fixture.Prompts -eq 0) 'Startup without enrollment was not a silent no-op.'
    Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $false
    Assert ($fixture.Prompts -eq 1 -and $fixture.Registers -eq 0) 'Medium request wrote the task without elevation.'
    Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true
    Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true
    Assert ($fixture.Registers -eq 1) 'Enrollment was not idempotent.'
    $xml = [xml]$fixture.Task.Xml
    Assert ($xml.Task.Principals.Principal.UserId -eq $sid -and $xml.Task.Actions.Exec.WorkingDirectory -eq $runtime -and
        $xml.Task.Actions.Exec.Command -eq (Join-Path $runtime 'caelestia-elevated-helper.exe') -and
        $null -eq $xml.Task.Actions.Exec.Arguments -and $null -eq $xml.Task.Triggers -and
        $xml.Task.Settings.MultipleInstancesPolicy -eq 'StopExisting' -and $xml.Task.Settings.ExecutionTimeLimit -eq 'PT0S' -and
        $xml.Task.Settings.Enabled -ceq 'false' -and $fixture.Task.Enabled) `
        'Task XML does not implement a direct, argument-free, on-demand restart.'
    Invoke-CaelestiaElevatedTaskOperation Trigger $runtime $otherSid $false $false 7
    Invoke-CaelestiaElevatedTaskOperation Trigger $runtime $sid $false $false 0
    $fixture.Task.State = 4
    Invoke-CaelestiaElevatedTaskOperation Trigger $runtime $sid $false $true 7
    Assert ($fixture.Runs -eq 0) 'Other principals, noninteractive sessions, or already-running reloads triggered the helper.'
    Invoke-CaelestiaElevatedTaskOperation Trigger $runtime $sid $false $false 7
    Assert ($fixture.Runs -eq 1 -and $fixture.Prompts -eq 1) 'Crash restart did not trigger without a UAC request.'
    $original = $fixture.Task.Security
    $fixture.Task.Security = "O:BAG:BA$adminDacl(A;;GW;;;$sid)"
    Invoke-CaelestiaElevatedTaskOperation Trigger $runtime $sid $false $false 7
    Assert ($fixture.Runs -eq 1) 'A writable task was triggered.'
    $fixture.Task.Security = $original
    Invoke-CaelestiaElevatedTaskOperation Disable $runtime $otherSid $true
    Assert ($fixture.Deletes -eq 0) 'Another account removed the enrollment.'
    Invoke-CaelestiaElevatedTaskOperation Disable $runtime $sid $false
    Assert ($fixture.Prompts -eq 2) 'Medium request did not ask for elevation to remove the task.'
    Invoke-CaelestiaElevatedTaskOperation Disable $runtime $sid $true
    Assert ($fixture.Deletes -eq 1 -and $fixture.Stops -eq 1) 'Disable did not stop and delete the task.'
    $fixture.BadTaskSecurity = $true
    Assert-Refused { Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true } 'Fixture task security readback failure'
    Assert ($fixture.Deletes -eq 2 -and -not $fixture.Task) 'Failed readback left the task registered.'
    $fixture.BadTaskSecurity = $false
    Invoke-CaelestiaElevatedTaskOperation Enable $runtime $sid $true
    $fixture.FailDelete = $true
    Assert-Refused { Remove-CaelestiaProtectedDeployment $runtime $otherSid $true } 'Fixture task deletion failure'
    Assert ([IO.Directory]::Exists($runtime)) 'Failed cleanup discarded the deployment.'
    $fixture.FailDelete = $false
    Remove-CaelestiaProtectedDeployment $runtime $otherSid $true
    Assert ($fixture.Deletes -eq 3 -and -not [IO.Directory]::Exists($runtime) -and
        [IO.File]::ReadAllText((Join-Path $profile 'keep')) -ceq 'profile') `
        'Protected uninstall failed to remove its enrollment and payload while preserving the profile.'
} finally {
    if ([IO.Directory]::Exists($fixtureRoot)) { [IO.Directory]::Delete($fixtureRoot, $true) }
}
Write-Output "Elevated helper fixtures passed: $script:assertions assertions. No real scheduler or elevation calls."
