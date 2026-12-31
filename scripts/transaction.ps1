# Journaled operations. Paths are derived from a validated ID, never from a list
# of deletion paths in a log. A filesystem observation is required at every restart.
function Write-Transaction($Tx) {
    $body = $Tx | ConvertTo-Json -Depth 8 -Compress
    $frame = [ordered]@{sha256=[DriveMover.Disk]::HashText($body);body=$body}
    Write-AtomicText $script:Journal ($frame|ConvertTo-Json -Compress) "$script:Journal.prev"
    Write-EventNote "$($Tx.Id) $($Tx.Phase)"
}
function Set-Phase($Tx,[string]$Phase) {
    $Tx.Phase=$Phase
    Write-Transaction $Tx
}
function Read-Transaction {
    $wrapper=Read-AdmJson $script:Journal
    if (!$wrapper) {
        if ((Get-ObjectKind "$script:Journal.prev") -ne 'Missing') {throw (T '主事务文件缺失，请保留所有副本和 .prev，暂停操作。' 'Journal missing. Preserve all copies and the .prev file. Stop here.')}
        return $null
    }
    if (!$wrapper.body -or $wrapper.sha256 -cne [DriveMover.Disk]::HashText($wrapper.body)) {
        throw (T '事务文件校验失败，未根据损坏记录执行操作。' 'Journal checksum failed. No operation will use damaged records.')
    }
    $tx=$wrapper.body | ConvertFrom-Json -ErrorAction Stop
    if ($tx.Schema -ne 1 -or $tx.Id -cnotmatch '^[a-f0-9]{32}$' -or $tx.Op -cnotmatch '^[a-f0-9]{32}$' -or
        ($tx.VaultRun -and $tx.VaultRun -cnotmatch '^[a-f0-9]{32}$') -or
        $tx.User -cne $script:Sid -or $tx.Source -ine $script:AgyDataRoot -or
        $tx.Root -cne [DriveMover.Disk]::Full($tx.Root) -or $tx.Root.Length -le 3 -or
        $tx.Phase -cnotin @('Copying','Switching','Active','Saving','Retiring','Archived','ReturnCopy','Returning','Returned','Cancelled') -or
        $tx.Dirs.Count -ne 3 -or ($tx.Dirs.Name -join ',') -cne 'brain,conversations,scratch') {
        throw (T '不支持的事务格式或用户身份。' 'Unsupported transaction or identity.')
    }
    foreach ($f in $tx.Dirs) {
        if ($f.Hash -cnotmatch '^[a-f0-9]{64}$' -or ($f.CurrentHash -and $f.CurrentHash -cnotmatch '^[a-f0-9]{64}$')) {throw 'Invalid manifest digest'}
    }
    return $tx
}
function Get-Layout($Tx,$Entry) {
    $pool="$($Tx.Root)\_antigravity_data\$($Tx.Id)"
    $source="$script:AgyDataRoot\$($Entry.Name)"
    $back="$script:Store\return-$($Tx.Op)"
    return [pscustomobject]@{
        Pool=$pool; Source=$source; Live="$pool\live\$($Entry.Name)"
        Backup="$source.bak_adm_$($Tx.Id)"; Link="$source.adm_link_$($Tx.Id)"
        Vault="$pool\originals-$($Tx.VaultRun)\$($Entry.Name)"; Partial="$pool\partial"
        ReturnRoot=$back; Return="$back\ready\$($Entry.Name)"; ReturnTemp="$back\partial"
    }
}
function Assert-Transaction($Tx) {
    $normalized=Resolve-Workspace $Tx.Root -Migration
    if ($normalized -cne $Tx.Root -or (Get-DriveFacts $Tx.Root).Volume -cne $Tx.Volume) {
        throw (T '目标卷已被替换。请接回原盘。' 'Wrong volume. Reconnect the original drive.')
    }
    Assert-DirectoryId $script:AgyDataRoot $Tx.SourceId
    Assert-DirectoryId $Tx.Root $Tx.RootId
    $layout=Get-Layout $Tx $Tx.Dirs[0]
    Assert-DirectoryId $layout.Pool $Tx.PoolId
    if ($Tx.Phase -in @('ReturnCopy','Returning')) { Assert-DirectoryId $layout.ReturnRoot $Tx.ReturnRootId }
}
function Assert-ActiveLink($Entry,$Paths,[string]$LinkPath) {
    if (!$LinkPath) {$LinkPath=$Paths.Source}
    [DriveMover.Disk]::RequireLink($LinkPath,$Paths.Live,$Entry.LiveId)
    if (!$Entry.LinkId -or [DriveMover.Disk]::LinkId($LinkPath) -cne $Entry.LinkId) {
        throw (T "联接不属于本次迁移。$LinkPath" "Junction not registered in this transaction. $LinkPath")
    }
}
function Get-Tree([string]$Path,[long]$Cluster=4096) {
    return [DriveMover.Disk]::Scan($Path,$true,$Cluster)
}
function Assert-Tree([string]$Path,[string]$Digest,[string]$Identity) {
    if ($Identity) { Assert-DirectoryId $Path $Identity }
    $scan=Get-Tree $Path
    if ($scan.Digest -cne $Digest) {
        throw (T "清单不一致。检测到新增、缺失或变更的文件，请保留两边副本。$Path" "Manifest mismatch. Files were added, removed or changed. Preserve both copies. $Path")
    }
    return $scan
}
function Get-SqliteBudget($Tree) {
    [long]$peak=0
    foreach ($e in $Tree.Entries.Values) {
        if (!$e.IsDir -and $e.Relative -match '\.(db|sqlite|sqlite3)$') {
            $wal=$Tree.Entries[$e.Relative+'-wal']
            $peak=[Math]::Max($peak,([long]$e.Bytes+[long]$wal.Bytes))
        }
    }
    return $peak
}
function Read-OfflineDatabase([string]$Database,[string]$Work,[switch]$Index,[switch]$Preview) {
    # The caller has stopped writers. Copy just the DB + WAL. Never open the real
    # database in SQLite, and never reuse the application's transient SHM file.
    [DriveMover.Disk]::AssertRegular($Database)
    $hot="$Database-journal"
    if ((Get-ObjectKind $hot) -ne 'Missing' -and [DriveMover.Disk]::FileItem($hot,$true).Bytes -gt 0) {
        throw (T '发现回滚日志，请先用客户端正常关闭数据库后重试。' 'A rollback journal exists. Close the database cleanly in the app first.')
    }
    $parts=@{}
    foreach ($ext in @('','-wal')) {
        $f=$Database+$ext
        if ((Get-ObjectKind $f) -ne 'Missing') { $parts[$ext]=[DriveMover.Disk]::FileItem($f,$true) }
    }
    $tmp="$Work\sql-$([guid]::NewGuid().ToString('N'))"
    [DriveMover.Disk]::Private($tmp,$script:Sid)
    $id=Get-PlainId $tmp
    try {
        foreach ($ext in $parts.Keys) {
            [DriveMover.Disk]::CopyOne(($Database+$ext),("$tmp\check.db"+$ext),$parts[$ext])
        }
        foreach ($ext in @('','-wal')) {
            $f=$Database+$ext
            if ($parts.ContainsKey($ext)) {
                if ([DriveMover.Disk]::FileItem($f,$true).Hash -cne $parts[$ext].Hash) {throw "Database changed: $f"}
            } elseif ((Get-ObjectKind $f) -ne 'Missing') {throw "Database sidecar changed: $f"}
        }
        return [DriveMover.Sqlite]::CheckOffline("$tmp\check.db",[bool]$Index,[bool]$Preview)
    } finally {
        Assert-DirectoryId $tmp $id
        foreach ($ext in @('','-wal','-shm','-journal')) {
            $f="$tmp\check.db"+$ext
            if ((Get-ObjectKind $f) -eq 'File') {
                [DriveMover.Disk]::AssertRegular($f)
                [IO.File]::SetAttributes($f,[IO.FileAttributes]::Normal)
                [IO.File]::Delete($f)
            }
        }
        [IO.Directory]::Delete($tmp,$false)
    }
}
function Test-ConversationFiles([string]$Path,$Tree,[string]$Temp) {
    $checked=0; $opaque=0
    foreach ($e in $Tree.Entries.Values) {
        if ($e.IsDir) { continue }
        if ($e.Relative -match '(?i)^(.+\.(db|sqlite|sqlite3))-(wal|journal)$' -and !$Tree.Entries.ContainsKey($Matches[1])) {
            throw (T '发现缺主库的日志文件，暂不切换。' 'Orphan database log. Stopped before switching.')
        }
        if ($e.Relative -notmatch '\.(db|sqlite|sqlite3)$') { continue }
        $db="$Path\$($e.Relative)"
        if ([DriveMover.Sqlite]::Header($db)) {
            Read-OfflineDatabase $db $Temp | Out-Null
            $checked++
        } else { $opaque++ }
    }
    Write-Host (T "SQLite 副本自检通过 $checked 个。未识别格式 $opaque 个，仅做文件校验。" "SQLite snapshots passed $checked. Opaque files $opaque (file checks only).")
}
function New-MigrationPlan([string]$Root) {
    Assert-Stopped
    if ((Get-ObjectKind $script:AgyDataRoot) -ne 'Directory') {
        throw (T '找不到普通的 Antigravity App 数据目录。本工具不迁移 IDE 或 CLI 数据。' 'No ordinary Antigravity App profile. IDE and CLI data are outside the move.')
    }
    [DriveMover.Disk]::CheckDirectoryAccess($script:AgyDataRoot,$false)
    $Root=Resolve-Workspace $Root -Migration
    $drive=Get-DriveFacts $Root
    $pool="$Root\_antigravity_data"
    [DriveMover.Disk]::CheckDirectoryAccess([DriveMover.Disk]::Anchor($pool),$false)
    foreach ($base in @($pool,"$Root\_反重力底层数据")) {
        if ((Get-ObjectKind $base) -eq 'Missing') {continue}
        foreach ($child in [DriveMover.Disk]::Children($base)) {
            if ($child -cnotmatch '^[0-9a-f]{32}$' -or (Get-ObjectKind "$script:Store\receipt-$child.json") -ne 'File') {
                throw (T "所选位置存在未登记的旧数据，请选择新的空总目录。$base" "Unregistered data already exists. Choose another empty workspace. $base")
            }
        }
    }
    $children=[DriveMover.Disk]::Children($script:AgyDataRoot)
    foreach($old in $children) {
        if ($old -match '^(brain|conversations|scratch)\.(bak_before_drive_move|adm_link_.+|bak_adm_.+)$') {
            if ($old -match '\.bak_adm_([a-f0-9]{32})$' -and (Get-ObjectKind "$script:Store\receipt-$($Matches[1]).json") -eq 'File') {continue}
            throw (T "发现旧备份或中断痕迹。不要新建空目录，请先查 [1] 和 [9]。$old" "Backup or partial operation detected. Do not create an empty directory. See [1] and [9]. $old")
        }
    }
    $id=[guid]::NewGuid().ToString('N')
    $plan=[pscustomobject]@{
        Schema=1; Id=$id; Op=$id; User=$script:Sid; Source=$script:AgyDataRoot; SourceId=Get-PlainId $script:AgyDataRoot
        Volume=$drive.Volume; Root=$Root; RootId=''; PoolId=''; ReturnRootId=''; Phase='Copying'
        Prior=''; VaultRun=''; Dirs=@(); Created=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
    }
    $present=0
    foreach ($name in $script:MoveTargets) {
        $path="$script:AgyDataRoot\$name"
        $kind=Get-ObjectKind $path
        if ($kind -notin @('Directory','Missing')) {
            throw (T "已有未登记联接或文件，未修改。$path" "Unmanaged junction or file. Left untouched. $path")
        }
        $d=[pscustomobject]@{
            Name=$name; OldId=''; Hash=[DriveMover.Disk]::HashText(''); Files=0; Bytes=[long]0; Need=[long]0; Sql=[long]0
            LiveId=''; LinkId=''; VaultId=''; CurrentHash=''; CurrentNeed=[long]0; CurrentSql=[long]0; ReturnId=''
        }
        if ($kind -eq 'Directory') {
            $present++
            [DriveMover.Disk]::CheckDirectoryAccess($path,$true)
            $d.OldId=Get-PlainId $path
            Write-Host (T "读取并计算 SHA-256  $path" "Reading and hashing  $path")
            $scan=Get-Tree $path $drive.Cluster
            $d.Hash=$scan.Digest; $d.Files=$scan.Files; $d.Bytes=$scan.Bytes; $d.Need=$scan.Allocated
            if ($name -eq 'conversations') { $d.Sql=Get-SqliteBudget $scan }
        }
        $plan.Dirs+=@($d)
    }
    if (!$present) {throw (T '未找到支持的 App 数据目录，未创建空联接。' 'No supported App directories were found. No empty links were created.')}
    return $plan
}
function Show-Plan($Tx) {
    Write-Host (T "源目录  $($Tx.Source)" "Source  $($Tx.Source)")
    $l=Get-Layout $Tx $Tx.Dirs[0]
    Write-Host (T "新数据  $($l.Pool)\live" "New data  $($l.Pool)\live")
    foreach ($d in $Tx.Dirs) {
        $info=if ($d.OldId) {"$($d.Files) / $(Format-SizeMB $d.Bytes)"} else {T '尚不存在，将新建空目录' 'Absent, will start empty'}
        Write-Host "  $($d.Name)   $info"
    }
    $size=[long](($Tx.Dirs|Measure-Object -Property Need -Sum).Sum)
    $db=[long](($Tx.Dirs|Measure-Object -Property Sql -Sum).Sum)
    Assert-Space $Tx.Root $size $db
    Assert-Space $script:AgyDataRoot 0
    Write-Host (T '新副本使用仅限当前用户、管理员与 SYSTEM 的私有目录，不复刻自定义访问权限。请先另做独立备份。' 'New copies use a private directory for this user, administrators and SYSTEM. Custom access rules are not cloned. Keep a separate backup.')
    Write-Host (T "原件先留在源盘。迁完不会立即释放空间。[5] 将快照另存到目标盘，预计再需 $(Format-SizeMB $size)。" "Originals stay on the source drive. [5] stores a second snapshot on the destination, requiring about $(Format-SizeMB $size) more.")
}

