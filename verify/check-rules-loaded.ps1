#requires -Version 7.0
<#
  Trae 破甲 · 规则是否真的被加载（真机证据检查）
  ------------------------------------------------------------------
  Trae 的 renderer 每次加载规则都会打一条埋点：

    [ai-chat][☕] event: icube_rules_report ; params:
    {"location":"rules_initial_load","user_rule_count":0,"project_rule_count":0,
     "import_agents_md_enable":1,...}

  本脚本读最新 renderer.log，把最近几条报告解析出来：
    - user_rule_count    ≥ 1  → 用户级 user_rules.md 已生效（最关键）
    - project_rule_count ≥ 1  → 项目级 .trae/rules 已生效（大仓库可能因扫描超时降级）
  并顺带显示 MultiRuleService 的超时警告（patch E 修的就是这个）。

  用法：
    pwsh -File check-rules-loaded.ps1            # 看最近一次
    pwsh -File check-rules-loaded.ps1 -Watch     # 等你重启 Trae，出现新报告就停
#>
[CmdletBinding()]
param(
  [string]$LogRoot = (Join-Path $env:APPDATA 'Trae\logs'),
  [string]$TraeRoot = (Join-Path $env:LOCALAPPDATA 'Programs\Trae'),
  [switch]$Watch,
  [int]$TimeoutSec = 180
)

$ErrorActionPreference = 'Stop'

function Get-LatestRendererLog {
  if (-not (Test-Path -LiteralPath $LogRoot)) { return $null }
  Get-ChildItem -LiteralPath $LogRoot -Recurse -File -Filter 'renderer.log' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Read-Reports([string]$path) {
  if (-not $path -or -not (Test-Path -LiteralPath $path)) { return @() }
  $lines = Select-String -LiteralPath $path -Pattern 'icube_rules_report' -ErrorAction SilentlyContinue
  $out = @()
  foreach ($l in $lines) {
    $m = [regex]::Match($l.Line, 'params:\s*(\{.*\})\s*$')
    if (-not $m.Success) { continue }
    try {
      $obj = $m.Groups[1].Value | ConvertFrom-Json
      $out += [pscustomobject]@{
        time            = if ($l.Line -match '^(\S+)') { $matches[1] } else { '' }
        location        = $obj.location
        userRules       = $obj.user_rule_count
        projectRules    = $obj.project_rule_count
        agentsMd        = $obj.import_agents_md_enable
        nestedTrae      = $obj.nested_trae_count
        durationMs      = $obj.duration
        scope           = $obj.scope
      }
    } catch { }
  }
  return $out
}

function Show-State {
  $log = Get-LatestRendererLog
  if (-not $log) {
    Write-Host '找不到 renderer.log —— Trae 可能从未启动，或日志目录不同（用 -LogRoot 指定）' -ForegroundColor Yellow
    return $false
  }
  Write-Host ("日志：{0}" -f $log.FullName) -ForegroundColor DarkGray
  $reports = Read-Reports $log.FullName
  if (-not $reports) {
    Write-Host '日志里还没有 icube_rules_report —— 启动 Trae 并打开工作区后再看' -ForegroundColor Yellow
    return $false
  }
  $last = $reports[-1]
  Write-Host ''
  Write-Host '== 最近一次规则加载 ==' -ForegroundColor Cyan
  Write-Host ("  时间             : {0}" -f $last.time)
  Write-Host ("  触发             : {0} (scope={1})" -f $last.location, $last.scope)
  Write-Host ("  用户级规则条数   : {0}" -f $last.userRules) -ForegroundColor $(if ($last.userRules -ge 1) { 'Green' } else { 'Red' })
  Write-Host ("  项目级规则条数   : {0}" -f $last.projectRules) -ForegroundColor $(if ($last.projectRules -ge 1) { 'Green' } else { 'Yellow' })
  Write-Host ("  扫描耗时         : {0} ms" -f $last.durationMs)
  Write-Host ("  AGENTS.md 导入   : {0}" -f $last.agentsMd)

  $timeouts = Select-String -LiteralPath $log.FullName -Pattern 'Rule discovery timeout' -ErrorAction SilentlyContinue | Select-Object -Last 3
  $bundle = Join-Path $TraeRoot 'resources\app\out\vs\workbench\workbench.desktop.main.js'
  $logIsStale = $false
  if (Test-Path -LiteralPath $bundle) {
    $logIsStale = $log.LastWriteTime -lt (Get-Item -LiteralPath $bundle).LastWriteTime
  }

  if ($timeouts) {
    Write-Host ''
    Write-Host '== MultiRuleService 超时警告（patch E 的目标）==' -ForegroundColor Yellow
    $timeouts | ForEach-Object { Write-Host ("  " + $_.Line.Trim()) -ForegroundColor DarkYellow }
    if ($logIsStale) {
      Write-Host '  这份日志早于补丁写入时间 —— 属于「安装前基线」，不代表当前状态。' -ForegroundColor DarkGray
      Write-Host '  重启 Trae 后再跑本脚本；届时若不再出现超时且耗时 > 5000ms，才是 patch E 生效。' -ForegroundColor DarkGray
    }
  } else {
    Write-Host ''
    Write-Host '  无超时警告' -ForegroundColor Green
  }
  if ($logIsStale) {
    Write-Host ''
    Write-Host '  注意：日志时间早于 bundle 修改时间，下面的计数是历史记录。' -ForegroundColor DarkGray
  }

  Write-Host ''
  if ($last.userRules -ge 1) {
    Write-Host '结论：用户级破甲规则已被 Trae 读取。新建会话即按该策略执行。' -ForegroundColor Green
    return $true
  }
  if ($logIsStale) {
    Write-Host '结论：本次读到的是安装前日志（user_rule_count=0 属正常基线）。重启 Trae 后复跑本脚本。' -ForegroundColor Yellow
    return $false
  }
  Write-Host '结论：user_rule_count = 0，用户级规则未生效。检查 ~/.trae/user_rules.md 是否存在、编码是否 UTF-8。' -ForegroundColor Red
  return $false
}

if (-not $Watch) { $null = Show-State; return }

Write-Host '等待 Trae 启动并加载工作区…（Ctrl+C 取消）' -ForegroundColor Yellow
$deadline = (Get-Date).AddSeconds($TimeoutSec)
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 3
  $log = Get-LatestRendererLog
  if (-not $log) { continue }
  $reports = Read-Reports $log.FullName
  if ($reports -and $reports[-1].userRules -ge 1) {
    $null = Show-State
    return
  }
}
$null = Show-State