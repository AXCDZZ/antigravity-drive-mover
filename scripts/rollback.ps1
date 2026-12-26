param(
    [string]$Lang = "zh"
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot "common.ps1")
Set-UiLang $Lang

Write-Host ""
Write-Host (T "================ 一键无损回滚恢复 C 盘原状 ================" "============ One-Click Lossless Rollback to C: ============") -ForegroundColor Cyan

$stopped = Ensure-AgyStopped
if (-not $stopped) {
    exit 1
}

$restoredCount = 0
foreach ($name in $script:MoveTargets) {
    $src = Join-Path $script:AgyDataRoot $name
    $bak = "$src$($script:BackupSuffix)"

    if (-not (Test-Path -LiteralPath $bak)) {
        Write-Host (T "[跳过] 未找到 C 盘备份目录: $bak" "[Skip] Backup folder not found: $bak") -ForegroundColor Yellow
        continue
    }

    if (Test-Path -LiteralPath $src) {
        $item = Get-Item -LiteralPath $src -Force
        if ($item.LinkType -eq "Junction") {
            # MUST use cmd rmdir so only the junction is removed and target files stay untouched
            cmd /c rmdir "`"$src`"" | Out-Null
            if ($LASTEXITCODE -ne 0) {
                throw (T "移除目录联接失败: $src" "Failed to remove junction: $src")
            }
        } else {
            throw (T "$src 当前不是目录联接，为防止误覆盖数据已中止回滚。" "$src is not a junction. Rollback aborted to protect your data.")
        }
    }

    Rename-Item -LiteralPath $bak -NewName $name
    Write-Log "Rolled back $src from $bak"
    Write-Host (T "[已还原] $src 已恢复为 C 盘原目录（目标盘副本保留未删）。" "[Restored] $src restored on C: (copy on target drive was kept untouched).") -ForegroundColor Green
    $restoredCount++
}

if ($restoredCount -eq 0) {
    Write-Host ""
    Write-Host (T "未发现可回滚的备份目录（可能尚未迁移，或备份已被手动清理）。" "No backup folders found to roll back (not migrated yet, or backups already cleaned).") -ForegroundColor Yellow
} else {
    Write-Host ""
    Write-Host (T "回滚完成！共恢复 $restoredCount 个目录，现在可以重新打开 Antigravity。" "Rollback complete! Restored $restoredCount folders. You can reopen Antigravity now.") -ForegroundColor Green
}
