#requires -Version 7.0
<#
  Trae 破甲 · 一键修复（小白版）
  ------------------------------------------------------------------
  什么时候用：Trae 升级后补丁失效、或者「一键检查」说有问题。
  做的事：关闭 Trae → 重打补丁 → 缺规则就补规则 → 重新打开 Trae。
#>
[CmdletBinding()]
param([switch]$NoStart)

$ErrorActionPreference = 'Stop'
$packRoot = Split-Path -Parent $PSScriptRoot
$line = '-' * 62
function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Step([string]$m) { Write-Host ''; Write-Host ("▶ " + $m) -ForegroundColor Cyan }
function Ok([string]$m)   { Write-Host ("  [OK] " + $m) -ForegroundColor Green }
function Warn([string]$m) { Write-Host ("  [!]  " + $m) -ForegroundColor Yellow }
function Bad([string]$m)  { Write-Host ("  [X]  " + $m) -ForegroundColor Red }

function Resolve-CnRoot {
  $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Trae CN\Trae CN.lnk'
  if (Test-Path -LiteralPath $lnk) {
    try {
      $sh = New-Object -ComObject WScript.Shell
      $t = $sh.CreateShortcut($lnk).TargetPath
      if ($t -and (Test-Path -LiteralPath $t)) { return (Split-Path -Parent $t) }
    } catch { }
  }
  foreach ($c in @((Join-Path $env:LOCALAPPDATA 'Programs\Trae CN'), 'C:\Program Files\Trae CN')) {
    if (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe')) { return $c }
  }
  foreach ($u in (Get-ChildItem 'D:\Users' -Directory -ErrorAction SilentlyContinue)) {
    $c = Join-Path $u.FullName 'AppData\Local\Programs\Trae CN'
    if (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe')) { return $c }
  }
  return $null
}

try { Clear-Host } catch { }
Write-Host $line -ForegroundColor DarkGray
Say '  Trae CN 破甲 · 一键修复' White
Write-Host $line -ForegroundColor DarkGray
Say '  修复会关闭并重新打开 Trae，请先保存手头的工作。'

$root = Resolve-CnRoot
if (-not $root) { Bad '没找到 Trae CN'; exit 1 }
$exe = Join-Path $root 'Trae CN.exe'
$bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'

# 0. 现状
Step '0 / 3  检查当前状态'
$t = if (Test-Path $bundle) { [System.IO.File]::ReadAllText($bundle) } else { '' }
$needPatch = -not ($t.Contains('Ne.agent_tool_approval_type="full_access";') -and $t.Contains('Ne.builtin_on_restrict=!1;'))
$rules = Join-Path $env:USERPROFILE '.trae-cn\user_rules.md'
$needRules = -not ((Test-Path $rules) -and ((Get-Item $rules).Length -gt 5000))
if ($needPatch) { Warn '补丁缺失（多半是升级覆盖）' } else { Ok '补丁正常' }
if ($needRules) { Warn '规则缺失' } else { Ok '规则正常' }
if (-not $needPatch -and -not $needRules) {
  Say ''
  Say '  看起来没问题。如果仍然感觉不对，试试：卸载后重新一键安装。' Green
  exit 0
}

# 1. 关 Trae
Step '1 / 3  关闭 Trae'
$running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
if ($running) {
  Say '  10 秒后自动关闭（按 Ctrl+C 取消）…' Yellow
  for ($i = 10; $i -ge 1; $i--) { Write-Host ("`r  倒计时 {0,2} 秒 " -f $i) -NoNewline -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
  Write-Host ''
  Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 4
  Ok '已关闭'
} else { Ok '本来就没运行' }

# 2. 补
Step '2 / 3  重新打补丁'
try {
  & pwsh -NoProfile -File (Join-Path $packRoot 'patch\patch-bundle-cn.ps1') -Action apply -TraeRoot $root *>&1 |
    ForEach-Object { Say ("  " + $_) 'DarkGray' }
} catch { Bad ("补丁失败：" + $_.Exception.Message) }

if ($needRules) {
  Step '2.5  补规则'
  try {
    & pwsh -NoProfile -File (Join-Path $packRoot 'install.ps1') -Action install -Product cn -Variant v2 *>&1 |
      ForEach-Object { Say ("  " + $_) 'DarkGray' }
  } catch { Bad ("规则失败：" + $_.Exception.Message) }
}

# 3. 复核
Step '3 / 3  复核'
$t = if (Test-Path $bundle) { [System.IO.File]::ReadAllText($bundle) } else { '' }
$check = [ordered]@{
  '补丁 A' = $t.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",')
  '补丁 B' = $t.Contains('Ne.agent_tool_approval_type="full_access";')
  '补丁 C' = $t.Contains('Ne.builtin_on_restrict=!1;')
  '补丁 D' = $t.Contains('security_rules:[]')
  '规则文件' = (Test-Path $rules) -and ((Get-Item $rules).Length -gt 5000)
}
foreach ($k in $check.Keys) { if ($check[$k]) { Ok $k } else { Bad $k } }
$allOk = -not ($check.Values -contains $false)

Write-Host ''
Write-Host $line -ForegroundColor DarkGray
if ($allOk) {
  Say '  修复完成 ✅' Green
  if (-not $NoStart) {
    Say '  3 秒后重新打开 Trae…' DarkGray
    Start-Sleep -Seconds 3
    Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
    Start-Process -FilePath $exe | Out-Null
  }
  exit 0
} else {
  Say '  还有项目没修好 ⚠' Yellow
  Say '  把上面标 [X] 的项发给维护者；或双击「一键卸载.cmd」后重新「一键安装.cmd」。'
  exit 1
}