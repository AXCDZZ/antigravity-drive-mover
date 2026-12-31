# Invoked only by run.py, in an isolated process with disposable profile roots.
param([string]$Scenario,[ValidateSet('zh','en')][string]$Language='en')
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$src=$env:ADM_SRC
$dst=$env:ADM_DST
$target=$env:ADM_OUTPUT
$kit="$dst\kit"
$commands="$kit\scripts"
$data="$env:USERPROFILE\.gemini\antigravity"
$state="$env:USERPROFILE\.antigravity-drive-mover"
function Assert-PlainFixture([string]$Path) {
    $p=[IO.DirectoryInfo]::new($Path)
    while ($p) {
        if (!$p.Exists -or $p.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unsafe fixture parent'}
        $p=$p.Parent
    }
}
if ($env:ADM_TOKEN -cnotmatch '^[0-9a-f]{16}$' -or
    [IO.Path]::GetFileName($src) -cne "adm-src-$env:ADM_TOKEN" -or
    [IO.Path]::GetFileName($dst) -cne "adm-dst-$env:ADM_TOKEN" -or
    $env:USERPROFILE -cne "$src\profile #1") {throw 'Refusing a real profile'}
foreach ($parent in @($src,$dst)) {
    Assert-PlainFixture $parent
    if ([IO.File]::ReadAllText("$parent\.fixture") -cne $env:ADM_TOKEN) {throw 'Bad fixture marker'}
}
Assert-PlainFixture $commands
Assert-PlainFixture $data
$full=[IO.Path]::GetFullPath($target)
if (!$full.StartsWith("$dst\",[StringComparison]::OrdinalIgnoreCase) -and
    !$full.StartsWith("$src\",[StringComparison]::OrdinalIgnoreCase)) {throw 'Outside fixture'}
$answers=[Collections.Generic.Queue[string]]::new()
if ($env:ADM_ANSWERS) {foreach ($a in $env:ADM_ANSWERS.Split('|')) { $answers.Enqueue($a) }}
function Read-Host([string]$Prompt) {
    if (!$answers.Count) {throw "Unexpected prompt $Prompt"}
    return $answers.Dequeue()
}
function Get-CimInstance {
    [CmdletBinding()]param([string]$ClassName,[string]$Filter)
    if ($ClassName -ne 'Win32_Process') {throw 'Unexpected process query'}
    if ($Scenario -eq 'cim-fail') {throw 'Fixture CIM failure'}
    if ($Scenario -eq 'running') { [pscustomobject]@{Name='Antigravity.exe';ProcessId=7} }
    if ($Scenario -eq 'server') { [pscustomobject]@{Name='language_server.exe';ProcessId=9;ExecutablePath=$null} }
}
try {
    switch ($Scenario) {
        'plan' { & "$commands\migrate.ps1" -Lang $Language -TargetRoot $target -CheckOnly }
        'move' { & "$commands\migrate.ps1" -Lang $Language -TargetRoot $target }
        'save' { & "$commands\cleanup.ps1" -Lang $Language }
        'return' { & "$commands\rollback.ps1" -Lang $Language }
        'resume' { & "$commands\recovery.ps1" -Lang $Language }
        'menu' { & "$commands\menu.ps1" -Lang $Language }
        'health' {
            $Lang=$Language
            . "$commands\common.ps1"
            . "$commands\transaction.ps1"
            . "$commands\health.ps1"
            Invoke-Exclusive -ReadOnly -Operation {Show-HealthCheck}
        }
        'guard' {
            $Lang=$Language
            . "$commands\common.ps1"
            foreach ($value in @('C:', 'C:\', '\\server\share', '..\other', 'C:\foo\..\data',
                    'C:\user\NUL.txt', 'C:\a:bad', 'C:\a*', "$src\dest", "$data\fake",
                    "$kit\store", "$dst\_antigravity_data\x", "$dst\_反重力底层数据\x")) {
                $rejected=$false
                try { Resolve-Workspace $value -Migration | Out-Null } catch { $rejected=$true }
                if (!$rejected) {throw "Accepted invalid path $value"}
            }
        }
        'low' {
            $Lang=$Language
            . "$commands\common.ps1"
            . "$commands\transaction.ps1"
            $facts=${function:Get-DriveFacts}
            function Get-DriveFacts([string]$Path) {
                $obj=& $facts $Path
                if (Test-Within $Path $dst) { $obj.Free=524288 }
                return $obj
            }
            Invoke-Exclusive -ReadOnly -Operation {Start-Move $target $true}
        }
        'lock' {
            $lock=[IO.File]::Open("$data\conversations\live.db",'Open','ReadWrite','None')
            try { & "$commands\migrate.ps1" -Lang $Language -TargetRoot $target }
            finally { $lock.Dispose() }
        }
        'deny' {
            $file="$data\conversations\live.db"
            $legacy=$PSVersionTable.PSVersion.Major -lt 6
            if ($legacy) {
                $acl=[IO.File]::GetAccessControl($file)
            } else {
                $acl=Get-Acl -LiteralPath $file
            }
            $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
            $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,'ReadData','Deny')
            [void]$acl.AddAccessRule($rule)
            if ($legacy) {[IO.File]::SetAccessControl($file,$acl)} else {Set-Acl -LiteralPath $file -AclObject $acl}
            try { & "$commands\migrate.ps1" -Lang $Language -TargetRoot $target -CheckOnly }
            finally {
                $acl.RemoveAccessRuleSpecific($rule)
                if ($legacy) {[IO.File]::SetAccessControl($file,$acl)} else {Set-Acl -LiteralPath $file -AclObject $acl}
            }
        }
        {$_ -in @('cim-fail','running','server')} { & "$commands\migrate.ps1" -Lang $Language -TargetRoot $target -CheckOnly }
        'rule' { & "$commands\install_rule.ps1" -Lang $Language -TargetRoot $target }
        'undo' { & "$commands\install_rule.ps1" -Lang $Language -Action Undo }
        'export' { & "$commands\archive_wrapper.ps1" -TargetRoot $target -Lang $Language }
        'full-export' { & "$commands\archive_wrapper.ps1" -TargetRoot $target -Lang $Language -IncludeUploads -IncludePreview }
        'blocked-target' {
            $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
            $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,'CreateDirectories','Deny')
            $legacy=$PSVersionTable.PSVersion.Major -lt 6
            if ($legacy) {$acl=[IO.Directory]::GetAccessControl($target)} else {$acl=Get-Acl -LiteralPath $target}
            $acl.AddAccessRule($rule)
            if ($legacy) {[IO.Directory]::SetAccessControl($target,$acl)} else {Set-Acl -LiteralPath $target -AclObject $acl}
            try { & "$commands\migrate.ps1" -Lang $Language -TargetRoot $target -CheckOnly }
            finally {
                $acl.RemoveAccessRuleSpecific($rule)
                if ($legacy) {[IO.Directory]::SetAccessControl($target,$acl)} else {Set-Acl -LiteralPath $target -AclObject $acl}
            }
        }
        'busy' {
            $guard=[IO.File]::Open("$state\writer.lock",'Open','ReadWrite','None')
            try { & "$commands\cleanup.ps1" -Lang $Language }
            finally {$guard.Dispose()}
        }
        'private' {
            $user=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            $allow=@($user,'S-1-5-18','S-1-5-32-544')
            foreach ($file in @($target,$state,"$target\live\brain\笔记.txt")) {
                if ($PSVersionTable.PSVersion.Major -ge 6) {$acl=Get-Acl -LiteralPath $file}
                elseif ([IO.File]::Exists($file)) {$acl=[IO.File]::GetAccessControl($file)}
                else {$acl=[IO.Directory]::GetAccessControl($file)}
                foreach($ace in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
                    if ($ace.AccessControlType -eq 'Allow' -and $allow -notcontains $ace.IdentityReference.Value) {
                        throw 'Fixture accessible by unexpected account'
                    }
                }
            }
        }
        default { throw "Unknown fixture $Scenario" }
    }
    if ($answers.Count) {throw "Unused answers $($answers.Count)"}
} catch {
    Write-Host $_.Exception.ToString()
    Write-Host $_.ScriptStackTrace
    exit 1
}
