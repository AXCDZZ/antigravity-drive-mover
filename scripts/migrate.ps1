param(
    [string]$TargetRoot,
    [string]$Lang = "zh",
    [switch]$CheckOnly
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot "common.ps1")
Set-UiLang $Lang

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host (T "  Antigravity 底层会话数据安全迁移 (C盘 -> 指定盘)" "  Antigravity Safe Session Data Migration (C: -> Target Drive)") -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host (T "迁移范围: brain / conversations / scratch" "Scope   : brain / conversations / scratch")
Write-Host (T "安全保障: 不碰程序与配置、先校验再切换、C盘原目录先改名备份、可一键回滚。" "Safety  : App & config untouched, byte-verified, C: originals backed up, 1-click rollback.") -ForegroundColor Green

if (-not (Test-Path -LiteralPath $script:AgyDataRoot)) {
    throw (T "未找到 Antigravity 数据目录 ($script:AgyDataRoot)，请确认已安装并至少启动过一次 Antigravity。" "Antigravity data directory not found ($script:AgyDataRoot). Please launch Antigravity at least once first.")
}

if ([string]::IsNullOrWhiteSpace($TargetRoot)) {
    $TargetRoot = Select-TargetRootInteractive
} else {
    $v = Test-ValidTargetRoot $TargetRoot
    if (-not $v.Ok) { throw $v.Reason }
    $TargetRoot = $v.Path
    Save-LocalConfig -WorkspaceRoot $TargetRoot
}

$DstBase = Join-Path $TargetRoot (Get-DataSubDirName)
Write-Host (T "源目录  : $script:AgyDataRoot" "Source  : $script:AgyDataRoot")
Write-Host (T "目标目录: $DstBase" "Target  : $DstBase")

# 1. Check Antigravity processes
$stopped = Ensure-AgyStopped -CheckOnly:$CheckOnly
if (-not $stopped) {
    if ($CheckOnly) {
        Write-Host (T "[CheckOnly] 进程拦截校验生效。" "[CheckOnly] Running-process safety guard triggered as expected.") -ForegroundColor Cyan
        exit 2
    }
    exit 1
}

if ($CheckOnly) {
    Write-Host (T "[CheckOnly] 干跑检查通过，未写入任何文件。" "[CheckOnly] Dry-run check passed. No files modified.") -ForegroundColor Green
    exit 0
}