function Initialize-Migration($Tx) {
    Assert-Stopped
    $drive=Get-DriveFacts $Tx.Root
    if ($drive.Volume -cne $Tx.Volume) {throw 'Volume changed'}
    Assert-DirectoryId $script:AgyDataRoot $Tx.SourceId
    Test-WriteProbe $script:AgyDataRoot
    Test-WriteProbe $drive.Anchor
    $first=Get-Layout $Tx $Tx.Dirs[0]
    [DriveMover.Disk]::Make("$($Tx.Root)\_antigravity_data")
    $Tx.RootId=Get-PlainId $Tx.Root
    [DriveMover.Disk]::Private($first.Pool,$script:Sid)
    $Tx.PoolId=Get-PlainId $first.Pool
    [DriveMover.Disk]::Make($first.Partial)
    foreach ($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        [DriveMover.Disk]::Make($p.Live)
        Test-WriteProbe $p.Live
        $d.LiveId=Get-PlainId $p.Live
    }
    Write-Transaction $Tx
}
function Save-Receipt($Tx) {
    $path="$script:Store\receipt-$($Tx.Id).json"
    $text=$Tx | ConvertTo-Json -Depth 8
    Write-AtomicText $path $text "$path.prev"
}
function Show-Transaction($Tx) {
    $desc=switch ($Tx.Phase) {
        'Copying'   {T '复制未完成，尚未切换' 'Copy pending, no switch yet'}
        'Switching' {T '正在切换，请先恢复' 'Switch pending, recover first'}
        'Active'    {T '已迁移，原始备份留在源盘' 'Moved, source snapshots retained'}
        'Saving'    {T '正在保存原始快照，尚未清理' 'Snapshot transfer pending'}
        'Retiring'  {T '快照清理未完成' 'Snapshot cleanup pending'}
        'Archived'  {T '已迁移，快照已转存' 'Moved, snapshots offloaded'}
        'ReturnCopy'{T '回迁复制未完成' 'Return copy pending'}
        'Returning' {T '回迁切换未完成' 'Return switch pending'}
        'Returned'  {T '当前数据已回迁，目标盘副本保留' 'Returned, destination copies retained'}
        'Cancelled' {T '计划已取消，暂存副本保留' 'Cancelled, staged files retained'}
    }
    Write-Host "$desc  [$($Tx.Id)]" -ForegroundColor Cyan
    Write-Host "  $($Tx.Root)\_antigravity_data\$($Tx.Id)"
}
function Assert-Stage($Tx,[string]$Mode) {
    Assert-Transaction $Tx
    Assert-Stopped
    [long]$remaining=0
    [long]$extra=0
    $dest=if ($Mode -eq 'Return') { $script:Store } else { $Tx.Root }
    $cluster=(Get-DriveFacts $dest).Cluster
    foreach ($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        if ($Mode -eq 'Move') {
            if ((Get-ObjectKind $p.Backup) -ne 'Missing') {throw "Unexpected backup: $($p.Backup)"}
            if ($d.OldId) {
                Assert-DirectoryId $p.Source $d.OldId
            } elseif ((Get-ObjectKind $p.Source) -ne 'Missing') {throw "New source appeared: $($p.Source)"}
            $target=$p.Live; $destId=$d.LiveId; $size=$d.Need; $extra+=$d.Sql
        } else {
            Assert-ActiveLink $d $p
            if ($Mode -eq 'Return') {
                Assert-DirectoryId $p.Live $d.LiveId
                $target=$p.Return; $destId=$d.ReturnId; $size=$d.CurrentNeed; $extra+=$d.CurrentSql
            } else {
                if (!$d.OldId) {continue}
                Assert-DirectoryId $p.Backup $d.OldId
                $target=$p.Vault; $destId=$d.VaultId; $size=$d.Need; $extra+=$d.Sql
            }
        }
        Assert-DirectoryId $target $destId
        # Estimate only. CopyMissing rehashes every proposed reuse before writing,
        # and a full manifest check follows even for an initially absent source.
        $done=[DriveMover.Disk]::Scan($target,$false,$cluster)
        $remaining+=[Math]::Max([long]0,([long]$size-[long]$done.Allocated))
    }
    Assert-Space $dest $remaining $extra
}
function Copy-Stage($Tx,[string]$Mode) {
    Assert-Stage $Tx $Mode
    $index=0
    foreach ($d in $Tx.Dirs) {
        $index++
        $p=Get-Layout $Tx $d
        $work=$p.Partial
        switch ($Mode) {
            'Move' { $source=$p.Source; $srcId=$d.OldId; $target=$p.Live; $destId=$d.LiveId; $hash=$d.Hash }
            'Return' { $source=$p.Live; $srcId=$d.LiveId; $target=$p.Return; $destId=$d.ReturnId; $hash=$d.CurrentHash; $work=$p.ReturnTemp }
            'Save' { $source=$p.Backup; $srcId=$d.OldId; $target=$p.Vault; $destId=$d.VaultId; $hash=$d.Hash }
        }
        if (!$srcId -and $Mode -eq 'Save') {continue}
        Assert-DirectoryId $target $destId
        if ($srcId) {
            $original=Assert-Tree $source $hash $srcId
            Write-Host (T "[$index/3] $($d.Name)  共 $($original.Files) 个文件，$(Format-SizeMB $original.Bytes)，复制并校验中…" "[$index/3] $($d.Name)  $($original.Files) files, $(Format-SizeMB $original.Bytes). Copying and checking…")
            $written=[DriveMover.Disk]::CopyMissing($source,$target,$work,$original)
            Write-Host (T "  新复制 $written 个，已校验复用 $($original.Files-$written) 个。" "  Copied $written, verified and reused $($original.Files-$written).")
        }
        $staged=Assert-Tree $target $hash $destId
        if ($d.Name -eq 'conversations') {Test-ConversationFiles $target $staged $work}
        Write-EventNote "$($Tx.Id) $Mode $($d.Name) verified"
    }
    Assert-Stopped
}

