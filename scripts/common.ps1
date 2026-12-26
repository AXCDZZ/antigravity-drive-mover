# Antigravity Drive Mover - Common Helpers (PowerShell 5.1 & 7+ compatible, Bilingual ZH/EN)

$script:ToolRoot = Split-Path -Parent $PSScriptRoot
$script:ConfigPath = Join-Path $script:ToolRoot "config.local.json"
$script:LogDir = Join-Path $script:ToolRoot "logs"
$script:AgyDataRoot = Join-Path $env:USERPROFILE ".gemini\antigravity"
$script:AgyRulesDir = Join-Path $env:USERPROFILE ".gemini\config\rules"
$script:MoveTargets = @("brain", "conversations", "scratch")
$script:BackupSuffix = ".bak_before_drive_move"

if (-not (Get-Variable -Name Lang -Scope Script -ErrorAction SilentlyContinue)) {
    $script:Lang = "zh"
}

function Set-UiLang {
    param([string]$Value)
    if ($Value -ieq "en") {
        $script:Lang = "en"
    } else {
        $script:Lang = "zh"
    }
}

function T {
    param(
        [string]$Zh,
        [string]$En
    )
    if ($script:Lang -eq "en") { return $En }
    return $Zh
}

function Get-DefaultFolderName {
    if ($script:Lang -eq "en") { return "AntigravityProjects" }
    return "Antigravity项目"
}

function Get-DataSubDirName {
    if ($script:Lang -eq "en") { return "_antigravity_data" }
    return "_反重力底层数据"
}

function Get-ArchiveSubDirName {
    if ($script:Lang -eq "en") { return "non-project-chats" }
    return "非项目聊天"
}

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )
    try {
        if (-not (Test-Path -LiteralPath $script:LogDir)) {
            New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null
        }
        $logFile = Join-Path $script:LogDir ("mover_" + (Get-Date -Format "yyyy-MM-dd") + ".log")
        $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "HH:mm:ss"), $Level, $Message
        Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
    } catch {
        # Ignore logging errors so core operations never fail on log write
    }
}

function Format-SizeMB {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) {
        return ("{0:N2} GB" -f ($Bytes / 1GB))
    }
    return ("{0:N2} MB" -f ($Bytes / 1MB))
}

function Get-DirStats {
    param([string]$DirPath)
    if (-not (Test-Path -LiteralPath $DirPath)) {
        return [PSCustomObject]@{ Count = 0; Bytes = [int64]0 }
    }
    $count = 0
    [int64]$bytes = 0
    $files = Get-ChildItem -LiteralPath $DirPath -Recurse -File -Force -ErrorAction SilentlyContinue
    foreach ($f in $files) {
        $count++
        $bytes += $f.Length
    }
    return [PSCustomObject]@{ Count = $count; Bytes = $bytes }
}

function Get-RunningAgyProcesses {
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -ieq "Antigravity.exe" -or
        ($_.Name -ieq "language_server.exe" -and $_.ExecutablePath -match "antigravity")
    } | Select-Object ProcessId, Name, ExecutablePath
}

