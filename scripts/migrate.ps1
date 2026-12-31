param([string]$TargetRoot, [ValidateSet('zh','en')][string]$Lang='zh', [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
. "$PSScriptRoot\common.ps1"
. "$PSScriptRoot\transaction.ps1"
Invoke-Exclusive -ReadOnly:$CheckOnly -Operation { Start-Move $TargetRoot ([bool]$CheckOnly) }
