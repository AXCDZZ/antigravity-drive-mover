param(
    [string]$TargetRoot,
    [string]$Lang = "zh"
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot "common.ps1")
Set-UiLang $Lang

Write-Host ""
Write-Host (T "================ 一键安装自动落盘全局规则 ================" "======== Install Auto-Storage Custom Drive Rule =========") -ForegroundColor Cyan

if ([string]::IsNullOrWhiteSpace($TargetRoot)) {
    $TargetRoot = Select-TargetRootInteractive
} else {
    $v = Test-ValidTargetRoot $TargetRoot
    if (-not $v.Ok) { throw $v.Reason }
    $TargetRoot = $v.Path
    Save-LocalConfig -WorkspaceRoot $TargetRoot
}

$tplName = if ($script:Lang -eq "en") { "project-storage-rule.en.template.md" } else { "project-storage-rule.zh.template.md" }
$templatePath = Join-Path $script:ToolRoot "templates\$tplName"
if (-not (Test-Path -LiteralPath $templatePath)) {
    throw (T "未找到规则模板文件: $templatePath" "Rule template not found: $templatePath")
}

$archiveSub = Get-ArchiveSubDirName
New-Item -ItemType Directory -Path $script:AgyRulesDir -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $TargetRoot $archiveSub) -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $TargetRoot "_cache") -Force | Out-Null

$ruleFile = Join-Path $script:AgyRulesDir "project-storage-custom-drive.md"
$content = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
$rendered = $content.Replace("{{ROOT_DIR}}", $TargetRoot)

if (Test-Path -LiteralPath $ruleFile) {
    $bakFile = "$ruleFile.bak_" + (Get-Date -Format "yyyyMMdd_HHmmss")
    Copy-Item -LiteralPath $ruleFile -Destination $bakFile -Force
    Write-Host (T "[备份] 已备份原有规则到: $bakFile" "[Backup] Saved previous rule to: $bakFile") -ForegroundColor DarkGray
}

[System.IO.File]::WriteAllText($ruleFile, $rendered, [System.Text.UTF8Encoding]::new($false))
Write-Log "Installed $tplName to $ruleFile with ROOT_DIR=$TargetRoot"

Write-Host (T "[完成] 已写入全局规则: $ruleFile" "[Done] Global rule installed: $ruleFile") -ForegroundColor Green
Write-Host ""
Write-Host (T "生效后的自动存储约定：" "Active storage conventions:") -ForegroundColor White
Write-Host (T "  - 无项目聊天产物 -> $TargetRoot\$archiveSub\YYYY-MM-DD\<主题>\" "  - Non-project chats -> $TargetRoot\$archiveSub\YYYY-MM-DD\<topic>\") -ForegroundColor Cyan
Write-Host (T "  - 新建正式项目   -> $TargetRoot\<项目名>\" "  - New projects      -> $TargetRoot\<project-name>\") -ForegroundColor Cyan
Write-Host (T "  - 大文件/缓存    -> $TargetRoot\_cache\" "  - Cache / large tmp -> $TargetRoot\_cache\") -ForegroundColor Cyan
Write-Host (T "提示：新开一条 Antigravity 对话即可自动生效。" "Tip: Takes effect automatically in your next Antigravity conversation.") -ForegroundColor Gray