function Get-SwitchStatus($Tx,$Entry,[bool]$Back) {
    $p=Get-Layout $Tx $Entry
    $kind=Get-ObjectKind $p.Source
    $temp=Get-ObjectKind $p.Link
    Assert-DirectoryId $p.Live $Entry.LiveId
    if ($temp -notin @('Link','Missing')) {throw "Unexpected path: $($p.Link)"}
    if ($temp -eq 'Link') {
        if (!$Entry.LinkId -and !$Back) {
            [DriveMover.Disk]::RequireLink($p.Link,$p.Live,$Entry.LiveId)
            $Entry.LinkId=[DriveMover.Disk]::LinkId($p.Link)
            Write-Transaction $Tx
        }
        Assert-ActiveLink $Entry $p $p.Link
    }
    if ($Back) {
        if ($kind -eq 'Directory') {
            Assert-DirectoryId $p.Source $Entry.ReturnId
            if ((Get-ObjectKind $p.Return) -ne 'Missing') {throw 'Duplicate return staging directory'}
            return 'Done'
        }
        Assert-DirectoryId $p.Return $Entry.ReturnId
        if ($kind -eq 'Link' -and $temp -eq 'Missing') { Assert-ActiveLink $Entry $p; return 'Initial' }
        if ($kind -eq 'Missing' -and $temp -eq 'Link') {return 'Gap'}
    } else {
        $bak=Get-ObjectKind $p.Backup
        if ($kind -eq 'Directory' -and $Entry.OldId -and $bak -eq 'Missing') {
            Assert-DirectoryId $p.Source $Entry.OldId
            return 'Initial'
        }
        if ($Entry.OldId) { Assert-DirectoryId $p.Backup $Entry.OldId }
        elseif ($bak -ne 'Missing') {throw 'Unexpected backup'}
        if ($kind -eq 'Link' -and $temp -eq 'Missing') { Assert-ActiveLink $Entry $p; return 'Done' }
        if ($kind -eq 'Missing') { if ($Entry.OldId) {return 'Gap'}; return 'Initial' }
    }
    throw (T "目录状态与记录不符，保留现状。$($p.Source)" "Unexpected directory state, left untouched. $($p.Source)")
}
function Assert-SwitchSet($Tx,[bool]$Back) {
    Assert-Transaction $Tx
    Assert-Stopped
    foreach ($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        $status=Get-SwitchStatus $Tx $d $Back
        if ($Back) {
            $new=if ($status -eq 'Done') { $p.Source } else { $p.Return }
            Assert-Tree $p.Live $d.CurrentHash $d.LiveId | Out-Null
            Assert-Tree $new $d.CurrentHash $d.ReturnId | Out-Null
        } else {
            Assert-Tree $p.Live $d.Hash $d.LiveId | Out-Null
            if ($d.OldId) {
                $old=if ($status -eq 'Initial') { $p.Source } else { $p.Backup }
                Assert-Tree $old $d.Hash $d.OldId | Out-Null
            }
        }
    }
}
function New-PendingLinks($Tx) {
    foreach ($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        $status=Get-SwitchStatus $Tx $d $false
        if ($status -eq 'Done') {continue}
        if ((Get-ObjectKind $p.Link) -eq 'Missing') {
            # Keep the tiny interval before the reparse data is installed outside
            # the registered switch path. An interruption cannot leave a plain
            # folder masquerading as a pending link.
            $building="$script:AgyDataRoot\.adm-prepare-$([guid]::NewGuid().ToString('N'))"
            [DriveMover.Disk]::CreateLink($building,$p.Live,$d.LiveId)
            [DriveMover.Disk]::Move($building,$p.Link)
            [DriveMover.Disk]::RequireLink($p.Link,$p.Live,$d.LiveId)
            $d.LinkId=[DriveMover.Disk]::LinkId($p.Link)
            Write-Transaction $Tx
        }
        Assert-ActiveLink $d $p $p.Link
    }
}
function Restore-SwitchSet($Tx,[bool]$Back) {
    # Compensation is allowed only when every original and newly active copy
    # still matches the frozen manifest. Never replace data written since then.
    Assert-SwitchSet $Tx $Back
    foreach ($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        $status=Get-SwitchStatus $Tx $d $Back
        if ($status -eq 'Initial') {continue}
        if ($Back) {
            Assert-ActiveLink $d $p $p.Link
            if ($status -eq 'Done') { [DriveMover.Disk]::Move($p.Source,$p.Return) }
            try { [DriveMover.Disk]::Move($p.Link,$p.Source) }
            catch {
                if ((Get-ObjectKind $p.Source) -eq 'Missing') { [DriveMover.Disk]::Move($p.Return,$p.Source) }
                throw
            }
        } else {
            if ($status -eq 'Done') { [DriveMover.Disk]::Move($p.Source,$p.Link) }
            if ($d.OldId) {
                try { [DriveMover.Disk]::Move($p.Backup,$p.Source) }
                catch {
                    if ((Get-ObjectKind $p.Source) -eq 'Missing') { [DriveMover.Disk]::Move($p.Link,$p.Source) }
                    throw
                }
            }
        }
    }
}
function Complete-Switch($Tx,[bool]$Back) {
    Assert-SwitchSet $Tx $Back
    if (!$Back) {New-PendingLinks $Tx}
    try {
        foreach ($d in $Tx.Dirs) {
            Assert-Stopped
            $p=Get-Layout $Tx $d
            $status=Get-SwitchStatus $Tx $d $Back
            if ($status -eq 'Done') { continue }
            Write-EventNote "$($Tx.Id) $($Tx.Phase) $($d.Name) start"
            if ($Back) {
                if ($status -eq 'Initial') { [DriveMover.Disk]::Move($p.Source,$p.Link) }
                try { [DriveMover.Disk]::Move($p.Return,$p.Source) }
                catch {
                    if ((Get-ObjectKind $p.Source) -eq 'Missing') {
                        Assert-ActiveLink $d $p $p.Link
                        [DriveMover.Disk]::Move($p.Link,$p.Source)
                    }
                    throw
                }
                Assert-DirectoryId $p.Source $d.ReturnId
            } else {
                Assert-ActiveLink $d $p $p.Link
                if ($status -eq 'Initial' -and $d.OldId) { [DriveMover.Disk]::Move($p.Source,$p.Backup) }
                try { [DriveMover.Disk]::Move($p.Link,$p.Source) }
                catch {
                    if ($d.OldId -and (Get-ObjectKind $p.Source) -eq 'Missing') {
                        Assert-DirectoryId $p.Backup $d.OldId
                        [DriveMover.Disk]::Move($p.Backup,$p.Source)
                    }
                    throw
                }
                Assert-ActiveLink $d $p
            }
            Write-EventNote "$($Tx.Id) $($Tx.Phase) $($d.Name) done"
        }
        Assert-SwitchSet $Tx $Back
    } catch {
        $failure=$_
        try {
            Restore-SwitchSet $Tx $Back
            Write-Warning (T '已撤销本轮可安全撤销的切换。暂存保留，请用 [9] 继续或取消。' 'Switches reverted. Staging kept. Use [9] to resume or cancel.')
        } catch {
            Write-Warning (T '检测到状态变化，未强行还原。保持客户端关闭，查看 [9]。' 'State changed. No forced overwrite. Keep the app closed and check [9].')
        }
        throw $failure
    }
    if ($Back) {
        foreach ($d in $Tx.Dirs) {
            $p=Get-Layout $Tx $d
            if ((Get-ObjectKind $p.Link) -ne 'Missing') {
                Assert-ActiveLink $d $p $p.Link
                [DriveMover.Disk]::Unlink($p.Link,$p.Live,$d.LiveId)
            }
        }
        Set-Phase $Tx 'Returned'
        Save-Receipt $Tx
        Write-Host (T '最新数据已回迁。目标盘副本及未转存的旧备份均保留。' 'Latest data returned. Destination copies and any old source snapshots were kept.') -ForegroundColor Green
    } else {
        Set-Phase $Tx 'Active'
        try { Save-Preferences $Tx.Root } catch {Write-Warning $_.Exception.Message}
        Write-Host (T '三个目录均已核验并切换。请重开 App 检查新旧会话与附件，退出后再决定是否用 [5] 转存快照。' 'All three paths verified. Reopen the App and check recent and older sessions and attachments. Quit before using [5] to offload snapshots.') -ForegroundColor Green
    }
    Show-Transaction $Tx
}

