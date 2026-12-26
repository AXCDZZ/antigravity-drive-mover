param(
    [string]$TargetRoot,
    [string]$Lang = "zh"
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot "common.ps1")
Set-UiLang $Lang

Write-Host ""
Write-Host (T "================ 按日期归档历史无项目对话 ================" "========= Archive Non-Project Conversations by Date =========") -ForegroundColor Cyan

if ([string]::IsNullOrWhiteSpace($TargetRoot)) {
    $TargetRoot = Select-TargetRootInteractive
} else {
    $v = Test-ValidTargetRoot $TargetRoot
    if (-not $v.Ok) { throw $v.Reason }
    $TargetRoot = $v.Path
    Save-LocalConfig -WorkspaceRoot $TargetRoot
}

$outDir = Join-Path $TargetRoot (Get-ArchiveSubDirName)
Write-Host (T "归档目录: $outDir" "Archive Folder: $outDir")
Write-Host (T "安全说明: 仅以只读方式读取历史记录并复制产物，不改动原聊天数据。" "Safety Notice : Read-only export; your original chat history will not be modified.") -ForegroundColor Green
Write-Host ""

$engineUsed = $null

$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if ($nodeCmd) {
    $verStr = (& node -v 2>$null)
    if ($verStr -match '^v(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        if ($major -gt 22 -or ($major -eq 22 -and $minor -ge 5)) {
            $engineUsed = "node"
            Write-Host (T "[引擎] 检测到 Node.js $verStr，开始归档..." "[Engine] Detected Node.js $verStr, archiving...") -ForegroundColor Cyan
            $mjs = Join-Path $PSScriptRoot "archive_non_project.mjs"
            & node --no-warnings $mjs $outDir $script:Lang
            if ($LASTEXITCODE -ne 0) { throw "Node archive script failed (exit=$LASTEXITCODE)" }
        }
    }
}

if (-not $engineUsed) {
    $pyCandidates = @("py", "python3", "python")
    foreach ($c in $pyCandidates) {
        $cmd = Get-Command $c -ErrorAction SilentlyContinue
        if (-not $cmd) { continue }
        if ($cmd.Source -like "*\Microsoft\WindowsApps\*") { continue }
        $pyCheck = if ($c -eq "py") { & py -3 --version 2>$null } else { & $c --version 2>$null }
        if ($LASTEXITCODE -eq 0 -and $pyCheck -match "Python 3") {
            $engineUsed = $c
            Write-Host (T "[引擎] 检测到 $pyCheck，开始归档..." "[Engine] Detected $pyCheck, archiving...") -ForegroundColor Cyan
            $pyScript = Join-Path $PSScriptRoot "archive_non_project.py"
            if ($c -eq "py") {
                & py -3 $pyScript $outDir $script:Lang
            } else {
                & $c $pyScript $outDir $script:Lang
            }
            if ($LASTEXITCODE -ne 0) { throw "Python archive script failed (exit=$LASTEXITCODE)" }
            break
        }
    }
}

if (-not $engineUsed) {
    Write-Host (T "[提示] 本功能需要读取 Antigravity 的 SQLite 索引库，需要本机装有 Node.js 22.5+ 或 Python 3 任意其一。" "[Info] Reading Antigravity's SQLite index requires either Node.js 22.5+ or Python 3.") -ForegroundColor Yellow
    Write-Host (T "       安装任意一个后重新运行即可（不影响主迁盘功能，主迁盘完全零依赖）。" "       Install either runtime and re-run (core drive migration has zero dependencies).") -ForegroundColor Yellow
    exit 2
}

Write-Log "Archived non-project chats to $outDir via $engineUsed (lang=$($script:Lang))"
