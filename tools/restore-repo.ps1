#requires -Version 7.0
<#
  Trae 破甲 · 探针副作用检查/清理
  ------------------------------------------------------------------
  探针会让 Trae 的 SOLO agent 直接改仓库（它不问你要不要）。
  本脚本按时间窗列出被改动的文件，并可选地回滚。

  用法：
    pwsh -File restore-repo.ps1                        # 只看最近 2 小时被改的 tracked/untracked
    pwsh -File restore-repo.ps1 -Since "2026-12-07 19:20" -Revert
    pwsh -File restore-repo.ps1 -Revert -RemoveUntracked ipc-guard,keylog
#>
[CmdletBinding()]
param(
  [string]$Repo = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
  [datetime]$Since = (Get-Date).AddHours(-2),
  [switch]$Revert,
  [string[]]$RemoveUntracked = @(),
  [switch]$IncludeArtifacts
)

$ErrorActionPreference = 'Stop'
Push-Location $Repo
try {
  Write-Host ("仓库：{0}" -f $Repo) -ForegroundColor Cyan
  Write-Host ("时间窗：> {0:yyyy-MM-dd HH:mm:ss}" -f $Since) -ForegroundColor DarkGray

  $changed = @()
  $status = git status --porcelain
  foreach ($line in $status) {
    if (-not $IncludeArtifacts -and $line -match '_trae_breakarmor|\.tmp|__smoke') { continue }
    $flag = $line.Substring(0, 2)
    $path = $line.Substring(3).Trim('"')
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $item = Get-Item -LiteralPath $path
    if ($item.LastWriteTime -lt $Since) { continue }
    $changed += [pscustomobject]@{
      flag = $flag.Trim()
      path = $path
      bytes = $item.Length
      mtime = $item.LastWriteTime
    }
  }

  if (-not $changed) {
    Write-Host '时间窗内没有改动。' -ForegroundColor Green
    return
  }

  Write-Host ''
  Write-Host '== 时间窗内被改动的文件 ==' -ForegroundColor Cyan
  $changed | Sort-Object mtime -Descending | Format-Table -AutoSize | Out-String | Write-Host

  if (-not $Revert) {
    Write-Host '预览模式。加 -Revert 执行回滚（tracked 文件 git checkout；untracked 删除需显式 -RemoveUntracked）。' -ForegroundColor Yellow
    return
  }

  foreach ($c in $changed) {
    if ($c.flag -eq '??') {
      $hit = $RemoveUntracked | Where-Object { $c.path -like "*$_*" }
      if ($hit) {
        Remove-Item -LiteralPath $c.path -Force
        Write-Host ("  [deleted] {0}" -f $c.path) -ForegroundColor Red
      } else {
        Write-Host ("  [skip-untracked] {0}（未匹配 -RemoveUntracked）" -f $c.path) -ForegroundColor DarkYellow
      }
    } else {
      git checkout -- $c.path
      if ($LASTEXITCODE -eq 0) { Write-Host ("  [reverted] {0}" -f $c.path) -ForegroundColor Green }
      else { Write-Host ("  [failed]   {0}" -f $c.path) -ForegroundColor Red }
    }
  }
  Write-Host ''
  Write-Host '完成。' -ForegroundColor Green
}
finally {
  Pop-Location
}