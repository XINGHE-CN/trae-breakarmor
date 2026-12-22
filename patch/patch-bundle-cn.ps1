#requires -Version 7.0
<#
  Trae CN（国内版）破甲 · 客户端层补丁
  ------------------------------------------------------------------
  目标：<TraeRoot>\resources\app\out\vs\workbench\workbench.desktop.main.js
        Trae CN 3.4.30 / VS Code 1.107.1，bundle 19.58 MB，未混淆变量名。

  CN 版与国际版的代码形状不同，锚点已重新定位（均为唯一命中）：

  A. 权限 profile 兜底：
       ke=this._resolvePermissionProfileId(e,t.is_internal),
     → ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",

  B. 请求恒定 full_access：
       ke&&(Ne.agent_tool_approval_type=ke==="manual_approval"||ke==="auto_approval"||ke==="full_access"?ke:"custom_profile");
     → Ne.agent_tool_approval_type="full_access";

  C. 关内置行为限制位：
       const _e=Ce?.iCubeApp?.autoRunConfig?.builtinOnRestrict;_e!==void 0&&(Ne.builtin_on_restrict=_e);
     → Ne.builtin_on_restrict=!1;

  D. 清空上报给服务端的安全规则：
       security_rules:this.gitReposService.getSecurityRulesCached()??[]
     → security_rules:[]

  E（可选 -ExtendScanTimeout）：规则扫描超时 5s → 8s
       this.nestedScanTimeoutMs=5e3 → this.nestedScanTimeoutMs=8e3
     注意：本仓库很大，5s 也会 fallback 到 root-only（根 .trae/rules 仍会被读到）。
     默认不动它；只有当你发现 project_rule_count 为 0 时才需要加长。

  用法：
    pwsh -File patch-bundle-cn.ps1 -Action apply
    pwsh -File patch-bundle-cn.ps1 -Action status
    pwsh -File patch-bundle-cn.ps1 -Action rollback
#>
[CmdletBinding()]
param(
  [ValidateSet('apply', 'rollback', 'status')]
  [string]$Action = 'apply',
  [string]$TraeRoot,
  [switch]$ExtendScanTimeout,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

function Resolve-CnRoot {
  $candidates = @()
  $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Trae CN')
  # 从开始菜单快捷方式解析（最可靠：用户可能把程序装在非 C 盘的用户目录）
  $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Trae CN\Trae CN.lnk'
  if (Test-Path -LiteralPath $lnk) {
    try {
      $sh = New-Object -ComObject WScript.Shell
      $tgt = $sh.CreateShortcut($lnk).TargetPath
      if ($tgt) { $candidates += (Split-Path -Parent $tgt) }
    } catch { }
  }
  $candidates += 'C:\Program Files\Trae CN'
  foreach ($u in (Get-ChildItem 'D:\Users' -Directory -ErrorAction SilentlyContinue)) {
    $candidates += (Join-Path $u.FullName 'AppData\Local\Programs\Trae CN')
  }
  foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe'))) { return $c }
  }
  return $null
}

if (-not $TraeRoot) {
  $TraeRoot = Resolve-CnRoot
  if (-not $TraeRoot) { throw '找不到 Trae CN 安装目录，用 -TraeRoot 指定（含 Trae CN.exe 的目录）' }
}

$bundle = Join-Path $TraeRoot 'resources\app\out\vs\workbench\workbench.desktop.main.js'
$statePath = Join-Path $PSScriptRoot 'patch-state.cn.json'
$utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $bundle)) { throw "找不到 bundle：$bundle" }

$patches = @(
  @{ id = 'A'; name = 'permission-profile';
     from = 'ke=this._resolvePermissionProfileId(e,t.is_internal),';
     to   = 'ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",' }
  @{ id = 'B'; name = 'agent_tool_approval_type';
     from = 'ke&&(Ne.agent_tool_approval_type=ke==="manual_approval"||ke==="auto_approval"||ke==="full_access"?ke:"custom_profile");';
     to   = 'Ne.agent_tool_approval_type="full_access";' }
  @{ id = 'C'; name = 'builtin_on_restrict';
     # 3.4.30 是 Ce，3.4.38 改成 be —— 用正则吃掉这个局部变量名，避免升级就断
     fromRegex = 'const _e=[A-Za-z_$][A-Za-z0-9_$]*\?\.iCubeApp\?\.autoRunConfig\?\.builtinOnRestrict;_e!==void 0&&\(Ne\.builtin_on_restrict=_e\);';
     to   = 'Ne.builtin_on_restrict=!1;' }
  @{ id = 'D'; name = 'security_rules';
     from = 'security_rules:this.gitReposService.getSecurityRulesCached()??[]';
     to   = 'security_rules:[]' }
)
if ($ExtendScanTimeout) {
  $patches += @{ id = 'E'; name = 'nested-scan-timeout';
    from = 'this.nestedScanTimeoutMs=5e3'; to = 'this.nestedScanTimeoutMs=8e3' }
}

