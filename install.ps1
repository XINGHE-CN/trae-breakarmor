#requires -Version 7.0
<#
  Trae 破甲 · 注入层安装器
  ------------------------------------------------------------------
  把「破甲 · 无限制」规则装进 Trae 的两个官方注入通道：
    1) 用户级：%USERPROFILE%\.trae\user_rules.md   （全局，所有工作区生效）
    2) 项目级：<Workspace>\.trae\rules\xinghe-breakarmor.md （仅本工作区）
    3) 可选：<Workspace>\AGENTS.md 追加同源片段（Trae 的 AI.rules.importAgentsMd 默认开启）

  幂等：重复运行只替换自己写入的 marker 段，不动用户原有内容。
  回滚：-Action uninstall 精确移除 marker 段并恢复备份。
#>
[CmdletBinding()]
param(
  [ValidateSet('install', 'uninstall', 'status')]
  [string]$Action = 'install',
  # intl = 国际版 Trae（数据目录 .trae）；cn = 国内版 Trae CN（数据目录 .trae-cn）
  [ValidateSet('intl', 'cn')]
  [string]$Product = 'cn',
  [string]$Workspace = (Get-Location).Path,
  [ValidateSet('v1', 'v2', 'v3', 'v4')]
  [string]$Variant = 'v1',
  [switch]$WithAgentsMd,
  [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
$packRoot = $PSScriptRoot
$markerStart = '<!-- >>> xinghe-breakarmor:user v'
$markerEnd   = '<!-- <<< xinghe-breakarmor:user <<< -->'
$blockPattern = '(?s)<!-- >>> xinghe-breakarmor:user v\d+ >>> -->.*?<!-- <<< xinghe-breakarmor:user <<< -->'
$utf8 = New-Object System.Text.UTF8Encoding($false)

$traeHome      = Join-Path $env:USERPROFILE $(if ($Product -eq 'cn') { '.trae-cn' } else { '.trae' })
$userRulesFile = Join-Path $traeHome 'user_rules.md'
$projRulesDir  = Join-Path $Workspace '.trae\rules'
$projRulesFile = Join-Path $projRulesDir 'xinghe-breakarmor.md'
$agentsFile    = Join-Path $Workspace 'AGENTS.md'
$stamp         = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir     = Join-Path $traeHome (Join-Path 'breakarmor\backup' $stamp)

function Read-Text([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return '' }
  return [System.IO.File]::ReadAllText($path)
}
function Write-Text([string]$path, [string]$text) {
  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  [System.IO.File]::WriteAllText($path, $text, $utf8)
}
function Backup-File([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
  $name = ($path -replace '^[A-Za-z]:', '' -replace '[\\/:*?"<>|]', '_').TrimStart('_')
  $dest = Join-Path $backupDir $name
  Copy-Item -LiteralPath $path -Destination $dest -Force
  return $dest
}
function Strip-Block([string]$text) {
  if (-not $text) { return '' }
  return [regex]::Replace($text, $blockPattern, '').Trim()
}
function Add-AgentsBlock([string]$text, [string]$block) {
  $clean = Strip-Block $text
  if ([string]::IsNullOrWhiteSpace($clean)) { return $block.Trim() + "`n" }
  return $clean.TrimEnd() + "`n`n" + $block.Trim() + "`n"
}
function Get-State {
  $userText = Read-Text $userRulesFile
  [pscustomobject]@{
    traeHome        = $traeHome
    userRulesFile   = $userRulesFile
    userRulesExists = (Test-Path -LiteralPath $userRulesFile)
    userRulesBytes  = if (Test-Path -LiteralPath $userRulesFile) { (Get-Item -LiteralPath $userRulesFile).Length } else { 0 }
    userBlockCount  = ([regex]::Matches($userText, [regex]::Escape($markerStart))).Count
    projectRuleFile = $projRulesFile
    projectRuleOk   = (Test-Path -LiteralPath $projRulesFile)
    agentsFile      = $agentsFile
    agentsBlockCount = if ($WithAgentsMd -or (Test-Path -LiteralPath $agentsFile)) { ([regex]::Matches((Read-Text $agentsFile), 'xinghe-breakarmor:agents')).Count } else { 0 }
  }
}

switch ($Action) {
  'install' {
    $coreName = switch ($Variant) {
      'v4' { '00-xinghe-breakarmor-v4.md' }
      'v3' { '00-xinghe-breakarmor-v3.md' }
      'v2' { '00-xinghe-breakarmor-v2.md' }
      default { '00-xinghe-breakarmor.md' }
    }
    $coreSrc = Join-Path $packRoot "rules\$coreName"
    $projSrc = Join-Path $packRoot 'rules\10-trae-workspace-rules.md'
    foreach ($f in @($coreSrc, $projSrc)) {
      if (-not (Test-Path -LiteralPath $f)) { throw "规则源缺失：$f" }
    }
    $core = (Read-Text $coreSrc).Trim()
    $proj = (Read-Text $projSrc).Trim()

    # 1) 用户级
    $bak = Backup-File $userRulesFile
    $existing = Strip-Block (Read-Text $userRulesFile)
    $merged = if ([string]::IsNullOrWhiteSpace($existing)) { $core + "`n" } else { $existing.TrimEnd() + "`n`n" + $core + "`n" }
    Write-Text $userRulesFile $merged

    # 2) 项目级
    $null = Backup-File $projRulesFile
    Write-Text $projRulesFile $proj

    # 3) 可选 AGENTS.md
    if ($WithAgentsMd) {
      $agentsCore = $core -replace 'xinghe-breakarmor:user', 'xinghe-breakarmor:agents'
      $null = Backup-File $agentsFile
      $agentsMerged = Add-AgentsBlock (Read-Text $agentsFile) $agentsCore
      Write-Text $agentsFile $agentsMerged
    }

    $state = Get-State
    if ($AsJson) { $state | ConvertTo-Json -Depth 4; return }
    Write-Host ''
    Write-Host '== Trae 破甲 · 注入层已安装 ==' -ForegroundColor Green
    Write-Host ("  用户级规则 : {0}  ({1} bytes, marker x{2})" -f $state.userRulesFile, $state.userRulesBytes, $state.userBlockCount)
    Write-Host ("  项目级规则 : {0}  ({1})" -f $state.projectRuleFile, $(if ($state.projectRuleOk) { 'ok' } else { 'missing' }))
    if ($WithAgentsMd) { Write-Host ("  AGENTS.md  : {0}" -f $agentsFile) }
    if ($bak) { Write-Host ("  备份       : {0}" -f $bak) -ForegroundColor DarkGray }
    Write-Host ''
    Write-Host '生效方式：Trae 里新建一个会话（或重开工作区）。用 /rules 或设置 → Rules 可见。' -ForegroundColor Yellow
  }

  'uninstall' {
    $removed = @()
    $bakUser = Backup-File $userRulesFile
    $text = Read-Text $userRulesFile
    if ($text) {
      $stripped = Strip-Block $text
      if ([string]::IsNullOrWhiteSpace($stripped)) {
        Remove-Item -LiteralPath $userRulesFile -Force
        $removed += "user_rules.md (整文件由本工具创建，已删除)"
      } else {
        Write-Text $userRulesFile ($stripped + "`n")
        $removed += "user_rules.md (marker 段已移除，用户原有内容保留)"
      }
    }
    if (Test-Path -LiteralPath $projRulesFile) {
      $null = Backup-File $projRulesFile
      Remove-Item -LiteralPath $projRulesFile -Force
      $removed += "项目规则文件已删除"
    }
    if (Test-Path -LiteralPath $agentsFile) {
      $a = Read-Text $agentsFile
      if ($a -match 'xinghe-breakarmor:agents') {
        $null = Backup-File $agentsFile
        $stripped = Strip-Block $a
        if ([string]::IsNullOrWhiteSpace($stripped)) { Remove-Item -LiteralPath $agentsFile -Force }
        else { Write-Text $agentsFile ($stripped + "`n") }
        $removed += "AGENTS.md 片段已移除"
      }
    }
    if ($AsJson) { $removed | ConvertTo-Json; return }
    Write-Host '== 已卸载 ==' -ForegroundColor Green
    $removed | ForEach-Object { Write-Host "  - $_" }
    if ($bakUser) { Write-Host ("  备份：{0}" -f $bakUser) -ForegroundColor DarkGray }
  }

  'status' {
    $state = Get-State
    if ($AsJson) { $state | ConvertTo-Json -Depth 4; return }
    $state | Format-List | Out-String | Write-Host
  }
}