function Ensure-AgyStopped {
    param([switch]$CheckOnly)

    while ($true) {
        $procs = @(Get-RunningAgyProcesses)
        if ($procs.Count -eq 0) {
            Write-Host (T "[通过] 未检测到运行中的 Antigravity / language_server 进程。" "[OK] No running Antigravity / language_server processes detected.") -ForegroundColor Green
            return $true
        }

        Write-Host ""
        Write-Host (T "[拦截] 检测到 Antigravity 仍在运行（共 $($procs.Count) 个进程），数据库正被占用：" "[BLOCKED] Antigravity is still running ($($procs.Count) processes). Database files may be locked:") -ForegroundColor Yellow
        $procs | Format-Table ProcessId, Name -AutoSize | Out-String | Write-Host

        if ($CheckOnly) {
            return $false
        }

        Write-Host (T "为防止损坏 SQLite 对话数据库，请先彻底退出 Antigravity（包括右下角托盘图标 -> 退出）。" "To prevent SQLite database corruption, please fully quit Antigravity (including the system tray icon).") -ForegroundColor Yellow
        Write-Host (T "  - 退出后按 [Enter] 重新检测" "  - Press [Enter] to re-check after quitting")
        Write-Host (T "  - 输入 [K] 由工具帮你自动关闭 Antigravity 进程" "  - Type [K] to let this tool close Antigravity processes for you")
        Write-Host (T "  - 输入 [Q] 取消返回菜单" "  - Type [Q] to cancel and return to menu")
        $ans = Read-Host (T "请选择" "Your choice")

        if ($ans -match '^[Qq]$') {
            Write-Host (T "已取消操作。" "Operation cancelled.") -ForegroundColor Yellow
            return $false
        }
        if ($ans -match '^[Kk]$') {
            Write-Host (T "正在尝试关闭 Antigravity 相关进程..." "Attempting to close Antigravity processes...") -ForegroundColor Cyan
            Write-Log "User requested graceful stop of Antigravity processes."
            Get-Process -Name "Antigravity" -ErrorAction SilentlyContinue | ForEach-Object {
                try { $_.CloseMainWindow() | Out-Null } catch {}
            }
            Start-Sleep -Seconds 3
            $remain = @(Get-RunningAgyProcesses)
            foreach ($p in $remain) {
                try {
                    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
                } catch {}
            }
            Start-Sleep -Seconds 2
        }
    }
}

function Get-CandidateDrives {
    $sysDrive = ($env:SystemDrive -replace ':', '').ToUpper()
    $volumes = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue
    $list = @()
    foreach ($v in $volumes) {
        $letter = ($v.DeviceID -replace ':', '').ToUpper()
        $list += [PSCustomObject]@{
            Drive      = $letter
            Root       = "$letter`:\"
            Label      = if ($v.VolumeName) { $v.VolumeName } else { (T "本地磁盘" "Local Disk") }
            FileSystem = $v.FileSystem
            FreeBytes  = [int64]$v.FreeSpace
            FreeGB     = [math]::Round($v.FreeSpace / 1GB, 2)
            TotalGB    = [math]::Round($v.Size / 1GB, 2)
            IsSystem   = ($letter -eq $sysDrive)
        }
    }
    return $list
}

function Get-RecommendedDrive {
    $drives = @(Get-CandidateDrives | Where-Object { -not $_.IsSystem -and $_.FileSystem -ieq "NTFS" } | Sort-Object FreeBytes -Descending)
    if ($drives.Count -gt 0) {
        return $drives[0]
    }
    $anyNonSys = @(Get-CandidateDrives | Where-Object { -not $_.IsSystem } | Sort-Object FreeBytes -Descending)
    if ($anyNonSys.Count -gt 0) {
        return $anyNonSys[0]
    }
    return $null
}

function Load-LocalConfig {
    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            return (Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json)
        } catch {
            return $null
        }
    }
    return $null
}

function Save-LocalConfig {
    param([string]$WorkspaceRoot)
    $obj = [PSCustomObject]@{
        workspaceRoot = $WorkspaceRoot
        lang          = $script:Lang
        updatedAt     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    }
    $json = $obj | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText($script:ConfigPath, $json, [System.Text.UTF8Encoding]::new($false))
    Write-Log "Saved workspaceRoot = $WorkspaceRoot (lang=$($script:Lang))"
}