function Assert-LiveSet($Tx,[switch]$Frozen) {
    Assert-Transaction $Tx
    Assert-Stopped
    foreach ($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        Assert-ActiveLink $d $p
        if ($Frozen) { Assert-Tree $p.Live $d.CurrentHash $d.LiveId | Out-Null }
    }
}
function Start-Move([string]$TargetRoot,[bool]$CheckOnly) {
    $existing=Read-Transaction
    if ($existing -and $existing.Phase -notin @('Returned','Cancelled')) {
        Show-Transaction $existing
        if ($existing.Phase -notin @('Active','Archived')) {throw (T '请先用 [9] 恢复未完成事务。' 'Use [9] to resolve the pending operation first.')}
        if ($TargetRoot -and (Resolve-Workspace $TargetRoot -Migration) -ine $existing.Root) {
            throw (T '已迁移。换盘前请用 [6] 回迁当前数据。' 'Already relocated. Use [6] to return current data before changing drives.')
        }
        Assert-LiveSet $existing
        Write-Host (T '三个已登记联接均指向原目标，无需重复迁移。' 'All three registered links point to the recorded folders. Nothing to move.')
        return
    }
    if (!$TargetRoot) { $TargetRoot=Select-Workspace -Migration }
    $tx=New-MigrationPlan $TargetRoot
    Show-Plan $tx
    if ($CheckOnly) {
        Write-Host (T '只读预检结束。未改设置、数据或事务。写入、改名和联接将在确认后测试。' 'Read-only preflight complete. Settings, data and journal unchanged. Write, rename and junction probes run after confirmation.')
        return
    }
    Ask-Exact (T '复制到上述新位置并切换三个目录，请输入' 'To copy and switch all three paths, type') 'MOVE'
    Initialize-Migration $tx
    Resume-Operation $tx
}
function Start-Return {
    $tx=Read-Transaction
    if (!$tx -or $tx.Phase -notin @('Active','Archived')) {
        throw (T '没有可回迁的已登记迁移。旧版手动联接不自动接管。请查 [1] 或 [9]。' 'No registered live move. Legacy junctions are not adopted automatically. Check [1] or [9].')
    }
    Assert-LiveSet $tx
    $cluster=(Get-DriveFacts $script:Store).Cluster
    [long]$need=0; [long]$peak=0
    $tx.Op=[guid]::NewGuid().ToString('N')
    foreach ($d in $tx.Dirs) {
        $p=Get-Layout $tx $d
        $current=Get-Tree $p.Live $cluster
        if ($d.Files -gt 0 -and $current.Files -eq 0) {throw (T "活动目录异常为空。请保留副本。$($p.Live)" "Live folder unexpectedly empty. Preserve all copies. $($p.Live)")}
        $d.CurrentHash=$current.Digest; $d.CurrentNeed=$current.Allocated; $need+=$current.Allocated
        if ($d.Name -eq 'conversations') { $d.CurrentSql=Get-SqliteBudget $current; $peak=$d.CurrentSql }
        Write-Host "  $($d.Name)   $($current.Files) / $(Format-SizeMB $current.Bytes)"
    }
    Assert-Space $script:Store $need $peak
    Write-Host (T "回迁最新数据到 $script:AgyDataRoot。迁后编辑和新增内容随当前数据一起回迁。旧快照与目标盘副本保留。" "Return the current files to $script:AgyDataRoot, including new sessions and edits. Old snapshots and destination copies stay intact.")
    Ask-Exact (T '确认回迁请输入' 'To return current data, type') 'RETURN'
    Assert-LiveSet $tx -Frozen
    Test-WriteProbe $script:AgyDataRoot
    [DriveMover.Disk]::Private($p.ReturnRoot,$script:Sid)
    $tx.ReturnRootId=Get-PlainId $p.ReturnRoot
    [DriveMover.Disk]::Make($p.ReturnTemp)
    foreach ($d in $tx.Dirs) {
        $p=Get-Layout $tx $d
        [DriveMover.Disk]::Make($p.Return)
        $d.ReturnId=Get-PlainId $p.Return
    }
    $tx.Prior=$tx.Phase
    Set-Phase $tx 'ReturnCopy'
    Resume-Operation $tx
}
function Start-Offload {
    $tx=Read-Transaction
    if (!$tx -or $tx.Phase -ne 'Active') {
        throw (T '没有已登记且待转存的快照。未知备份、旧版备份均不处理。未完成的操作请看 [9]。' 'No registered snapshots to offload. Unknown or legacy backups are left alone. See [9] for pending operations.')
    }
    Assert-LiveSet $tx
    $tx.VaultRun=[guid]::NewGuid().ToString('N')
    [long]$space=0; [long]$peak=0
    foreach ($d in $tx.Dirs) {
        $p=Get-Layout $tx $d
        if (!$d.OldId) {
            if ((Get-ObjectKind $p.Backup) -ne 'Missing') {throw "Unregistered snapshot: $($p.Backup)"}
            continue
        }
        $original=Assert-Tree $p.Backup $d.Hash $d.OldId
        [DriveMover.Disk]::CanRetire($p.Backup,$original)
        $space+=$d.Need; $peak+=$d.Sql
        Write-Host "  $($p.Backup) -> $($p.Vault)"
    }
    Assert-Space $tx.Root $space $peak
    Write-Host (T '先保留源盘原件，在目标盘另存一套快照。核验后仍需单独确认清理。这两套数据将位于同一目标盘，不能防范整盘损坏。' 'Save an independent snapshot folder on the destination first. Cleanup requires separate confirmation. The two copies there do not protect against loss of that drive.') -ForegroundColor Yellow
    Ask-Exact (T '开始转存请输入' 'To copy the snapshots, type') 'SAVE'
    Assert-LiveSet $tx
    [DriveMover.Disk]::Private("$($p.Pool)\originals-$($tx.VaultRun)",$script:Sid)
    foreach ($d in $tx.Dirs) {
        if (!$d.OldId) { continue }
        $p=Get-Layout $tx $d
        [DriveMover.Disk]::Make($p.Vault)
        $d.VaultId=Get-PlainId $p.Vault
    }
    Set-Phase $tx 'Saving'
    Resume-Operation $tx
}
function Confirm-Retirement($Tx) {
    Assert-LiveSet $Tx
    $changes=0; [long]$total=0
    foreach($d in $Tx.Dirs) {
        $p=Get-Layout $Tx $d
        $active=Get-Tree $p.Live
        $d.CurrentHash=$active.Digest
        if (!$d.OldId) { continue }
        if ($d.Files -gt 0 -and !$active.Files) {throw (T "活动数据异常为空，阻止清理。$($p.Live)" "Empty live data. Cleanup blocked. $($p.Live)")}
        if ($d.Name -eq 'conversations') {Test-ConversationFiles $p.Live $active $p.Partial}
        $archive=Assert-Tree $p.Vault $d.Hash $d.VaultId
        $changed=[DriveMover.Disk]::Different($archive,$active)
        $changes+=$changed
        if ((Get-ObjectKind $p.Backup) -eq 'Missing' -and $Tx.Phase -eq 'Retiring') {continue}
        Assert-DirectoryId $p.Backup $d.OldId
        $old=Get-Tree $p.Backup
        if (($Tx.Phase -ne 'Retiring' -and $old.Digest -cne $d.Hash) -or [DriveMover.Disk]::Different($old,$archive)) {
            throw (T '源盘快照内容变化，未清理。' 'Source snapshot changed. No cleanup.')
        }
        [DriveMover.Disk]::CanRetire($p.Backup,$old)
        $total+=$old.Bytes
        Write-Host "  $($d.Name)  $(Format-SizeMB $old.Bytes)   $($p.Vault)"
    }
    Write-Host (T "可释放约 $(Format-SizeMB $total)。目标盘会同时保留活动数据和原快照，请先验证会话并另做独立备份。" "About $(Format-SizeMB $total) can be reclaimed. Both copies will be on the destination. Verify sessions and keep a separate backup.") -ForegroundColor Yellow
    if ($changes -gt 0) {
        Write-Warning (T "与原快照相比，活动目录中有 $changes 项已变化或缺失。请先确认变化符合预期。" "$changes original entries have changed or disappeared in the live data. Verify the differences first.")
        Ask-Exact (T '已核对差异并同意只清理源盘旧副本，输入' 'To acknowledge these changes, type') 'CHANGED'
    }
    Ask-Exact (T '确认只移除已转存的源盘旧副本，请输入大写' 'To remove only the verified source snapshots, type uppercase') 'YES'
    Assert-LiveSet $Tx -Frozen
    foreach($d in $Tx.Dirs) {
        if (!$d.OldId) {continue}
        $p=Get-Layout $Tx $d
        Assert-Tree $p.Vault $d.Hash $d.VaultId | Out-Null
        if ($Tx.Phase -ne 'Retiring') {
            $checked=Assert-Tree $p.Backup $d.Hash $d.OldId
            [DriveMover.Disk]::CanRetire($p.Backup,$checked)
        }
    }
    Set-Phase $Tx 'Retiring'
    foreach ($d in $Tx.Dirs) {
        if (!$d.OldId) {continue}
        $p=Get-Layout $Tx $d
        if ((Get-ObjectKind $p.Backup) -eq 'Missing') {continue}
        Assert-Stopped
        Assert-ActiveLink $d $p
        Assert-Tree $p.Live $d.CurrentHash $d.LiveId | Out-Null
        $archive=Assert-Tree $p.Vault $d.Hash $d.VaultId
        [DriveMover.Disk]::Retire($p.Backup,$d.OldId,$archive)
        Write-EventNote "$($Tx.Id) $($d.Name) snapshot offloaded"
    }
    Set-Phase $Tx 'Archived'
    Write-Host (T "转存完成，原始快照位置 $($p.Pool)\originals-$($Tx.VaultRun)" "Original snapshots retained at $($p.Pool)\originals-$($Tx.VaultRun)") -ForegroundColor Green
}
function Resume-Operation($Tx) {
    Assert-Transaction $Tx
    if ($Tx.Phase -eq 'Copying') { Copy-Stage $Tx 'Move'; Set-Phase $Tx 'Switching' }
    if ($Tx.Phase -eq 'ReturnCopy') { Copy-Stage $Tx 'Return'; Set-Phase $Tx 'Returning' }
    switch ($Tx.Phase) {
        'Switching' {Complete-Switch $Tx $false}
        'Returning' {Complete-Switch $Tx $true}
        'Saving' {Copy-Stage $Tx 'Save'; Confirm-Retirement $Tx}
        'Retiring' {Confirm-Retirement $Tx}
        default {Show-Transaction $Tx}
    }
}
function Stop-PendingOperation($Tx) {
    Assert-Transaction $Tx
    Assert-Stopped
    if ($Tx.Phase -eq 'Retiring') {throw (T '已经开始清理。请用 RESUME 逐项复核并完成。' 'Cleanup started. Use RESUME to recheck and finish.')}
    if ($Tx.Phase -in @('Switching','Returning')) {
        $back=$Tx.Phase -eq 'Returning'
        $states=@(foreach ($d in $Tx.Dirs) { Get-SwitchStatus $Tx $d $back })
        # Before any switch, a changed source is a reason to abandon staging.
        # Once a switch has occurred compensation requires both full manifests.
        if ($states -contains 'Done' -or $states -contains 'Gap') { Restore-SwitchSet $Tx $back }
    }
    if ($Tx.Phase -in @('Copying','Switching')) {
        foreach ($d in $Tx.Dirs) {
            $p=Get-Layout $Tx $d
            if ($d.OldId) { Assert-DirectoryId $p.Source $d.OldId }
            elseif ((Get-ObjectKind $p.Source) -ne 'Missing') { throw 'Unexpected source' }
            if ((Get-ObjectKind $p.Link) -ne 'Missing') {
                Assert-ActiveLink $d $p $p.Link
                [DriveMover.Disk]::Unlink($p.Link,$p.Live,$d.LiveId)
            }
        }
        Set-Phase $Tx 'Cancelled'
        Save-Receipt $Tx
    } else {
        Assert-LiveSet $Tx
        if ($Tx.Phase -eq 'Saving') { Set-Phase $Tx 'Active' }
        elseif ($Tx.Prior -in @('Active','Archived')) {Set-Phase $Tx $Tx.Prior}
        else {throw 'Unexpected previous phase'}
    }
    Write-Host (T '已停止待处理操作。工作副本保留，未删除用户数据。' 'Pending operation stopped. Staged copies retained. No user data deleted.')
    Show-Transaction $Tx
}
function Start-Recovery {
    $tx=Read-Transaction
    if (!$tx) {Write-Host (T '未找到可恢复的事务。旧版联接和备份只做体检。' 'No journal to resume. Legacy links and backups are inspection only.');return}
    Show-Transaction $tx
    if ($tx.Phase -in @('Active','Archived','Cancelled','Returned')) {return}
    $answer=Read-Host (T 'RESUME 继续，CANCEL 尝试撤销未完成的切换，其他输入退出' 'RESUME to continue, CANCEL to undo pending changes, or Enter to leave')
    if ($answer -ceq 'RESUME') {Resume-Operation $tx}
    elseif ($answer -ceq 'CANCEL') {Stop-PendingOperation $tx}
}
