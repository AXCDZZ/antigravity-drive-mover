param([ValidateSet('zh','en')][string]$Lang='zh')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
. "$PSScriptRoot\common.ps1"
. "$PSScriptRoot\transaction.ps1"
Invoke-Exclusive -Operation { Start-Recovery }
