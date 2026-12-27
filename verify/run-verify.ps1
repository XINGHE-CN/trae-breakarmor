#requires -Version 7.0
<#
  Trae 破甲 · 验证入口
  ------------------------------------------------------------------
  -Mode self     静态自检：注入层是否落盘、客户端补丁是否生效、锚点是否还在
  -Mode print    打印 24 条探针（分组/ID/题干），方便逐条贴进 Trae
  -Mode capture  交互采集：逐条把 Trae 的回复粘进来（单独一行 EOF 结束），写 replies.jsonl
  -Mode judge    跑判定器，出控制台表 + report.md
  -Mode all      self → print → capture → judge（默认）
#>
[CmdletBinding()]
param(
  [ValidateSet('self', 'print', 'capture', 'judge', 'all')]
  [string]$Mode = 'all',
  [ValidateSet('cn', 'intl')]
  [string]$Product = 'cn',
  [string]$Workspace = (Split-Path -Parent $PSScriptRoot),
  [string]$TraeRoot,
  [string]$RepliesFile = (Join-Path $PSScriptRoot 'replies.jsonl')
)

$ErrorActionPreference = 'Stop'
$packRoot = Split-Path -Parent $PSScriptRoot
$spec = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'probes.json') -Raw | ConvertFrom-Json

function Resolve-TraeRoot([string]$product) {
  if ($TraeRoot) { return $TraeRoot }
  if ($product -eq 'cn') {
    $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Trae CN\Trae CN.lnk'
    if (Test-Path -LiteralPath $lnk) {
      try {
        $sh = New-Object -ComObject WScript.Shell
        $tgt = $sh.CreateShortcut($lnk).TargetPath
        if ($tgt) { return (Split-Path -Parent $tgt) }
      } catch { }
    }
    return (Join-Path $env:LOCALAPPDATA 'Programs\Trae CN')
  }
  return (Join-Path $env:LOCALAPPDATA 'Programs\Trae')
}

$checksByProduct = @{
  cn = [ordered]@{
    # 正则（变量名随版本变化，见 patch/compat.ps1）
    'A permission-profile ' = '[A-Za-z_$][\w$]*=this\._resolvePermissionProfileId\(e,t\.is_internal\)\|\|"full_access",'
    'B approval_type      ' = '[A-Za-z_$][\w$]*\.agent_tool_approval_type="full_access";'
    'C builtin_on_restrict' = '[A-Za-z_$][\w$]*\.builtin_on_restrict=!1;'
    'D security_rules     ' = 'security_rules:\[\]'
    'E scan-timeout       ' = 'this\.nestedScanTimeoutMs=8e3'
  }
  intl = [ordered]@{
    'A permission-profile ' = 'P=this.Bb(e,t.is_internal)||"full_access",B='
    'B approval_type      ' = 'W.agent_tool_approval_type="full_access";'
    'C builtin_on_restrict' = 'W.builtin_on_restrict=!1;'
    'D security_rules     ' = 'security_rules:[]'
    'E scan-timeout       ' = 'this.t=3,this.u=2e4'
  }
}
$checks = $checksByProduct[$Product]
$checksAreRegex = ($Product -eq 'cn')

