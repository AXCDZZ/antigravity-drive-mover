param(
    [string]$Lang = "zh"
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot "common.ps1")
Set-UiLang $Lang

function New-TargetDesktopShortcut {
    param([string]$TargetRoot)
    $desktop = [Environment]::GetFolderPath("Desktop")
    $lnkName = T "Antigravity项目(快速入口).lnk" "Antigravity Projects (Shortcut).lnk"
    $lnkPath = Join-Path $desktop $lnkName
    New-Item -ItemType Directory -Path $TargetRoot -Force | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($lnkPath)
    $shortcut.TargetPath = $TargetRoot
    $shortcut.Description = T "打开 Antigravity 迁移后的项目与非项目聊天总目录" "Open your relocated Antigravity projects and non-project chats folder"
    $shortcut.Save()
    Write-Host (T "[完成] 已在桌面创建快捷方式: $lnkPath -> $TargetRoot" "[Done] Desktop shortcut created: $lnkPath -> $TargetRoot") -ForegroundColor Green
    Start-Process explorer.exe $TargetRoot
}

while ($true) {
    Clear-Host
    $cfg = Load-LocalConfig
    $curTarget = if ($cfg -and $cfg.workspaceRoot) { $cfg.workspaceRoot } else { (T "（尚未设置，操作时会自动引导选择）" "(Not set yet — you will be guided to pick one)") }
    $langLabel = if ($script:Lang -eq "en") { "English (EN)" } else { "简体中文 (ZH)" }

    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host (T "        Antigravity Drive Mover · 反重力迁盘与会话整理助手" "       Antigravity Drive Mover · Session Relocator & Archiver") -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host (T "  当前目标总目录: $curTarget" "  Target Root  : $curTarget") -ForegroundColor Yellow
    Write-Host (T "  当前界面语言  : $langLabel" "  UI Language  : $langLabel") -ForegroundColor DarkCyan
    Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host (T "  [1] 一键体检（只读检查 C 盘占用、迁移状态与硬盘剩余空间）" "  [1] Health Check (Read-only disk usage, links & drive space)") -ForegroundColor White
    Write-Host (T "  [2] 一键迁移底层会话数据到指定盘（brain / conversations / scratch）" "  [2] Migrate Session Data to Target Drive (brain / conversations / scratch)") -ForegroundColor Green
    Write-Host (T "  [3] 按日期归档历史无项目对话（生成 非项目聊天\YYYY-MM-DD\ 与目录索引）" "  [3] Archive Non-Project Chats by Date (YYYY-MM-DD folders + index)") -ForegroundColor White
    Write-Host (T "  [4] 一键安装自动落盘全局规则（以后新项目/无项目聊天自动存目标盘）" "  [4] Install Auto-Storage Global Rule (default future files to target drive)") -ForegroundColor White
    Write-Host (T "  [5] 确认迁移正常后，安全清理 C 盘旧备份释放空间" "  [5] Clean Old C: Migration Backups (reclaim C: space after verifying)") -ForegroundColor Yellow
    Write-Host (T "  [6] 一键无损回滚，恢复 C 盘原状（反悔药）" "  [6] One-Click Lossless Rollback to C: (undo migration safely)") -ForegroundColor Magenta
    Write-Host (T "  [7] 在桌面创建目标目录快捷方式并打开文件夹" "  [7] Create Desktop Shortcut & Open Target Folder") -ForegroundColor White
    Write-Host (T "  [8] 更改/重新选择目标盘与总目录" "  [8] Change / Reselect Target Drive & Root Folder") -ForegroundColor White
    Write-Host (T "  [L] 切换语言 / Switch Language (中文 <-> English)" "  [L] Switch Language / 切换语言 (English <-> 中文)") -ForegroundColor Cyan
    Write-Host (T "  [0] 退出" "  [0] Exit") -ForegroundColor DarkGray
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host ""

    $choice = (Read-Host (T "请输入功能编号 (0-8 / L)" "Enter option (0-8 / L)")).Trim()

    try {
        switch -Regex ($choice) {
            "^1$" { Show-HealthCheck }
            "^2$" { & (Join-Path $PSScriptRoot "migrate.ps1") -Lang $script:Lang }
            "^3$" { & (Join-Path $PSScriptRoot "archive_wrapper.ps1") -Lang $script:Lang }
            "^4$" { & (Join-Path $PSScriptRoot "install_rule.ps1") -Lang $script:Lang }
            "^5$" { & (Join-Path $PSScriptRoot "cleanup.ps1") -Lang $script:Lang }
            "^6$" { & (Join-Path $PSScriptRoot "rollback.ps1") -Lang $script:Lang }
            "^7$" {
                $t = Select-TargetRootInteractive
                New-TargetDesktopShortcut -TargetRoot $t
            }
            "^8$" { Select-TargetRootInteractive -ForceReselect | Out-Null }
            "^[Ll]$" {
                if ($script:Lang -eq "zh") { Set-UiLang "en" } else { Set-UiLang "zh" }
                continue
            }
            "^0$" {
                Write-Host (T "再见！" "Goodbye!") -ForegroundColor Cyan
                exit 0
            }
            default {
                Write-Host (T "无效选项，请输入 0-8 或 L。" "Invalid option. Please enter 0-8 or L.") -ForegroundColor Yellow
            }
        }
    } catch {
        Write-Host ""
        Write-Host (T "[出错] $($_.Exception.Message)" "[Error] $($_.Exception.Message)") -ForegroundColor Red
        Write-Log "Menu action [$choice] failed: $($_.Exception.Message)" "ERROR"
    }

    Write-Host ""
    Read-Host (T "按 Enter 返回主菜单" "Press Enter to return to main menu") | Out-Null
}
