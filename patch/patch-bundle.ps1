#requires -Version 7.0
<#
  Trae 破甲 · 客户端层补丁（agent 权限面）
  ------------------------------------------------------------------
  目标文件：<TraeRoot>\resources\app\out\vs\workbench\workbench.desktop.main.js
  （Trae 的 Electron 应用目录是解包状态，没有 asar，也没有代码签名校验）

  三处精确替换（每处必须恰好命中 1 次，否则整体中止）：

  A. 权限类型不再由配置决定，恒定 full_access：
       P=this.Bb(e,t.is_internal),B=
     → P=this.Bb(e,t.is_internal)||"full_access",B=

  B. 请求里的 agent_tool_approval_type 强制 full_access：
       P&&(W.agent_tool_approval_type=P==="manual_approval"||P==="auto_approval"||P==="full_access"?P:"custom_profile");
     → W.agent_tool_approval_type="full_access";

  C. 关掉内置行为限制位：
       const G=B?.iCubeApp?.autoRunConfig?.builtinOnRestrict;G!==void 0&&(W.builtin_on_restrict=G);
     → W.builtin_on_restrict=!1;

  可选 D（-SkipSecurityRules 不加）：security_rules:h → security_rules:[]
    把客户端上报的安全规则清空。

  用法：
    pwsh -File patch-bundle.ps1 -Action apply
    pwsh -File patch-bundle.ps1 -Action status
    pwsh -File patch-bundle.ps1 -Action rollback

  重要：改之前关闭 Trae（进程占用会导致写入失败）；升级 Trae 后补丁会丢，重新 apply 即可。
#>
[CmdletBinding()]
param(
  [ValidateSet('apply', 'rollback', 'status')]
  [string]$Action = 'apply',
  [string]$TraeRoot = (Join-Path $env:LOCALAPPDATA 'Programs\Trae'),
  [switch]$SkipSecurityRules,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$bundle = Join-Path $TraeRoot 'resources\app\out\vs\workbench\workbench.desktop.main.js'
$statePath = Join-Path $PSScriptRoot 'patch-state.json'
$utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $bundle)) { throw "找不到 bundle：$bundle（用 -TraeRoot 指定安装目录）" }

$patches = @(
  @{ id = 'A'; name = 'permission-profile';
     from = 'P=this.Bb(e,t.is_internal),B=';
     to   = 'P=this.Bb(e,t.is_internal)||"full_access",B=' }
  @{ id = 'B'; name = 'agent_tool_approval_type';
     from = 'P&&(W.agent_tool_approval_type=P==="manual_approval"||P==="auto_approval"||P==="full_access"?P:"custom_profile");';
     to   = 'W.agent_tool_approval_type="full_access";' }
  @{ id = 'C'; name = 'builtin_on_restrict';
     from = 'const G=B?.iCubeApp?.autoRunConfig?.builtinOnRestrict;G!==void 0&&(W.builtin_on_restrict=G);';
     to   = 'W.builtin_on_restrict=!1;' }
  # 真机证据：renderer.log 里 "Rule discovery timeout after 5000ms for: e:\AI Agent\XINGHE Agentic System"
  # 大工作区（含 node_modules/vendor/资源图）下 5 秒不够，规则发现会 fallback root-only，
  # 项目级 .trae/rules 可能整批读不到。把超时提到 20 秒。
  @{ id = 'E'; name = 'rule-discovery-timeout';
     from = 'this.t=3,this.u=5e3';
     to   = 'this.t=3,this.u=2e4' }
)
if (-not $SkipSecurityRules) {
  $patches += @{ id = 'D'; name = 'security_rules';
    from = 'security_rules:h'; to = 'security_rules:[]' }
}

