param(
    [string]$TargetRoot,
    [ValidateSet('zh','en')][string]$Lang='zh',
    [string]$OutputDir,
    [switch]$IncludePreview,
    [switch]$IncludeUploads
)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
. "$PSScriptRoot\common.ps1"
. "$PSScriptRoot\transaction.ps1"

function Get-ArchiveBrain {
    $tx=Read-Transaction
    if ($tx -and $tx.Phase -notin @('Cancelled','Returned')) {
        if ($tx.Phase -notin @('Active','Archived')) {throw (T '请先用 [9] 处理未完成操作。' 'Resolve the pending operation with [9] first.')}
        Assert-LiveSet $tx
        return (Get-Layout $tx $tx.Dirs[0]).Live
    }
    $path="$script:AgyDataRoot\brain"
    if ((Get-ObjectKind $path) -notin @('Directory','Missing')) {throw (T '不读取未登记的 brain 联接。' 'Refusing to follow an unregistered brain link.')}
    return $path
}
function Get-SessionDate([string]$Raw) {
    $stamp=[DateTimeOffset]::MinValue
    $value=$Raw.Trim() -replace '(\.\d{7})\d+','$1'
    if ($value -match '^\d{4}-\d\d-\d\d([T ]\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)?)?$' -and
        [DateTimeOffset]::TryParse($value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeLocal,[ref]$stamp)) {
        return $stamp.ToLocalTime().ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
    }
    return 'unknown-date'
}
function Get-TitleLeaf([string]$Title) {
    $v=($Title -replace '[\\/:*?"<>|\x00-\x1f\u202a-\u202e\u2066-\u2069]','_' -replace '\s+',' ').Trim().Trim('.').Trim()
    if (!$v) {return 'untitled'}
    if ($v.Length -gt 50) { $v=$v.Substring(0,50); if ([char]::IsHighSurrogate($v[49])) {$v=$v.Substring(0,49)} }
    if ($v -match '^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])\s*(\.|$)') {$v='_'+$v}
    return $v
}
function ConvertTo-SafeMarkdown([string]$Value) {
    $clean=($Value -replace '[\x00-\x1f\u202a-\u202e\u2066-\u2069]',' ').Trim()
    $clean=$clean.Replace('&','&amp;').Replace('<','&lt;').Replace('>','&gt;').Replace('|','&#124;')
    return ($clean -replace '([\\*_\[\]{}()#~!$\x60])','\$1')
}
function Get-ExportFiles([string]$Folder,[bool]$Uploads,[long]$Cluster) {
    if ((Get-ObjectKind $Folder) -eq 'Missing') {return}
    foreach ($name in [DriveMover.Disk]::Children($Folder)) {
        if ($name -eq '.system_generated' -or ($name -eq '.user_uploaded' -and !$Uploads)) {continue}
        $file="$Folder\$name"
        $kind=Get-ObjectKind $file
        if ($kind -eq 'Directory') {
            if ($name -notin @('scratch','.user_uploaded')) {continue}
            $prefix=if ($name -eq 'scratch') {'work'} else {'uploads'}
            $tree=Get-Tree $file $Cluster
            foreach ($item in $tree.Entries.Values) {
                if ($item.IsDir -or ($prefix -eq 'work' -and $item.Relative -match '\.metadata\.json$|\.resolved(\.\d+)?$')) {continue}
                [pscustomobject]@{Source="$file\$($item.Relative)";Relative="$prefix\$($item.Relative)";Item=$item}
            }
        } elseif ($kind -eq 'File') {
            if ($name -match '\.metadata\.json$|\.resolved(\.\d+)?$') {continue}
            [pscustomobject]@{Source=$file;Relative="outputs\$name";Item=[DriveMover.Disk]::FileItem($file,$true)}
        } else {throw (T "发现联接或路径变化，终止导出。$file" "Unexpected link or changed path. Export stopped. $file")}
    }
}
function Get-IndexStamp([string]$Path) {
    $values=foreach ($f in @($Path,"$Path-wal","$Path-journal")) {
        if ((Get-ObjectKind $f) -eq 'Missing') {'-'}
        else { [DriveMover.Disk]::AssertRegular($f); [DriveMover.Disk]::FileItem($f,$true).Hash }
    }
    return $values -join ','
}
function Start-Export {
    Assert-Stopped
    if ($OutputDir -and $TargetRoot) {throw 'Choose either -TargetRoot or -OutputDir'}
    $interactive=!($OutputDir -or $TargetRoot)
    $preview=[bool]$IncludePreview
    $uploads=[bool]$IncludeUploads
    if ($OutputDir) { $output=Resolve-Workspace $OutputDir }
    else {
        $root=if ($TargetRoot) {Resolve-Workspace $TargetRoot} else {Select-Workspace}
        $output=Resolve-Workspace "$root\non-project-chats"
    }
    Write-Warning (T '导出内容包含明文标题、会话 ID、顶层产物和工作文件。请选私有目录，不要直接分享。这里只导出摘要和产物，不含完整聊天记录。' 'Plaintext titles, IDs, top-level outputs and work files will be exported. Use private storage. This is a summary and file export, not a full transcript.')
    if ($interactive) {
        $choice=Read-Host (T '回车只导出基本内容。另含预览输入 PREVIEW，上传素材输入 UPLOADS，两者都要输入 BOTH，Q 取消' 'Enter for basics. PREVIEW includes text previews, UPLOADS adds attachments, BOTH adds both, Q cancels')
        if ($null -eq $choice -or $choice -cnotin @('','PREVIEW','UPLOADS','BOTH')) {throw (T '已取消。' 'Cancelled.')}
        $preview=$choice -cin @('PREVIEW','BOTH')
        $uploads=$choice -cin @('UPLOADS','BOTH')
    }
    $brain=Get-ArchiveBrain
    $db="$script:AgyDataRoot\conversation_summaries.db"
    if ((Get-ObjectKind $db) -ne 'File') {throw (T '未找到可用的 App 会话索引。未创建替代库，未改动历史导出。' 'No usable App summary index. No replacement created. Existing exports are unchanged.')}
    $stamp=Get-IndexStamp $db
    $tempSize=[DriveMover.Disk]::FileItem($db,$true).Bytes
    if ((Get-ObjectKind "$db-wal") -eq 'File') { $tempSize+=[DriveMover.Disk]::FileItem("$db-wal",$true).Bytes }
    Assert-Space $script:Store $tempSize
    $rows=@(Read-OfflineDatabase $db $script:Store -Index -Preview:$preview)
    if (!$rows.Count) {Write-Host (T '未匹配到无项目顶层会话，未创建导出。' 'No matching non-project parent sessions. No export created.');return}
    $disk=Get-DriveFacts $output
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $jobs=[Collections.Generic.List[object]]::new()
    [long]$needed=$disk.Cluster
    [long]$count=0
    foreach ($row in $rows) {
        if ($row.Id -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -or !$seen.Add($row.Id)) {
            throw (T '发现不支持或重复的会话编号，未输出混合目录。' 'Unsupported or duplicate session ID. Export stopped before mixing files.')
        }
        $date=Get-SessionDate $row.LastModified
        if ($date -eq 'unknown-date') {Write-Warning (T '无法解析会话日期，已归入 unknown-date。' 'Unrecognized session date. Grouped under unknown-date.')}
        $name="$(Get-TitleLeaf $row.Title) - $($row.Id)"
        $files=@(Get-ExportFiles "$brain\$($row.Id)" $uploads $disk.Cluster)
        foreach ($file in $files) {
            $needed+=$file.Item.Bytes+$disk.Cluster*($file.Relative.Split('\').Length)
            $count++
        }
        $needed+=4*$disk.Cluster+4*($row.Title.Length+$row.Preview.Length)+1024
        $jobs.Add([pscustomobject]@{Row=$row; Date=$date; Leaf=$name; Files=$files})
    }
    Write-Host (T "  $output  ·  $($jobs.Count) 个会话，$count 个文件" "  $output  ·  $($jobs.Count) sessions, $count files")
    Write-Host (T "  包含预览 $preview  包含上传素材 $uploads" "  Previews $preview  Uploads $uploads")
    Assert-Space $output $needed
    if ($interactive) {Ask-Exact (T '确认生成新导出请输入' 'To create a new export, type') 'EXPORT'}
    Assert-Stopped
    if ((Get-DriveFacts $output).Volume -cne $disk.Volume -or (Get-ArchiveBrain) -ine $brain) {throw 'Storage changed'}
    [DriveMover.Disk]::Make($output)
    $run=(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,12)
    $pending="$output\.partial-$run"
    $final="$output\export-$run"
    [DriveMover.Disk]::Private($pending,$script:Sid)
    $pendingId=Get-PlainId $pending
    $list=[Text.StringBuilder]::new()
    [void]$list.AppendLine((T '# 无项目会话 · 索引与产物' '# Non-project sessions · index and files'))
    [void]$list.AppendLine()
    foreach ($job in $jobs) {
        $row=$job.Row
        $dir="$pending\$($job.Date)\$($job.Leaf)"
        [DriveMover.Disk]::Make($dir)
        foreach ($file in $job.Files) {
            $dst="$dir\$($file.Relative)"
            [DriveMover.Disk]::Make($dst.Substring(0,$dst.LastIndexOf('\')))
            [DriveMover.Disk]::CopyOne($file.Source,$dst,$file.Item)
        }
        $title=ConvertTo-SafeMarkdown $row.Title
        if (!$title) {$title=T '未命名会话' 'Untitled session'}
        $steps=if ($row.Steps -match '^\d+$') {$row.Steps} else {'?'}
        $lines=@(
            "# $title"
            ''
            (T "- 会话 ID  $($row.Id)" "- Session ID  $($row.Id)")
            (T "- 最后活动日期  $($job.Date)" "- Last active  $($job.Date)")
            (T "- 步数  $steps" "- Steps  $steps")
            (T "- 导出文件  $($job.Files.Count)" "- Exported files  $($job.Files.Count)")
        )
        if ($preview -and $row.Preview) {
            $lines+=@('',(T '## 预览' '## Preview'),'',(ConvertTo-SafeMarkdown $row.Preview))
        }
        [DriveMover.Disk]::WriteNew("$dir\session-info.md",(($lines+@('')) -join [Environment]::NewLine))
        # .NET Framework leaves parentheses unescaped in EscapeDataString.
        $segment=[Uri]::EscapeDataString($job.Leaf).Replace('(','%28').Replace(')','%29')
        $href="$($job.Date)/$segment/session-info.md"
        [void]$list.AppendLine("- $($job.Date) · [$title]($href) · $($job.Files.Count)")
    }
    [DriveMover.Disk]::WriteNew("$pending\INDEX.md",$list.ToString())
    Assert-Stopped
    if ((Get-ArchiveBrain) -ine $brain -or (Get-IndexStamp $db) -cne $stamp) {
        throw (T "索引已变化，导出未完成。暂存位置  $pending" "Index changed. Incomplete export at  $pending")
    }
    Assert-DirectoryId $pending $pendingId
    [DriveMover.Disk]::Move($pending,$final)
    Write-Host (T "导出完成。请打开  $final\INDEX.md" "Export complete. Open  $final\INDEX.md") -ForegroundColor Green
}
Invoke-Exclusive -Operation { Start-Export }
