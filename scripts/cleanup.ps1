param(
    [string]$Lang = "zh"
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot "common.ps1")
Set-UiLang $Lang

Write-Host ""
Write-Host (T "================ 清理迁移后留在 C 盘的旧备份 ================" "============= Clean Old C: Migration Backups =============") -ForegroundColor Cyan

$toDelete = @()
[int64]$totalBytes = 0

foreach ($name in $script:MoveTargets) {
    $src = Join-Path $script:AgyDataRoot $name
    $bak = "$src$($script:BackupSuffix)"

    if (-not (Test-Path -LiteralPath $bak)) {
        continue
    }

    if (-not (Test-Path -LiteralPath $src)) {
        throw (T "安全校验未通过：$src 不存在，禁止删除备份！" "Safety check failed: $src does not exist. Backup deletion blocked!")
    }
    $item = Get-Item -LiteralPath $src -Force
    $targetPath = ($item.Target -join "")
    if ($item.LinkType -ne "Junction" -or [string]::IsNullOrWhiteSpace($targetPath) -or -not (Test-Path -LiteralPath $targetPath)) {
        throw (T "安全校验未通过：$src 尚未有效联接到目标盘 ($targetPath)，禁止删除备份！" "Safety check failed: $src is not validly linked to target ($targetPath). Deletion blocked!")
    }

    $st = Get-DirStats $bak
    $totalBytes += $st.Bytes
    $toDelete += [PSCustomObject]@{ Path = $bak; Bytes = $st.Bytes; Target = $targetPath }
    Write-Host (T ("  待清理: {0} ({1}) -> 当前已指向 {2}" -f $bak, (Format-SizeMB $st.Bytes), $targetPath) ("  To clean: {0} ({1}) -> active link points to {2}" -f $bak, (Format-SizeMB $st.Bytes), $targetPath))
}

if ($toDelete.Count -eq 0) {
    Write-Host (T "C 盘没有残留的迁移备份目录，无需清理。" "No leftover C: migration backups found. Nothing to clean.") -ForegroundColor Green
    exit 0
}

Write-Host ""
Write-Host (T ("预计释放 C 盘空间: {0}" -f (Format-SizeMB $totalBytes)) ("Space to reclaim on C: {0}" -f (Format-SizeMB $totalBytes))) -ForegroundColor Yellow
Write-Host (T "请务必确认：你已经重新打开过 Antigravity，且历史对话全部正常可见。" "Please confirm you have reopened Antigravity and verified all conversation history is intact.") -ForegroundColor Yellow
$confirm = Read-Host (T "输入大写的 YES 确认永久删除以上 C 盘备份（其他任意键取消）" "Type uppercase YES to permanently delete the C: backups above (anything else cancels)")
if ($confirm -cne "YES") {
    Write-Host (T "已取消，未删除任何文件。" "Cancelled. No files were deleted.") -ForegroundColor Yellow
    exit 0
}

foreach ($d in $toDelete) {
    Remove-Item -LiteralPath $d.Path -Recurse -Force
    Write-Log "Deleted C-drive backup: $($d.Path)"
    Write-Host (T "[已删除] $($d.Path)" "[Deleted] $($d.Path)") -ForegroundColor Green
}

$sysDrive = ($env:SystemDrive -replace ':', '').ToUpper()
$cFree = [math]::Round((Get-PSDrive -Name $sysDrive).Free / 1GB, 2)
Write-Host ""
Write-Host (T ("清理完成！{0} 盘当前剩余空间: {1} GB" -f $sysDrive, $cFree) ("Cleanup complete! Drive {0}: now has {1} GB free." -f $sysDrive, $cFree)) -ForegroundColor Green