function Test-ValidTargetRoot {
    param([string]$TargetRoot)
    if ([string]::IsNullOrWhiteSpace($TargetRoot)) {
        return [PSCustomObject]@{ Ok = $false; Reason = (T "路径不能为空。" "Path cannot be empty.") }
    }
    $clean = $TargetRoot.Trim().Trim('"')
    if ($clean -notmatch '^[A-Za-z]:\\') {
        $example = if ($script:Lang -eq "en") { "D:\AntigravityProjects" } else { "D:\Antigravity项目" }
        return [PSCustomObject]@{ Ok = $false; Reason = (T "请输入完整的本地路径（例如 $example）。" "Please enter a full local path (e.g. $example).") }
    }
    $driveLetter = $clean.Substring(0, 1).ToUpper()
    $driveRoot = "$driveLetter`:\"
    if (-not (Test-Path -LiteralPath $driveRoot)) {
        return [PSCustomObject]@{ Ok = $false; Reason = (T "盘符 $driveLetter`: 不存在，请检查。" "Drive $driveLetter`: does not exist.") }
    }

    $normTarget = [System.IO.Path]::GetFullPath($clean).TrimEnd('\')
    $normSrc = [System.IO.Path]::GetFullPath($script:AgyDataRoot).TrimEnd('\')
    if ($normTarget -ieq $normSrc -or $normTarget.StartsWith("$normSrc\", [System.StringComparison]::OrdinalIgnoreCase)) {
        return [PSCustomObject]@{ Ok = $false; Reason = (T "目标路径不能在原数据目录 ($normSrc) 内部，否则会造成循环引用。" "Target path cannot be inside the source directory ($normSrc).") }
    }

    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$driveLetter`:'" -ErrorAction SilentlyContinue
    if ($disk) {
        if ($disk.DriveType -ne 3) {
            Write-Host (T "[警告] $driveLetter`: 不是本地固定硬盘（可能是移动盘或网络盘），拔出或断开会导致 Antigravity 无法启动！" "[WARNING] $driveLetter`: is not a fixed local drive (removable/network). Disconnecting it will break Antigravity!") -ForegroundColor Yellow
        }
        if ($disk.FileSystem -ine "NTFS") {
            Write-Host (T "[警告] $driveLetter`: 文件系统为 $($disk.FileSystem)，建议优先选择 NTFS 本地磁盘以获得最佳稳定性。" "[WARNING] $driveLetter`: uses $($disk.FileSystem). An NTFS fixed drive is strongly recommended.") -ForegroundColor Yellow
        }
    }

    return [PSCustomObject]@{ Ok = $true; Path = $normTarget; Drive = $driveLetter }
}

function Select-TargetRootInteractive {
    param([switch]$ForceReselect)

    if (-not $ForceReselect) {
        $cfg = Load-LocalConfig
        if ($cfg -and $cfg.workspaceRoot) {
            $check = Test-ValidTargetRoot $cfg.workspaceRoot
            if ($check.Ok) {
                return $check.Path
            }
        }
    }

    $defFolder = Get-DefaultFolderName
    Write-Host ""
    Write-Host (T "================ 选择要迁往的目标盘 / 总目录 ================" "============= Select Target Drive / Workspace Root =============") -ForegroundColor Cyan
    $drives = @(Get-CandidateDrives)
    foreach ($d in $drives) {
        $tag = if ($d.IsSystem) { (T " [系统盘]" " [System]") } else { "" }
        $freeTxt = T ("剩余 {0:N2} GB / 总计 {1:N2} GB" -f $d.FreeGB, $d.TotalGB) ("{0:N2} GB free / {1:N2} GB total" -f $d.FreeGB, $d.TotalGB)
        Write-Host ("  {0}:  ({1}, {2})  {3}{4}" -f $d.Drive, $d.Label, $d.FileSystem, $freeTxt, $tag)
    }
    Write-Host ""

    $rec = Get-RecommendedDrive
    $defaultPath = if ($rec) { "$($rec.Drive):\$defFolder" } else { "D:\$defFolder" }

    Write-Host (T "你可以用以下任意一种方式指定目标位置：" "Choose how to specify your target folder:") -ForegroundColor White
    Write-Host (T "  1) 直接按 [Enter] 使用推荐目录: $defaultPath" "  1) Press [Enter] to use recommended path: $defaultPath") -ForegroundColor Green
    Write-Host (T "  2) 输入盘符（例如 D 或 E），自动设为 <盘符>:\$defFolder" "  2) Type a drive letter (e.g. D or E) -> <Drive>:\$defFolder")
    Write-Host (T "  3) 输入完整路径（例如 D:\AI\Antigravity）" "  3) Type a full path (e.g. D:\AI\Antigravity)")
    Write-Host (T "  4) 输入 [G] 打开图形化文件夹选择窗口" "  4) Type [G] to open the Windows Folder Picker dialog")
    Write-Host ""

    while ($true) {
        $inputVal = Read-Host (T "请输入选择" "Enter choice")
        $chosen = ""

        if ([string]::IsNullOrWhiteSpace($inputVal)) {
            $chosen = $defaultPath
        } elseif ($inputVal.Trim() -match '^[Gg]$') {
            try {
                Add-Type -AssemblyName System.Windows.Forms
                $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
                $dlg.Description = T "请选择 Antigravity 总目录（将在此目录下存放项目、非项目聊天与底层数据）" "Select your Antigravity root folder (for projects, non-project chats & session data)"
                $dlg.ShowNewFolderButton = $true
                if ($rec) { $dlg.SelectedPath = "$($rec.Drive):\" }
                if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                    $chosen = $dlg.SelectedPath
                } else {
                    Write-Host (T "已取消窗口选择，请重新输入。" "Dialog cancelled. Please enter a choice.") -ForegroundColor Yellow
                    continue
                }
            } catch {
                Write-Host (T "无法弹出图形窗口，请直接输入盘符或路径。" "Cannot open folder picker. Please type a drive letter or full path.") -ForegroundColor Yellow
                continue
            }
        } elseif ($inputVal.Trim() -match '^[A-Za-z]:?$') {
            $letter = $inputVal.Trim().Substring(0, 1).ToUpper()
            $chosen = "$letter`:\$defFolder"
        } else {
            $chosen = $inputVal.Trim().Trim('"')
        }

        $res = Test-ValidTargetRoot $chosen
        if ($res.Ok) {
            Save-LocalConfig -WorkspaceRoot $res.Path
            Write-Host (T "[已选定] 目标总目录: $($res.Path)" "[Selected] Target root: $($res.Path)") -ForegroundColor Green
            return $res.Path
        } else {
            Write-Host (T "[无效] $($res.Reason)" "[Invalid] $($res.Reason)") -ForegroundColor Red
        }
    }
}

function Show-HealthCheck {
    Write-Host ""
    Write-Host (T "==================== Antigravity 存储体检报告 ====================" "=============== Antigravity Storage Health Check ===============") -ForegroundColor Cyan
    Write-Host (T "本机数据目录: $script:AgyDataRoot" "Local Data Dir: $script:AgyDataRoot")
    if (-not (Test-Path -LiteralPath $script:AgyDataRoot)) {
        Write-Host (T "[提示] 未检测到 Antigravity 数据目录，可能尚未安装或从未运行过 Antigravity。" "[Info] Antigravity data folder not found. Make sure Antigravity has been launched at least once.") -ForegroundColor Yellow
        return
    }

    $sec = 1
    Write-Host ""
    Write-Host (T "$sec. 核心可迁移目录状态：" "$sec. Core Relocatable Directories:") -ForegroundColor White
    $sec++
    [int64]$totalBytes = 0
    foreach ($name in $script:MoveTargets) {
        $p = Join-Path $script:AgyDataRoot $name
        if (Test-Path -LiteralPath $p) {
            $it = Get-Item -LiteralPath $p -Force
            $st = Get-DirStats $p
            $totalBytes += $st.Bytes
            if ($it.LinkType -eq "Junction") {
                $msg = T ("   - {0,-14} | 已迁移 (Junction) -> {1}  ({2}, {3} 个文件)" -f $name, ($it.Target -join ""), (Format-SizeMB $st.Bytes), $st.Count) ("   - {0,-14} | Relocated (Junction) -> {1}  ({2}, {3} files)" -f $name, ($it.Target -join ""), (Format-SizeMB $st.Bytes), $st.Count)
                Write-Host $msg -ForegroundColor Green
            } else {
                $msg = T ("   - {0,-14} | 仍在系统盘 (真实目录)        ({1}, {2} 个文件)" -f $name, (Format-SizeMB $st.Bytes), $st.Count) ("   - {0,-14} | On System Drive (Real Dir)    ({1}, {2} files)" -f $name, (Format-SizeMB $st.Bytes), $st.Count)
                Write-Host $msg -ForegroundColor Yellow
            }
        } else {
            Write-Host (T ("   - {0,-14} | 尚不存在" -f $name) ("   - {0,-14} | Does not exist yet" -f $name)) -ForegroundColor DarkGray
        }
    }
    Write-Host (T ("   合计体积: {0}" -f (Format-SizeMB $totalBytes)) ("   Total Size: {0}" -f (Format-SizeMB $totalBytes))) -ForegroundColor Cyan

    $baks = @(Get-ChildItem -LiteralPath $script:AgyDataRoot -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*$($script:BackupSuffix)" })
    if ($baks.Count -gt 0) {
        Write-Host ""
        Write-Host (T "$sec. 检测到迁移后遗留在 C 盘的备份（确认正常后可用菜单 [5] 清理释放空间）：" "$sec. Leftover C: Backups Detected (Use Menu [5] to clean after verification):") -ForegroundColor Yellow
        $sec++
        foreach ($b in $baks) {
            $st = Get-DirStats $b.FullName
            Write-Host ("   - {0} ({1})" -f $b.Name, (Format-SizeMB $st.Bytes))
        }
    }

    Write-Host ""
    Write-Host (T "$sec. 本机硬盘剩余空间：" "$sec. Local Drive Space:") -ForegroundColor White
    $sec++
    $drives = @(Get-CandidateDrives)
    $rec = Get-RecommendedDrive
    foreach ($d in $drives) {
        $mark = ""
        if ($d.IsSystem) { $mark = (T " [系统盘]" " [System]") }
        elseif ($rec -and $d.Drive -eq $rec.Drive) { $mark = (T " [推荐迁往]" " [Recommended]") }
        $isRec = ($rec -and -not $d.IsSystem -and $d.Drive -eq $rec.Drive)
        $color = if ($d.IsSystem -and $d.FreeGB -lt 20) { "Yellow" } elseif ($isRec) { "Green" } else { "Gray" }
        $freeTxt = T ("剩余 {0:N2} GB / 总计 {1:N2} GB" -f $d.FreeGB, $d.TotalGB) ("{0:N2} GB free / {1:N2} GB total" -f $d.FreeGB, $d.TotalGB)
        Write-Host ("   - {0}: ({1}, {2})  {3}{4}" -f $d.Drive, $d.Label, $d.FileSystem, $freeTxt, $mark) -ForegroundColor $color
    }

    $cfg = Load-LocalConfig
    if ($cfg -and $cfg.workspaceRoot) {
        Write-Host ""
        Write-Host (T "$sec. 当前已记住的目标总目录: $($cfg.workspaceRoot)" "$sec. Saved Target Root: $($cfg.workspaceRoot)") -ForegroundColor Cyan
        $sec++
    }

    $procs = @(Get-RunningAgyProcesses)
    Write-Host ""
    if ($procs.Count -gt 0) {
        Write-Host (T "$sec. 运行状态: Antigravity 正在运行（$($procs.Count) 个进程）。执行迁移或回滚前需先退出。" "$sec. Process Status: Antigravity is running ($($procs.Count) processes). Quit before migrating/rolling back.") -ForegroundColor Yellow
    } else {
        Write-Host (T "$sec. 运行状态: Antigravity 未运行，随时可安全执行迁移或回滚。" "$sec. Process Status: Antigravity is not running. Safe to migrate or roll back.") -ForegroundColor Green
    }
    Write-Host "==================================================================" -ForegroundColor Cyan
}