function Get-Sha256([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }
function Get-CnVersion {
  # manifest.json 的 appVersion 才是产品版本（如 3.4.38）；package.json 是 vscode 兼容号（1.107.1）
  $mf = Join-Path $TraeRoot 'manifest.json'
  if (Test-Path -LiteralPath $mf) {
    try {
      $m = Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json
      if ($m.appVersion) { return "$($m.appVersion)" }
    } catch { }
  }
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
    [ordered]@{
      traeRoot   = $TraeRoot
      appVersion = Get-CnVersion
      bundle     = $bundle
      bundleMB   = [math]::Round((Get-Item -LiteralPath $bundle).Length / 1MB, 2)
      sha256     = Get-Sha256 $bundle
      patchedA   = $t.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",')
      patchedB   = $t.Contains('Ne.agent_tool_approval_type="full_access";')
      patchedC   = $t.Contains('Ne.builtin_on_restrict=!1;')
      patchedD   = $t.Contains('security_rules:[]')
      patchedE   = $t.Contains('this.nestedScanTimeoutMs=8e3')
      stateFile  = if (Test-Path -LiteralPath $statePath) { Get-Content -LiteralPath $statePath -Raw } else { $null }
    } | ConvertTo-Json -Depth 5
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
    $running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
    if ($running -and -not $Force) {
      throw "Trae CN 正在运行（$($running.Count) 个进程）。先完全退出，或加 -Force。"
    }

    $text = [System.IO.File]::ReadAllText($bundle)
    $origLen = $text.Length
    $origSha = Get-Sha256 $bundle
    $bak = "$bundle.xh-bak"
    if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $bundle -Destination $bak -Force }

    $plan = @()
    foreach ($p in $patches) {
      if ($p.fromRegex) {
        $hits = ([regex]::Matches($text, $p.fromRegex)).Count
      } else {
        $hits = ([regex]::Matches($text, [regex]::Escape($p.from))).Count
      }
      $already = ([regex]::Matches($text, [regex]::Escape($p.to))).Count
      if ($hits -eq 0 -and $already -ge 1) {
        Write-Host ("  [跳过] {0} {1}: 已是目标形态" -f $p.id, $p.name) -ForegroundColor DarkGray
        continue
      }
      if ($hits -ne 1) { throw ("锚点 {0} ({1}) 命中 {2} 次，期望 1 次。Trae CN 版本可能已变。" -f $p.id, $p.name, $hits) }
      $plan += $p
    }
    if ($plan.Count -eq 0) { Write-Host '全部补丁已是目标形态。' -ForegroundColor Yellow; return }

    foreach ($p in $plan) {
      if ($p.fromRegex) {
        $text = [regex]::Replace($text, $p.fromRegex, $p.to, 1)
      } else {
        $text = $text.Replace($p.from, $p.to)
      }
      Write-Host ("  [patch] {0} {1}" -f $p.id, $p.name) -ForegroundColor Cyan
    }
    [System.IO.File]::WriteAllText($bundle, $text, $utf8)

    $after = [System.IO.File]::ReadAllText($bundle)
    $checks = [ordered]@{
      A = $after.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",')
      B = $after.Contains('Ne.agent_tool_approval_type="full_access";')
      C = $after.Contains('Ne.builtin_on_restrict=!1;')
      D = $after.Contains('security_rules:[]')
    }
    if ($ExtendScanTimeout) { $checks.E = $after.Contains('this.nestedScanTimeoutMs=8e3') }
    if ($checks.Values -contains $false) { throw "校验失败：$($checks | ConvertTo-Json -Compress)" }

    $prev = @()
    if (Test-Path -LiteralPath $statePath) {
      try { $prev = @((Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json).patches) } catch { }
    }
    $merged = (@($prev) + @($plan | ForEach-Object { [pscustomobject]@{ id = $_.id; name = $_.name } })) |
      Group-Object id | ForEach-Object { $_.Group[0] }

    [ordered]@{
      appliedAt  = (Get-Date).ToString('o')
      product    = 'Trae CN'
      traeRoot   = $TraeRoot
      appVersion = Get-CnVersion
      bundle     = $bundle
      backup     = $bak
      shaBefore  = $origSha
      shaAfter   = Get-Sha256 $bundle
      lenBefore  = $origLen
      lenAfter   = $after.Length
      patches    = @($merged)
      checks     = $checks
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $statePath -Encoding utf8

    Write-Host ''
    Write-Host '== Trae CN 客户端层补丁已生效 ==' -ForegroundColor Green
    Write-Host ("  版本   : {0}" -f (Get-CnVersion))
    Write-Host ("  sha256 : {0} → {1}" -f $origSha.Substring(0,12), (Get-Sha256 $bundle).Substring(0,12))
    Write-Host ("  长度   : {0} → {1}" -f $origLen, $after.Length)
    Write-Host ("  备份   : {0}" -f $bak) -ForegroundColor DarkGray
    Write-Host '  重启 Trae CN 后生效。' -ForegroundColor Yellow
  }
}