# Shared code for PowerShell 5.1 and 7. Only load managed code shipped beside this file.
$ErrorActionPreference = 'Stop'
$script:ToolRoot = Split-Path -Parent $PSScriptRoot
$script:AgyDataRoot = [IO.Path]::Combine($env:USERPROFILE, '.gemini', 'antigravity')
$script:AgyRulesDir = [IO.Path]::Combine($env:USERPROFILE, '.gemini', 'config', 'rules')
$script:Store = [IO.Path]::Combine($env:USERPROFILE, '.antigravity-drive-mover')
$script:Journal = "$script:Store\transaction.json"
$script:Settings = "$script:Store\settings.json"
$script:MoveTargets = @('brain','conversations','scratch')
$script:Sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$script:Version = '1.1'
$script:Lang = if ($Lang -ieq 'en') { 'en' } else { 'zh' }
foreach ($unit in @('Storage','Sqlite')) {
    $name = if ($unit -eq 'Storage') { 'Disk' } else { 'Sqlite' }
    if (-not ("DriveMover.$name" -as [type])) { Add-Type -LiteralPath "$PSScriptRoot\$unit.cs" -ErrorAction Stop }
}

function Set-UiLang([string]$Value) {
    $script:Lang = if ($Value -ieq 'en') { 'en' } else { 'zh' }
}
function T([string]$Zh,[string]$En) { if ($script:Lang -eq 'en') {return $En}; return $Zh }
function Format-SizeMB([long]$Bytes) {
    if ($Bytes -ge 1GB) { return ("{0:N2} GiB" -f ($Bytes/1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N2} MiB" -f ($Bytes/1MB)) }
    return ("{0:N0} B" -f $Bytes)
}
function Ask-Exact([string]$Text,[string]$Word) {
    $answer = Read-Host "$Text [$Word]"
    if ($answer -cne $Word) { throw (T "已取消。若之前有未完成操作，请查看 [9]。" "Cancelled. For an earlier pending operation, see [9].") }
}
function Get-ObjectKind([string]$Path) { return [DriveMover.Disk]::Kind($Path) }
function Get-PlainId([string]$Path) { return [DriveMover.Disk]::Id($Path) }
function Assert-DirectoryId([string]$Path,[string]$Expected) {
    if (!$Expected -or (Get-PlainId $Path) -cne $Expected) {throw (T "目录或磁盘身份已变化，已停止。$Path" "Directory or volume identity changed. $Path")}
}
function Ensure-Store {
    if ((Get-ObjectKind $script:Store) -eq 'Missing') { [DriveMover.Disk]::Private($script:Store,$script:Sid) }
    [DriveMover.Disk]::RequireDir($script:Store)
}
function Invoke-Exclusive([scriptblock]$Operation,[switch]$ReadOnly) {
    $mutex = [Threading.Mutex]::new($false,("Local\AntigravityDriveMover-"+$script:Sid))
    $taken = $false
    $guard = $null
    try {
        try { $taken=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $taken=$true }
        if (!$taken) {throw (T '另一个迁盘助手正在操作，请稍后重试。' 'Another mover is active. Try again later.')}
        if (!$ReadOnly) {
            Ensure-Store
            $file="$script:Store\writer.lock"
            if ((Get-ObjectKind $file) -ne 'Missing') { [DriveMover.Disk]::AssertRegular($file) }
            $guard=[IO.File]::Open($file,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        }
        & $Operation
    } finally {
        if ($guard) { $guard.Dispose() }
        if ($taken) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
function Write-AtomicText([string]$Path,[string]$Text,[string]$Backup) {
    $parent=[IO.Path]::GetDirectoryName($Path)
    [DriveMover.Disk]::RequireDir($parent)
    $temp="$parent\.adm-$([guid]::NewGuid().ToString('N')).tmp"
    $bytes=[Text.UTF8Encoding]::new($false).GetBytes($Text)
    $s=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $s.Write($bytes,0,$bytes.Length); $s.Flush($true) } finally { $s.Dispose() }
    if ((Get-ObjectKind $Path) -eq 'Missing') { [DriveMover.Disk]::Move($temp,$Path) }
    else {
        [DriveMover.Disk]::AssertRegular($Path)
        if ($Backup) {
            if ((Get-ObjectKind $Backup) -ne 'Missing') { [DriveMover.Disk]::AssertRegular($Backup) }
            [IO.File]::Replace($temp,$Path,$Backup)
        } else { throw (T "拒绝覆盖已存在的文件。$Path" "Refusing to replace an existing file. $Path") }
    }
}
function Read-AdmJson([string]$Path) {
    if ((Get-ObjectKind $Path) -eq 'Missing') {return $null}
    [DriveMover.Disk]::AssertRegular($Path)
    $o=[IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
    if (!$o) {throw (T "文件损坏。$Path" "Invalid data. $Path")}
    return $o
}
function Read-Preferences {
    try { return Read-AdmJson $script:Settings }
    catch { Write-Warning (T "偏好设置不可读。$script:Settings" "Preferences unreadable. $script:Settings"); return $null }
}
function Save-Preferences([string]$Workspace) {
    Ensure-Store
    $prefs=[ordered]@{workspaceRoot=$Workspace;lang=$script:Lang}
    Write-AtomicText $script:Settings ($prefs|ConvertTo-Json -Compress) "$script:Settings.prev"
}
function Write-EventNote([string]$Message) {
    # Events contain only operation IDs, known folder names and state transitions.
    try {
        $file="$script:Store\events.log"
        if ((Get-ObjectKind $file) -ne 'Missing') { [DriveMover.Disk]::AssertRegular($file) }
        [IO.File]::AppendAllText($file,([DateTime]::UtcNow.ToString('o')+" "+$Message+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
    } catch { Write-Warning (T '辅助日志写入失败，事务记录单独保存。' 'Diagnostic log unavailable. Transaction state is stored separately.') }
}
function Get-RunningAgyProcesses {
    $filter="Name LIKE 'Antigravity%.exe' OR Name LIKE 'language_server%.exe' OR Name='agy.exe'"
    $all=Get-CimInstance -ClassName Win32_Process -Filter $filter -ErrorAction Stop
    foreach($proc in $all) {
        if ($proc.Name -like 'Antigravity*.exe' -or $proc.Name -eq 'agy.exe' -or
            ($proc.Name -like 'language_server*.exe' -and (!$proc.ExecutablePath -or $proc.ExecutablePath -match 'antigravity|[\\/]agy[\\/]'))) {
            $proc | Select-Object Name,ProcessId
        }
    }
}
function Assert-Stopped {
    try { $running=@(Get-RunningAgyProcesses) }
    catch {throw (T '无法查询进程，不能确认数据已停止写入。请检查 Windows 管理服务。' 'Process inspection failed. Check Windows Management Instrumentation before continuing.')}
    if ($running.Count) {
        $running | Format-Table -AutoSize | Out-String | Write-Host
        throw (T '请保存工作，退出 Antigravity、托盘与相关 CLI 后重试。工具不会强行结束进程。' 'Save your work, quit Antigravity, its tray app and related CLI, then retry. No processes were killed.')
    }
}
function Get-DriveFacts([string]$Path) {
    $full=[DriveMover.Disk]::Full($Path)
    $drive=[IO.DriveInfo]::new($full.Substring(0,3))
    if (!$drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -ine 'NTFS') {
        throw (T "仅支持已就绪的本地固定 NTFS 卷。$($drive.Name)" "A ready, local fixed NTFS volume is required. $($drive.Name)")
    }
    $anchor=[DriveMover.Disk]::Anchor($full)
    return [pscustomobject]@{Volume=Get-PlainId $drive.Name; Free=[DriveMover.Disk]::Free($anchor); Cluster=[DriveMover.Disk]::Cluster($anchor); Anchor=$anchor}
}
function Test-Within([string]$Child,[string]$Parent) {
    $a=$Child.TrimEnd('\')+'\'
    $b=$Parent.TrimEnd('\')+'\'
    return $a.StartsWith($b,[StringComparison]::OrdinalIgnoreCase)
}
function Resolve-Workspace([string]$TargetRoot,[switch]$Migration) {
    if ([string]::IsNullOrWhiteSpace($TargetRoot)) { throw (T '请选择本地目录。' 'Select a local folder.') }
    $path=[DriveMover.Disk]::Full($TargetRoot.Trim().Trim('"'))
    if ($path.Length -le 3) {throw (T '请指定盘符下的文件夹，不可选卷根。' 'Select a folder below the volume root.')}
    if ($path -match '\\(\.gemini|\.antigravity-drive-mover|_antigravity_data|_反重力底层数据)(\\|$)') {
        throw (T '请选择独立的总目录，避免将工作文件写入程序数据或备份。' 'Choose a separate workspace outside app data and snapshots.')
    }
    foreach ($reserved in @("$env:USERPROFILE\.gemini",$script:Store,$script:ToolRoot)) {
        if ((Test-Within $path $reserved) -or ($reserved -ne $script:ToolRoot -and (Test-Within $reserved $path))) {
            throw (T "目标与工具或受保护目录重叠。$path" "Selection overlaps the tool or protected data. $path")
        }
    }
    foreach($syncRoot in @($env:OneDrive,$env:OneDriveCommercial,$env:OneDriveConsumer)) {
        if ($syncRoot -and (Test-Within $path $syncRoot)) {throw (T '请选不在同步盘内的本地位置。' 'Choose a folder outside the sync root.')}
    }
    $d=Get-DriveFacts $path
    if ($Migration -and $d.Volume -eq (Get-DriveFacts $script:AgyDataRoot).Volume) {
        throw (T '目标与源在同一卷，无法释放空间，请换一块固定 NTFS 卷。' 'Source and destination are on the same volume. Choose a different fixed NTFS volume.')
    }
    return $path
}
function Get-EligibleVolumes {
    $sys=(Get-DriveFacts $env:USERPROFILE).Volume
    foreach($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -ne [IO.DriveType]::Fixed) { continue }
        try {
            $facts=Get-DriveFacts $d.Name
            if ($facts.Volume -ne $sys) {
                [pscustomobject]@{Drive=$d.Name;Free=$facts.Free}
            }
        } catch {continue}
    }
}
function Select-Workspace([switch]$Migration,[switch]$Reselect) {
    $cfg=Read-Preferences
    $options=@(Get-EligibleVolumes | Sort-Object Free -Descending)
    foreach ($d in $options) { Write-Host ("  {0}    {1}" -f $d.Drive,(Format-SizeMB $d.Free)) }
    $fallback=$null
    if (!$Reselect -and $cfg.workspaceRoot) { $fallback=$cfg.workspaceRoot }
    elseif ($options.Count) { $fallback=$options[0].Drive+'AntigravityProjects' }
    if ($fallback) { Write-Host (T "回车使用 $fallback" "Press Enter for $fallback") -ForegroundColor Cyan }
    $v=Read-Host (T '输入盘符或完整路径，输入 ? 选文件夹，Q 取消' 'Drive letter or full path, ? to browse, Q to cancel')
    if ($null -eq $v -or $v -ieq 'Q') {throw (T '操作已取消。' 'Cancelled.')}
    $v=$v.Trim()
    if ($v -eq '?') {
        Add-Type -AssemblyName System.Windows.Forms
        $picker=New-Object Windows.Forms.FolderBrowserDialog
        try {
            if ($picker.ShowDialog() -ne 'OK') { throw (T '操作已取消。' 'Cancelled.') }
            $v=$picker.SelectedPath
        } finally { $picker.Dispose() }
    } elseif (!$v) { $v=$fallback }
    elseif ($v -match '^[A-Za-z]:?$') { $v=$v.Substring(0,1).ToUpperInvariant()+':\AntigravityProjects' }
    return Resolve-Workspace $v -Migration:$Migration
}
function Assert-Space([string]$Path,[long]$Data,[long]$Scratch=0) {
    $facts=Get-DriveFacts $Path
    [long]$reserve=[Math]::Max([long](128MB),[long]([Math]::Ceiling($Data*0.05)))
    [long]$need=$Data+$Scratch+$reserve
    $desc=("{0}  {1}  /  {2}  ({3})" -f $Path.Substring(0,2),(Format-SizeMB $facts.Free),(Format-SizeMB $need),(Format-SizeMB $reserve))
    Write-Host (T "可用 / 最少需要（含预留） $desc" "Free / required (includes reserve) $desc")
    if ($facts.Free -lt $need) {throw (T '可用空间不足，已停止。' 'Not enough free space. Stopped.')}
}
function Test-WriteProbe([string]$Parent) {
    [DriveMover.Disk]::RequireDir($Parent)
    $first="$Parent\.adm-probe-$([guid]::NewGuid().ToString('N'))"
    $second="$first-renamed"
    [DriveMover.Disk]::Private($first,$script:Sid)
    $tag=Get-PlainId $first
    try {
        $f="$first\probe"
        $s=[IO.File]::Open($f,'CreateNew','Write','None')
        try { $s.WriteByte(1); $s.Flush($true) } finally { $s.Dispose() }
        [IO.File]::Delete($f)
        [DriveMover.Disk]::Move($first,$second)
    } finally {
        foreach ($q in @($first,$second)) {
            if ((Get-ObjectKind $q) -eq 'Directory') {
                Assert-DirectoryId $q $tag
                [IO.Directory]::Delete($q,$false)
            }
        }
    }
}