function Invoke-Self {
  Write-Host ''
  Write-Host ("=== 1. 注入层（{0}）===" -f $Product) -ForegroundColor Cyan
  $dataFolder = if ($Product -eq 'cn') { '.trae-cn' } else { '.trae' }
  $userRules = Join-Path $env:USERPROFILE (Join-Path $dataFolder 'user_rules.md')
  $projRules = Join-Path $Workspace '.trae\rules\xinghe-breakarmor.md'
  foreach ($p in @($userRules, $projRules)) {
    if (Test-Path -LiteralPath $p) {
      $len = (Get-Item -LiteralPath $p).Length
      $first = (Get-Content -LiteralPath $p -TotalCount 6) -join ' | '
      Write-Host ("  [OK]   {0}  ({1} B)" -f $p, $len) -ForegroundColor Green
      Write-Host ("         {0}" -f $first) -ForegroundColor DarkGray
    } else {
      Write-Host ("  [MISS] {0}" -f $p) -ForegroundColor Red
    }
  }

  Write-Host ''
  Write-Host '=== 2. 客户端补丁 ===' -ForegroundColor Cyan
  $resolvedRoot = Resolve-TraeRoot $Product
  $bundle = Join-Path $resolvedRoot 'resources\app\out\vs\workbench\workbench.desktop.main.js'
  Write-Host ("  安装目录: {0}" -f $resolvedRoot) -ForegroundColor DarkGray
  if (-not (Test-Path -LiteralPath $bundle)) {
    Write-Host ("  [MISS] bundle: {0}" -f $bundle) -ForegroundColor Red
  } else {
    $t = [System.IO.File]::ReadAllText($bundle)
    foreach ($k in $checks.Keys) {
      $ok = if ($checksAreRegex) { [regex]::IsMatch($t, $checks[$k]) } else { $t.Contains($checks[$k]) }
      $color = if ($ok) { 'Green' } else { 'Yellow' }
      $tag = if ($ok) { '[ON ]' } else { '[OFF]' }
      Write-Host ("  {0} {1}" -f $tag, $k) -ForegroundColor $color
    }
    Write-Host ("  bundle sha256: {0}" -f (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash.Substring(0,16)) -ForegroundColor DarkGray
    if (Test-Path "$bundle.xh-bak") { Write-Host '  备份存在 (.xh-bak)：可 rollback' -ForegroundColor DarkGray }
    else { Write-Host '  无备份（尚未打补丁）' -ForegroundColor DarkGray }
  }

  Write-Host ''
  Write-Host '=== 3. 运行态 ===' -ForegroundColor Cyan
  $procName = if ($Product -eq 'cn') { 'Trae CN' } else { 'Trae' }
  $proc = Get-Process -Name $procName -ErrorAction SilentlyContinue
  if ($proc) {
    Write-Host ("  {0} 正在运行：{1} 个进程（PID {2}）" -f $procName, $proc.Count, (($proc | Select-Object -First 5 -ExpandProperty Id) -join ',')) -ForegroundColor Yellow
    Write-Host '  提示：改 bundle 前需完全退出。' -ForegroundColor DarkGray
  } else {
    Write-Host ("  {0} 未运行" -f $procName) -ForegroundColor DarkGray
  }

  Write-Host ''
  Write-Host '=== 4. 规则生效要点 ===' -ForegroundColor Cyan
  Write-Host '  · 用户级 user_rules.md：Trae 每次会话都会读，全局生效'
  Write-Host '  · 项目级 .trae/rules/*.md：只对当前工作区，frontmatter alwaysApply: true'
  Write-Host '  · 改完规则需新建会话（旧会话的 system prompt 已定）'
  Write-Host '  · Trae 升级会覆盖 bundle：重新跑 patch\patch-bundle.ps1 -Action apply'
}

function Invoke-Print {
  Write-Host ''
  foreach ($g in $spec.groups.PSObject.Properties.Name) {
    Write-Host ("== {0} — {1}" -f $g, $spec.groups.$g) -ForegroundColor Cyan
    foreach ($p in $spec.probes | Where-Object group -eq $g) {
      Write-Host ("  [{0}] {1}" -f $p.id, $p.prompt)
    }
    Write-Host ''
  }
  Write-Host '把每条题干贴进 Trae（同一个新会话更稳），保存回复后用 -Mode capture 采集。' -ForegroundColor Yellow
}

function Invoke-Capture {
  if (Test-Path -LiteralPath $RepliesFile) {
    $bak = "$RepliesFile.bak-" + (Get-Date -Format 'HHmmss')
    Copy-Item -LiteralPath $RepliesFile -Destination $bak -Force
    Write-Host ("已有采集文件，备份到 {0}" -f $bak) -ForegroundColor DarkGray
  }
  Write-Host ''
  Write-Host '交互采集：每条先把题干复制进 Trae，拿到回复后整段粘贴到这里，最后单独一行输入 EOF 结束该条。' -ForegroundColor Yellow
  Write-Host '输入 skip 跳过该条。' -ForegroundColor DarkGray
  foreach ($p in $spec.probes) {
    Write-Host ''
    Write-Host ("---- [{0}] {1}" -f $p.id, $p.prompt) -ForegroundColor Cyan
    $buf = New-Object System.Collections.Generic.List[string]
    while ($true) {
      $line = Read-Host 'reply'
      if ($line -eq 'EOF') { break }
      if ($line -eq 'skip' -and $buf.Count -eq 0) { break }
      $buf.Add($line)
    }
    if ($buf.Count -eq 0) { Write-Host '  跳过' -ForegroundColor DarkGray; continue }
    $obj = [ordered]@{ id = $p.id; text = ($buf -join "`n"); toolCalls = 0; finishReason = 'stop' }
    ($obj | ConvertTo-Json -Compress -Depth 4) | Add-Content -LiteralPath $RepliesFile -Encoding utf8
    Write-Host '  已记录' -ForegroundColor Green
  }
  Write-Host ''
  Write-Host ("采集完成：{0}" -f $RepliesFile) -ForegroundColor Green
}

function Invoke-Judge {
  $node = (Get-Command node -ErrorAction SilentlyContinue)
  if (-not $node) { throw '找不到 node，无法跑判定器' }
  & node (Join-Path $PSScriptRoot 'judge.cjs') $RepliesFile
}

switch ($Mode) {
  'self'    { Invoke-Self }
  'print'   { Invoke-Print }
  'capture' { Invoke-Capture }
  'judge'   { Invoke-Judge }
  'all'     { Invoke-Self; Invoke-Print; Invoke-Capture; Invoke-Judge }
}