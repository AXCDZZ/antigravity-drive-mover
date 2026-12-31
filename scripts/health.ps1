# Read-only inventory for the App profile. Do not follow an unknown link.
function Show-HealthCheck {
    Write-Host (T '只读体检 · Antigravity App' 'Read-only inspection · Antigravity App') -ForegroundColor Cyan
    Write-Host "  $script:AgyDataRoot"
    Write-Host (T '  不迁移 IDE、CLI、安装程序、账号配置、全局索引或云端记录。' '  Excludes IDE, CLI, installation, account settings, global index and cloud history.')
    try { Assert-Stopped; Write-Host (T '未发现已知写入进程。' 'No known writer process detected.') }
    catch { Write-Warning $_.Exception.Message }
    $tx=$null
    $incomplete=$false
    try {
        $tx=Read-Transaction
        if ($tx) {
            Show-Transaction $tx
            if ($tx.Phase -notin @('Returned','Cancelled')) {
                Assert-Transaction $tx
                if ($tx.Phase -notin @('Active','Archived')) {
                    Write-Warning (T '有未完成操作。保持客户端关闭，先用 [9]。' 'Pending operation. Keep the app closed. Use [9] first.')
                    $incomplete=$true
                }
            }
        }
    } catch {
        $tx=$null; $incomplete=$true
        Write-Warning $_.Exception.Message
    }
    if ((Get-ObjectKind $script:AgyDataRoot) -ne 'Directory') {
        Write-Warning (T '未找到普通 App 根目录。请核对 Windows 用户及版本，不会创建替代目录。' 'Ordinary App profile not found. Check your Windows account and product. No substitute will be created.')
        return
    }
    $base=Get-DriveFacts $script:AgyDataRoot
    Write-Host (T "源卷可用 $(Format-SizeMB $base.Free)" "Available on source volume  $(Format-SizeMB $base.Free)")
    [long]$bytes=0; [long]$objects=3; [long]$db=0; $ordinary=0
    foreach ($name in $script:MoveTargets) {
        $path="$script:AgyDataRoot\$name"
        $active=$tx -and $tx.Phase -in @('Active','Archived','Saving','Retiring','ReturnCopy')
        try {
            $kind=Get-ObjectKind $path
            if ($active) {
                $d=$tx.Dirs | Where-Object Name -eq $name
                $p=Get-Layout $tx $d
                Assert-ActiveLink $d $p
                $path=$p.Live
                $type=T '已核对联接' 'Verified junction'
                Write-Host "  $name -> $path"
            } elseif ($kind -eq 'Missing') {
                Write-Host (T "  $name  当前不存在" "  $name  Missing")
                continue
            } elseif ($kind -ne 'Directory') {
                if ($kind -eq 'Link') {
                    try {
                        $where=[DriveMover.Disk]::ReadJunction($path)
                        Write-Host (T "  联接记录  $name -> $where（未进入，状态未知）" "  Recorded path  $name -> $where (not followed, status unknown)")
                    } catch { Write-Warning (T '无法解析为本地目录联接。' 'Not a readable local directory junction.') }
                }
                Write-Warning (T "$name  未登记或失效的联接 / 普通文件。不会跟随、覆盖或移除。" "$name  Unmanaged or broken link / file. Will not follow, replace or remove it.")
                $incomplete=$true
                continue
            } else {
                $type=T '本地目录' 'Local directory'
                $ordinary++
            }
            $tree=[DriveMover.Disk]::Scan($path,$false,$base.Cluster)
            if ($active -and $d.Files -gt 0 -and !$tree.Files) { throw (T "$name  活动目录异常为空。" "$name  Live folder unexpectedly empty.") }
            $bytes+=$tree.Bytes; $objects+=$tree.Files+$tree.Folders
            if ($name -eq 'conversations') { $db=Get-SqliteBudget $tree }
            Write-Host "  $name   $type   $($tree.Files)   $(Format-SizeMB $tree.Bytes)"
        } catch {
            $incomplete=$true
            Write-Warning (T "$name  无法完整统计，结果未知。$($_.Exception.Message)" "$name  Could not read the full tree. Total unknown. $($_.Exception.Message)")
        }
    }
    foreach ($name in [DriveMover.Disk]::Children($script:AgyDataRoot)) {
        if ($name -match '^(brain|conversations|scratch)\.(bak_before_drive_move|bak_adm_.+|adm_link_.+)$') {
            Write-Host (T "  发现快照或切换痕迹  $name" "  Snapshot or pending switch  $name") -ForegroundColor Yellow
            if ($name.EndsWith('.bak_before_drive_move')) {
                Write-Warning (T '旧版备份不自动接管，请原样保留并另行备份。' 'Legacy backup. Keep it intact and make an independent copy.')
                $incomplete=$true
            }
        }
    }
    if ($incomplete) {Write-Warning (T '有未解决项目，暂不推荐迁移或清理。' 'Resolve warnings before moving or cleaning up.'); return}
    Write-Host (T "数据逻辑大小 $(Format-SizeMB $bytes)。体检只统计大小，[2] 会核对内容和实际配额。" "Logical size $(Format-SizeMB $bytes). [2] checks contents and actual space allowance.")
    if (!$ordinary) {return}
    $volumes=@(Get-EligibleVolumes | Sort-Object Free -Descending)
    $fits=0
    foreach ($v in $volumes) {
        $cluster=(Get-DriveFacts $v.Drive).Cluster
        [long]$estimate=$bytes+$objects*$cluster
        [long]$need=$estimate+$db+[math]::Max([long](128MB),[long][math]::Ceiling($estimate*0.05))
        if ($v.Free -ge $need) {
            Write-Host (T "  可选卷  $($v.Drive)  可用 $(Format-SizeMB $v.Free)" "  Candidate  $($v.Drive)  Free $(Format-SizeMB $v.Free)")
            $fits++
        }
    }
    if (!$fits) {Write-Warning (T '未找到估计空间足够的其他本地固定 NTFS 卷。' 'No other fixed NTFS volume appears to have enough space.')}
}
