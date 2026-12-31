param([ValidateSet('zh','en')][string]$Lang='zh')
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
. "$PSScriptRoot\common.ps1"
. "$PSScriptRoot\transaction.ps1"
. "$PSScriptRoot\health.ps1"

function New-TargetDesktopShortcut {
    $folder=Select-Workspace
    [DriveMover.Disk]::RequireDir($folder)
    $desktop=[Environment]::GetFolderPath('Desktop')
    [DriveMover.Disk]::RequireDir($desktop)
    $file="$desktop\Antigravity Projects.lnk"
    if ((Get-ObjectKind $file) -ne 'Missing') {throw (T "已存在，未覆盖。$file" "Already exists. Left untouched. $file")}
    Write-Host "  $file -> $folder"
    Ask-Exact (T '在桌面创建快捷方式请输入' 'To create the desktop shortcut, type') 'LINK'
    $temp="$desktop\.adm-$([guid]::NewGuid().ToString('N')).lnk"
    $shell=New-Object -ComObject WScript.Shell
    $shortcut=$shell.CreateShortcut($temp)
    $shortcut.TargetPath=$folder
    $shortcut.Save()
    [DriveMover.Disk]::Move($temp,$file)
    Write-Host (T '快捷方式已创建。' 'Shortcut created.') -ForegroundColor Green
}
function Set-PreferredWorkspace {
    $folder=Select-Workspace -Reselect
    Write-Host (T "新默认位置  $folder。已迁移的目录、旧的导出与已安装规则不会改变。" "New default  $folder. Existing links, exports and installed rules will stay where they are.")
    Ask-Exact (T '保存默认位置请输入' 'To save this preference, type') 'SET'
    Invoke-Exclusive -Operation { Save-Preferences $folder }
}
while ($true) {
    Write-Host ''
    Write-Host (T "  反重力迁盘助手 $script:Version  ·  Windows" "  Antigravity Drive Mover $script:Version  ·  Windows") -ForegroundColor Cyan
    Write-Host '  -------------------------------------------------------------' -ForegroundColor DarkGray
    $prefs=Read-Preferences
    $preferred=if ($prefs.workspaceRoot) { $prefs.workspaceRoot } else { T '未选择' 'Not set' }
    Write-Host (T "  默认总目录  $preferred" "  Default workspace  $preferred")
    try {
        $tx=Read-Transaction
        if ($tx) { Show-Transaction $tx }
        if ($tx -and $tx.Phase -notin @('Active','Archived','Cancelled','Returned')) {
            Write-Host (T '  先退出客户端，用 [9] 处理上次中断。' '  Keep the app closed and use [9] to resolve the interrupted operation first.') -ForegroundColor Yellow
        }
    } catch {Write-Warning $_.Exception.Message}
    Write-Host (T '  [1] 只读体检 · 查看实际位置、大小和可用卷' '  [1] Inspect paths, sizes and drives (read only)')
    Write-Host (T '  [2] 迁移 App 数据 · 先看计划，确认后复制和切换' '  [2] Move App data · review the plan before copying') -ForegroundColor Green
    Write-Host (T '  [3] 导出无项目会话索引与产物 · 可选预览和上传文件' '  [3] Export non-project summaries and files · optional previews/uploads')
    Write-Host (T '  [4] 查看、安装或撤销全局存储偏好规则' '  [4] Review, install or undo the global storage preference')
    Write-Host (T '  [5] 转存旧快照 · 核验后确认释放源盘空间' '  [5] Offload snapshots · confirm cleanup after verification') -ForegroundColor Yellow
    Write-Host (T '  [6] 回迁最新数据 · 保留目标盘副本' '  [6] Return the latest files · keep destination copies')
    Write-Host (T '  [7] 为已有总目录创建桌面快捷方式' '  [7] Create a desktop shortcut for an existing workspace')
    Write-Host (T '  [8] 修改默认总目录 · 不移动数据' '  [8] Change the default workspace · moves no data')
    Write-Host (T '  [9] 恢复或撤销中断的操作' '  [9] Resume or cancel an interrupted operation') -ForegroundColor Cyan
    Write-Host (T '  [L] English    [0] 退出' '  [L] 简体中文    [0] Exit')
    $choice=Read-Host (T '请选择' 'Select')
    if ($null -eq $choice -or $choice.Trim() -in @('0','Q')) {break}
    if ($choice.Trim() -eq 'L') {
        if ($script:Lang -eq 'zh') {Set-UiLang 'en'} else {Set-UiLang 'zh'}
        continue
    }
    try {
        switch ($choice.Trim()) {
            '1' { Invoke-Exclusive -ReadOnly -Operation {Show-HealthCheck} }
            '2' { & "$PSScriptRoot\migrate.ps1" -Lang $script:Lang }
            '3' { & "$PSScriptRoot\archive_wrapper.ps1" -Lang $script:Lang }
            '4' { & "$PSScriptRoot\install_rule.ps1" -Lang $script:Lang }
            '5' { & "$PSScriptRoot\cleanup.ps1" -Lang $script:Lang }
            '6' { & "$PSScriptRoot\rollback.ps1" -Lang $script:Lang }
            '7' { New-TargetDesktopShortcut }
            '8' { Set-PreferredWorkspace }
            '9' { & "$PSScriptRoot\recovery.ps1" -Lang $script:Lang }
            default {Write-Warning (T '请输入 0 到 9 或 L。' 'Select 0 to 9 or L.')}
        }
    } catch {
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        Write-Host (T '  如有中断，请先退出客户端，保留全部副本并查看 [9]。' '  If interrupted, keep the app closed, preserve all copies and check [9].')
    }
    Read-Host (T '回车返回菜单' 'Press Enter to return') | Out-Null
}