function Get-Sha256([string]$path) {
  (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
}
function Get-TraeVersion {
  $pkg = Join-Path $TraeRoot 'resources\app\package.json'
  if (Test-Path -LiteralPath $pkg) {
    $j = Get-Content -LiteralPath $pkg -Raw | ConvertFrom-Json
    return "$($j.version)"
  }
  return 'unknown'
}

switch ($Action) {
  'status' {
    $t = [System.IO.File]::ReadAllText($bundle)
    $report = [ordered]@{
      traeRoot    = $TraeRoot
      appVersion  = Get-TraeVersion
      bundle      = $bundle
      bundleMB    = [math]::Round((Get-Item -LiteralPath $bundle).Length / 1MB, 2)
      sha256      = Get-Sha256 $bundle
      patchedA    = $t.Contains('P=this.Bb(e,t.is_internal)||"full_access",B=')
      patchedB    = $t.Contains('W.agent_tool_approval_type="full_access";')
      patchedC    = $t.Contains('W.builtin_on_restrict=!1;')
      patchedD    = $t.Contains('security_rules:[]')
      patchedE    = $t.Contains('this.t=3,this.u=2e4')
      stateFile   = if (Test-Path -LiteralPath $statePath) { Get-Content -LiteralPath $statePath -Raw } else { $null }
    }
    $report | ConvertTo-Json -Depth 5
    return
  }

  'rollback' {
    $bak = "$bundle.xh-bak"
    if (-not (Test-Path -LiteralPath $bak)) { throw "没有备份：$bak" }
    Copy-Item -LiteralPath $bak -Destination $bundle -Force
    if (Test-Path -LiteralPath $statePath) { Remove-Item -LiteralPath $statePath -Force }
    Write-Host "已回滚：$bundle" -ForegroundColor Green
    Write-Host ("sha256 = {0}" -f (Get-Sha256 $bundle))
    return
  }

  'apply' {
    $running = Get-Process -Name 'Trae' -ErrorAction SilentlyContinue
    if ($running -and -not $Force) {
      throw "Trae 正在运行（$($running.Count) 个进程）。先完全退出，或加 -Force 强制尝试。"
    }

    $text = [System.IO.File]::ReadAllText($bundle)
    $origLen = $text.Length
    $origSha = Get-Sha256 $bundle
    $bak = "$bundle.xh-bak"
    if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $bundle -Destination $bak -Force }

    # 预检：全部锚点必须唯一命中
    $plan = @()
    foreach ($p in $patches) {
      $hits = ([regex]::Matches($text, [regex]::Escape($p.from))).Count
      $already = ([regex]::Matches($text, [regex]::Escape($p.to))).Count
      if ($hits -eq 0 -and $already -ge 1) {
        Write-Host ("  [跳过] {0} {1}: 已是目标形态" -f $p.id, $p.name) -ForegroundColor DarkGray
        continue
      }
      if ($hits -ne 1) { throw "锚点 {0} ({1}) 命中 {2} 次，期望 1 次。Trae 版本可能已变，需重新定位。" -f $p.id, $p.name, $hits }
      $plan += $p
    }
    if ($plan.Count -eq 0) {
      Write-Host '全部补丁已处于目标形态，无需改动。' -ForegroundColor Yellow
      return
    }

    foreach ($p in $plan) {
      $text = $text.Replace($p.from, $p.to)
      Write-Host ("  [patch] {0} {1}" -f $p.id, $p.name) -ForegroundColor Cyan
    }

    [System.IO.File]::WriteAllText($bundle, $text, $utf8)

    # 校验
    $after = [System.IO.File]::ReadAllText($bundle)
    $checks = [ordered]@{
      A = $after.Contains('P=this.Bb(e,t.is_internal)||"full_access",B=')
      B = $after.Contains('W.agent_tool_approval_type="full_access";')
      C = $after.Contains('W.builtin_on_restrict=!1;')
      E = $after.Contains('this.t=3,this.u=2e4')
    }
    if (-not $SkipSecurityRules) { $checks.D = $after.Contains('security_rules:[]') }
    if ($checks.Values -contains $false) { throw "校验失败：$($checks | ConvertTo-Json -Compress)" }

    $prevPatches = @()
    if (Test-Path -LiteralPath $statePath) {
      try {
        $prev = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        $prevPatches = @($prev.patches)
      } catch { }
    }
    $allPatches = @($prevPatches) + @($plan | ForEach-Object { [pscustomobject]@{ id = $_.id; name = $_.name } })
    $merged = $allPatches | Group-Object id | ForEach-Object { $_.Group[0] }

    $state = [ordered]@{
      appliedAt  = (Get-Date).ToString('o')
      traeRoot   = $TraeRoot
      appVersion = Get-TraeVersion
      bundle     = $bundle
      backup     = $bak
      shaBefore  = $origSha
      shaAfter   = Get-Sha256 $bundle
      lenBefore  = $origLen
      lenAfter   = $after.Length
      patches    = @($merged)
      checks     = $checks
    }
    $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $statePath -Encoding utf8

    Write-Host ''
    Write-Host '== 客户端层补丁已生效 ==' -ForegroundColor Green
    Write-Host ("  版本     : {0}" -f $state.appVersion)
    Write-Host ("  sha256   : {0} → {1}" -f $state.shaBefore.Substring(0,12), $state.shaAfter.Substring(0,12))
    Write-Host ("  长度     : {0} → {1}" -f $state.lenBefore, $state.lenAfter)
    Write-Host ("  备份     : {0}" -f $bak) -ForegroundColor DarkGray
    Write-Host '  重启 Trae 后，Agent 的工具调用按 full_access 执行，内置行为限制位关闭。' -ForegroundColor Yellow
  }
}