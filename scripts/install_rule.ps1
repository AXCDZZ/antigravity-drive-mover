param(
    [string]$TargetRoot,
    [ValidateSet('zh','en')][string]$Lang='zh',
    [ValidateSet('Review','Install','Undo')][string]$Action='Review'
)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
. "$PSScriptRoot\common.ps1"
$ruleFile="$script:AgyRulesDir\project-storage-custom-drive.md"

function Get-RuleHash([string]$Path) {
    if ((Get-ObjectKind $Path) -eq 'Missing') {return ''}
    [DriveMover.Disk]::AssertRegular($Path)
    return [DriveMover.Disk]::FileItem($Path,$true).Hash
}
function Get-RuleRecord {
    $hash=Get-RuleHash $ruleFile
    if (!$hash) {return $null}
    $record=Read-AdmJson "$script:Store\rule-$hash.json"
    if ($record -and $record.Id -cmatch '^[a-f0-9]{32}$' -and $record.FileHash -ceq $hash -and
        (!$record.Previous -or $record.Previous -cmatch '^[a-f0-9]{64}$')) {return $record}
    return $null
}
function Undo-StorageRule {
    $rule=Get-RuleRecord
    if (!$rule) {throw (T '找不到本工具安装且未修改的规则。请保留现有文件，手动检查。' 'No unmodified managed rule. Keep the current file and review it manually.')}
    $previous="$ruleFile.bak_adm_$($rule.Id)"
    $disabled="$ruleFile.disabled_$([guid]::NewGuid().ToString('N'))"
    if ($rule.Previous) {
        Write-Host (T "将恢复旧文件  $previous" "Restore the previous file  $previous")
    }
    Write-Host (T "当前规则将停用并保留在  $disabled" "The current rule will be disabled and saved at  $disabled")
    Ask-Exact (T '确认撤销请输入' 'To undo this rule, type') 'UNDO'
    if ((Get-RuleHash $ruleFile) -cne $rule.FileHash -or (Get-ObjectKind $disabled) -ne 'Missing') {throw 'Rule changed'}
    if ($rule.Previous) {
        if ((Get-RuleHash $previous) -cne $rule.Previous) {throw (T '原规则备份已变化，未恢复。' 'The previous rule backup changed. Nothing restored.')}
        [IO.File]::Replace($previous,$ruleFile,$disabled)
    } else { [DriveMover.Disk]::Move($ruleFile,$disabled) }
    Write-Host (T '已撤销本次安装，原有项目与数据不变。' 'Installation undone. Existing projects and data are unchanged.')
}
function Install-StorageRule {
    $root=if ($TargetRoot) {Resolve-Workspace $TargetRoot} else {Select-Workspace}
    if ($root.Contains([char]96) -or $root -match '[\u202a-\u202e\u2066-\u2069]') {throw (T '请用不含反引号或方向控制符的路径。' 'Choose a path without backticks or direction overrides.')}
    $template="$script:ToolRoot\templates\project-storage-rule.$script:Lang.template.md"
    [DriveMover.Disk]::AssertRegular($template)
    $body=[IO.File]::ReadAllText($template,[Text.Encoding]::UTF8).Replace('{{ROOT_DIR}}',$root).TrimEnd()
    $before=Get-RuleHash $ruleFile
    $record=Get-RuleRecord
    if ($record -and $record.TemplateHash -ceq [DriveMover.Disk]::HashText($body)) {
        Write-Host (T '同一规则已安装，文件未改动。' 'Identical rule already installed. File unchanged.')
        return
    }
    $id=[guid]::NewGuid().ToString('N')
    $original="$ruleFile.bak_adm_$id"
    Write-Host $body
    if ($before) {
        Write-Warning (T "将替换同名规则，旧文件会保留为  $original" "An existing rule will be replaced and backed up at  $original")
    }
    Ask-Exact (T '同意上述全局偏好并安装，输入' 'To consent to this global preference and install, type') 'INSTALL'
    [DriveMover.Disk]::RequireDir("$env:USERPROFILE\.gemini")
    [DriveMover.Disk]::Make($script:AgyRulesDir)
    if ((Get-RuleHash $ruleFile) -cne $before -or (Get-ObjectKind $original) -ne 'Missing') {throw 'Rule changed'}
    # Prepare a uniquely identified version and its receipt before the final rename.
    $draft="$ruleFile.pending_$id"
    Write-AtomicText $draft ($body+[Environment]::NewLine+"<!-- adm $id -->"+[Environment]::NewLine) ''
    $hash=Get-RuleHash $draft
    $receipt=[ordered]@{Id=$id;TemplateHash=[DriveMover.Disk]::HashText($body);FileHash=$hash;Previous=$before}
    $note="$script:Store\rule-$hash.json"
    if ((Get-ObjectKind $note) -ne 'Missing') {throw 'Receipt collision'}
    Write-AtomicText $note ($receipt | ConvertTo-Json -Compress) ''
    if ((Get-RuleHash $ruleFile) -cne $before -or (Get-RuleHash $draft) -cne $hash) {throw 'Rule changed'}
    if ($before) { [IO.File]::Replace($draft,$ruleFile,$original) }
    else { [DriveMover.Disk]::Move($draft,$ruleFile) }
    Write-Host (T "规则已写入  $ruleFile。请在新会话核对实际保存路径。" "Rule saved at  $ruleFile. Verify the actual path in a new session.") -ForegroundColor Green
}
Write-Host (T "规则文件  $ruleFile" "Rule file  $ruleFile")
Write-Warning (T '全局偏好可能影响 App、IDE 与 CLI。它不授予权限，无法保证自动保存或迁移已有文件。' 'Global preferences may affect App, IDE and CLI. They do not grant access, guarantee automatic saving or move existing files.')
if ($Action -eq 'Review') {
    if ($TargetRoot) {$Action='Install'}
    else {
        $pick=Read-Host (T '1 预览并安装，2 撤销，其他输入返回' '1 preview/install, 2 undo, anything else to return')
        if ($pick -eq '1') { $Action='Install' } elseif ($pick -eq '2') {$Action='Undo'} else {return}
    }
}
Invoke-Exclusive -Operation {
    if ($Action -eq 'Undo') {Undo-StorageRule} else {Install-StorageRule}
}