# 2. Check target disk free space
$driveLetter = $TargetRoot.Substring(0, 1).ToUpper()
$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$driveLetter`:'"
[int64]$neededBytes = 0
foreach ($name in $script:MoveTargets) {
    $src = Join-Path $script:AgyDataRoot $name
    if (Test-Path -LiteralPath $src) {
        $it = Get-Item -LiteralPath $src -Force
        if ($it.LinkType -ne "Junction") {
            $neededBytes += (Get-DirStats $src).Bytes
        }
    }
}
$minRequired = [math]::Max(($neededBytes * 2), 2GB)
Write-Host (T ("[检查] {0}: 盘可用空间 {1}，预计需要 {2}" -f $driveLetter, (Format-SizeMB $disk.FreeSpace), (Format-SizeMB $neededBytes)) ("[Check] Drive {0}: has {1} free; estimated copy size {2}" -f $driveLetter, (Format-SizeMB $disk.FreeSpace), (Format-SizeMB $neededBytes)))
if ($disk.FreeSpace -lt $minRequired) {
    throw (T ("目标盘 {0}: 可用空间不足（至少需要预留 {1}），已中止。" -f $driveLetter, (Format-SizeMB $minRequired)) ("Insufficient free space on {0}: (at least {1} required). Aborted." -f $driveLetter, (Format-SizeMB $minRequired)))
}

New-Item -ItemType Directory -Path $DstBase -Force | Out-Null
Write-Log "Start migrating to $DstBase"

# 3. Migrate each target directory safely
foreach ($name in $script:MoveTargets) {
    $src = Join-Path $script:AgyDataRoot $name
    $dst = Join-Path $DstBase $name
    $bak = "$src$($script:BackupSuffix)"

    Write-Host ""
    Write-Host (T "--- 正在处理: $name ---" "--- Processing: $name ---") -ForegroundColor Cyan

    if (-not (Test-Path -LiteralPath $src)) {
        Write-Host (T "  源目录尚不存在，直接在目标盘创建并建立联接。" "  Source does not exist yet; creating target folder and junction directly.")
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        cmd /c mklink /J "`"$src`"" "`"$dst`"" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "mklink /J failed: $src -> $dst" }
        Write-Log "Created new junction $src -> $dst"
        continue
    }

    $item = Get-Item -LiteralPath $src -Force
    if ($item.LinkType -eq "Junction") {
        $curTarget = ($item.Target -join "")
        if ($curTarget -ieq $dst) {
            Write-Host (T "  [跳过] 已经是指向目标目录的联接 -> $curTarget" "  [Skip] Already linked to target -> $curTarget") -ForegroundColor Green
            continue
        } else {
            throw (T "目录 $src 已是指向其他位置的联接 ($curTarget)。如需改迁到新盘，请先回滚或手动处理。" "Directory $src is already a junction pointing elsewhere ($curTarget). Please roll back first before relocating again.")
        }
    }

    if (Test-Path -LiteralPath $bak) {
        throw (T "检测到已有历史备份目录 $bak，请先确认上次迁移状态（清理或回滚）后再执行。" "Existing backup folder detected ($bak). Please clean or roll back previous migration first.")
    }

    New-Item -ItemType Directory -Path $dst -Force | Out-Null

    Write-Host (T "  [1/4] 正在完整复制到目标盘: $dst ..." "  [1/4] Copying files to target: $dst ...")
    $srcStats = Get-DirStats $src
    & robocopy $src $dst /E /COPY:DAT /R:2 /W:1 /NP /NFL /NDL /NJH /NJS | Out-Null
    $rc = $LASTEXITCODE
    if ($rc -ge 8) {
        throw (T "robocopy 复制 $name 失败（退出码 $rc），C 盘原目录未做任何改动。" "robocopy failed for $name (exit code $rc). Original C: directory is untouched.")
    }

    Write-Host (T "  [2/4] 正在核对文件数量与字节数..." "  [2/4] Verifying file count and total bytes...")
    $dstStats = Get-DirStats $dst
    Write-Host (T ("        源目录: {0} 个文件 ({1}) | 目标: {2} 个文件 ({3})" -f $srcStats.Count, (Format-SizeMB $srcStats.Bytes), $dstStats.Count, (Format-SizeMB $dstStats.Bytes)) ("        Source: {0} files ({1}) | Target: {2} files ({3})" -f $srcStats.Count, (Format-SizeMB $srcStats.Bytes), $dstStats.Count, (Format-SizeMB $dstStats.Bytes)))
    if ($srcStats.Count -ne $dstStats.Count -or $srcStats.Bytes -ne $dstStats.Bytes) {
        throw (T "校验不一致！源目录与目标目录文件数或总大小不匹配，已中止，C 盘原目录保持完好。" "Verification mismatch! File count or byte size differs. Aborted; C: original is untouched.")
    }
    Write-Host (T "        [通过] 文件完整一致！" "        [OK] Exact match verified!") -ForegroundColor Green

    Write-Host (T "  [3/4] 将 C 盘原目录改名留作备份: $name$($script:BackupSuffix) ..." "  [3/4] Renaming C: original as backup: $name$($script:BackupSuffix) ...")
    Rename-Item -LiteralPath $src -NewName "$name$($script:BackupSuffix)"

    Write-Host (T "  [4/4] 创建目录联接 (Junction): $src -> $dst ..." "  [4/4] Creating directory junction: $src -> $dst ...")
    $mkOut = cmd /c mklink /J "`"$src`"" "`"$dst`"" 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host (T "  [失败] 联接创建失败，正在自动还原原目录..." "  [Error] Failed to create junction. Automatically restoring original folder...") -ForegroundColor Red
        Rename-Item -LiteralPath $bak -NewName $name
        throw "mklink /J failed: $mkOut"
    }

    $verify = Get-Item -LiteralPath $src -Force
    if ($verify.LinkType -ne "Junction") {
        throw (T "校验失败：$src 不是有效的目录联接。" "Verification failed: $src is not a valid Junction.")
    }
    Write-Log "Migrated $name -> $dst (files=$($srcStats.Count), bytes=$($srcStats.Bytes))"
    Write-Host (T "  [完成] $name 已无缝切到 $driveLetter 盘！" "  [Done] $name is now seamlessly linked to Drive $driveLetter`:!") -ForegroundColor Green
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host (T "  迁移全部完成！" "  Migration Complete!") -ForegroundColor Green
Write-Host (T "  接下来请做这 2 步：" "  Next 2 steps:") -ForegroundColor White
Write-Host (T "  1. 重新打开 Antigravity，点几个历史会话确认都完好可见。" "  1. Reopen Antigravity and check a few past conversations.") -ForegroundColor White
Write-Host (T "  2. 确认无误后，回到本工具选择 [5] 清理 C 盘旧备份即可释放空间。" "  2. Once confirmed, run option [5] here to delete C: backups and reclaim space.") -ForegroundColor White
Write-Host (T "  （如遇任何异常，退出 Antigravity 后选 [6] 即可一键无损恢复。）" "  (If anything looks wrong, quit Antigravity and run option [6] for instant rollback.)") -ForegroundColor Gray
Write-Host "============================================================" -ForegroundColor Green
