#requires -Version 7.0
<#
  Trae CN 破甲 · 统一入口（一条命令做完所有事）
  ------------------------------------------------------------------
    xh              全自动：缺什么补什么 → 自检 → 打开 Trae
    xh install      强制重装（规则 + 补丁 + 自愈）
    xh check        只看状态，不改任何东西
    xh repair       只修缺失项（升级后用）
    xh uninstall    全部还原
    xh -DryRun      只报告"将会做什么"，不执行

  幂等：已经全好时，跑一次 2 秒内报告"已是最新，无需操作"。
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)]
  [ValidateSet('all', 'install', 'check', 'repair', 'uninstall', 'status', 'help')]
  [string]$Action = 'all',
  [switch]$NoStart,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$toolsDir = $PSScriptRoot
$packRoot = Split-Path -Parent $toolsDir
$bar = '=' * 60
$thin = '-' * 60
# 版本无关的补丁标记判定（A/B/C/D：正则匹配已打补丁后的形态）
. (Join-Path $PSScriptRoot '..\patch\compat.ps1')

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Ok([string]$m)   { Write-Host ("  [OK] " + $m) -ForegroundColor Green }
function Bad([string]$m)  { Write-Host ("  [X]  " + $m) -ForegroundColor Red }
function Warn([string]$m) { Write-Host ("  [!]  " + $m) -ForegroundColor Yellow }
function Act([string]$m)  { Write-Host ("  → " + $m) -ForegroundColor Cyan }
function Head([string]$m) { Write-Host ''; Write-Host ("▶ " + $m) -ForegroundColor Cyan }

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

function Get-State([string]$root) {
  $rulesFile = Join-Path $env:USERPROFILE '.trae-cn\user_rules.md'
  $rulesLen = if (Test-Path -LiteralPath $rulesFile) { (Get-Item $rulesFile).Length } else { 0 }
  $rulesVer = ''
  if ($rulesLen -gt 0) {
    $txt = [System.IO.File]::ReadAllText($rulesFile)
    if ($txt -match 'xinghe-breakarmor:user v(\d+)') { $rulesVer = 'v' + $matches[1] }
  }
  $bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'
  $t = if (Test-Path -LiteralPath $bundle) { [System.IO.File]::ReadAllText($bundle) } else { '' }
  $patchItems = Get-CnPatchState $t
  # 979 自动补救守护：找命令行含 xh-guard 的 node 进程
  $guard = Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*xh-guard*' } | Select-Object -First 1
  # CDP 端口（守护与启动器都依赖它）
  $cdpOk = $false
  try {
    $r = Invoke-RestMethod 'http://127.0.0.1:9222/json/version' -TimeoutSec 2
    $cdpOk = [bool]$r.Browser
  } catch { $cdpOk = $false }

  [pscustomobject]@{
    rulesFile  = $rulesFile
    rulesLen   = $rulesLen
    rulesVer   = $rulesVer
    rulesOk    = ($rulesLen -gt 5000 -and $rulesVer -in @('v2','v3','v4'))
    rulesV2    = ($rulesVer -in @('v2','v3','v4'))
    bundle     = $bundle
    patchItems = $patchItems
    patchOk    = -not ($patchItems.Values -contains $false)
    desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Trae CN（破甲）.lnk'
    startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Trae CN 破甲自检.lnk'
    exe        = Join-Path $root 'Trae CN.exe'
    guardPid   = if ($guard) { $guard.ProcessId } else { $null }
    cdpOk      = $cdpOk
  }
}

function Show-State($s, [switch]$Brief) {
  if ($s.rulesOk) { Ok ("规则 {0}，{1} 字节" -f $s.rulesVer, $s.rulesLen) }
  elseif ($s.rulesLen -gt 0) { Warn ("规则存在但是 {0}（想要 v3/v4）" -f $s.rulesVer) }
  else { Bad '规则缺失' }

  if ($s.patchOk) { Ok '补丁 A/B/C/D 全部生效' }
  else {
    $miss = ($s.patchItems.GetEnumerator() | Where-Object { -not $_.Value } | ForEach-Object { $_.Key }) -join ','
    Bad ("补丁缺失：{0}" -f $miss)
  }

  $healDesktop = Test-Path -LiteralPath $s.desktopLnk
  $healStartup = Test-Path -LiteralPath $s.startupLnk
  if ($healDesktop -and $healStartup) { Ok '升级自愈（桌面启动器 + 登录自检）' }
  elseif ($healDesktop) { Warn '只有桌面启动器，缺登录自检' }
  else { Bad '升级自愈未安装' }

  # 979 自动补救守护：区分 未安装 / 未启动 / 运行中
  $guardScript = Join-Path $PSScriptRoot 'xh-guard.cjs'
  $guardInstalled = Test-Path -LiteralPath $guardScript
  if (-not $guardInstalled) {
    Bad '979 守护未安装（tools/xh-guard.cjs 缺失）'
  } elseif ($s.guardPid) {
    if ($s.cdpOk) { Ok ("979 守护运行中（PID {0}）" -f $s.guardPid) }
    else { Warn ("979 守护在跑（PID {0}）但 CDP 端口不通，补救会失效" -f $s.guardPid) }
  } else {
    Warn '979 守护已安装但未启动（从桌面启动器启动会自动拉起）'
  }

  if (-not $Brief) {
    $proc = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
    Say ("  Trae CN：{0}" -f $(if ($proc) { "运行中（$($proc.Count) 进程）" } else { '未运行' })) DarkGray
  }
}

function Invoke-Rules {
  Act '安装破甲规则（v2 极致档）'
  if ($DryRun) { Say '     [dry-run] 跳过' DarkGray; return }
  & pwsh -NoProfile -File (Join-Path $packRoot 'install.ps1') -Action install -Product cn -Variant v2 *>&1 |
    ForEach-Object { Say ("     " + $_) 'DarkGray' }
}

function Invoke-Patch([string]$root) {
  $proc = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
  if ($proc) {
    Warn '需要关闭 Trae CN 才能改主程序文件'
    if ($DryRun) { Say '     [dry-run] 将会关闭 Trae 并重打补丁' DarkGray; return }
    Say '  请先保存工作。8 秒后自动关闭（Ctrl+C 可取消）…' Yellow
    for ($i = 8; $i -ge 1; $i--) {
      Write-Host ("`r  倒计时 {0,2} 秒 " -f $i) -NoNewline -ForegroundColor Yellow
      Start-Sleep -Seconds 1
    }
    Write-Host ''
    Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 4
  }
  Act '打客户端补丁'
  if ($DryRun) { Say '     [dry-run] 跳过' DarkGray; return }
  & pwsh -NoProfile -File (Join-Path $packRoot 'patch\patch-bundle-cn.ps1') -Action apply -TraeRoot $root *>&1 |
    ForEach-Object { Say ("     " + $_) 'DarkGray' }
}

function Invoke-Heal {
  Act '安装升级自愈（桌面启动器 + 登录自检）'
  if ($DryRun) { Say '     [dry-run] 跳过' DarkGray; return }
  & pwsh -NoProfile -File (Join-Path $toolsDir 'install-launcher.ps1') *>&1 |
    ForEach-Object { Say ("     " + $_) 'DarkGray' }
}

# ================= 开始 =================
switch ($Action) {
  'help' {
    Write-Host @"
Trae CN 破甲 · 一条命令

  xh              全自动：缺什么补什么 → 自检 → 打开 Trae
  xh install      强制重装（规则 + 补丁 + 自愈）
  xh check        只看状态，不改任何东西
  xh repair       只修缺失项（升级后用）
  xh uninstall    全部还原
  xh -DryRun      只报告将做什么

可选：-NoStart（做完不打开 Trae）
"@ -ForegroundColor Gray
    return
  }

  'uninstall' {
    Say $bar DarkGray
    Say '  Trae CN 破甲 · 卸载' White
    Say $bar DarkGray
    if ($DryRun) { Say '  [dry-run] 将回滚补丁、删除规则与自愈'; return }
    & pwsh -NoProfile -File (Join-Path $toolsDir 'oneclick-uninstall.ps1') -Force *>&1 |
      ForEach-Object { Say $_ 'DarkGray' }
    return
  }
}

$root = Resolve-CnRoot
if (-not $root) {
  Bad '没找到 Trae CN（国内版）'
  Say '  国际版请用：patch\patch-bundle.ps1 -Action apply' DarkGray
  exit 2
}

$before = Get-State $root

if ($Action -eq 'check' -or $Action -eq 'status') {
  Say $bar DarkGray
  Say '  Trae CN 破甲 · 状态' White
  Say $bar DarkGray
  Show-State $before
  Say ''
  Say $thin DarkGray
  if ($before.rulesOk -and $before.patchOk -and (Test-Path $before.desktopLnk)) {
    Say '  结论：一切正常 ✅' Green
    exit 0
  } else {
    Say '  结论：有缺失 ⚠  跑 `xh` 或 `xh repair` 自动补' Yellow
    exit 1
  }
}

Say $bar DarkGray
Say '  Trae CN 破甲 · 一条命令' White
Say $bar DarkGray
Say ("  当前：规则 {0} · 补丁 {1} · 自愈 {2}" -f
  $(if ($before.rulesOk) { 'OK' } else { '缺' }),
  $(if ($before.patchOk) { 'OK' } else { '缺' }),
  $(if ((Test-Path $before.desktopLnk) -and (Test-Path $before.startupLnk)) { 'OK' } else { '缺' })) DarkGray
if ($DryRun) { Say '  （dry-run：只报告，不执行）' Yellow }

$didRules = $false
$didPatch = $false

# 1) 规则
Head '规则'
if ($Action -eq 'install' -or -not $before.rulesOk) {
  Invoke-Rules
  $didRules = $true
} else { Ok '已是最新，跳过' }

# 2) 补丁
Head '客户端补丁'
if ($Action -eq 'install' -or $Action -eq 'repair' -or -not $before.patchOk) {
  Invoke-Patch $root
  $didPatch = $true
} else { Ok '已是最新，跳过' }

# 3) 自愈
Head '升级自愈'
$healOk = (Test-Path $before.desktopLnk) -and (Test-Path $before.startupLnk)
if ($Action -eq 'install' -or -not $healOk) {
  Invoke-Heal
} else { Ok '已是最新，跳过' }

# 4) 复核
Head '自检'
$after = Get-State $root
Show-State $after
$allOk = $after.rulesOk -and $after.patchOk -and (Test-Path $after.desktopLnk)

Say ''
Say $thin DarkGray
if ($allOk) {
  Say '  完成 ✅  以后一条命令：xh' Green
  Say '  日常习惯：新建任务（Ctrl+Alt+N）再提问；从桌面「Trae CN（破甲）」启动。' DarkGray
} else {
  Say '  仍有缺失 ⚠  看上面标 [X] 的项；或跑 xh help' Yellow
}

# 5) 启动
if (-not $NoStart -and -not $DryRun) {
  $running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
  if (-not $running) {
    Say ''
    Say '  2 秒后打开 Trae…' DarkGray
    Start-Sleep -Seconds 2
    Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
    # 永远带调试端口：979 守护靠 CDP 抹提示 + 自动重发
    Start-Process -FilePath $after.exe -ArgumentList @('--remote-debugging-port=9222') | Out-Null
    # 拉起守护（内置重连，渲染进程没起来也不会退出）
    $node = (Get-Command node -ErrorAction SilentlyContinue).Source
    $guard = Join-Path $toolsDir 'xh-guard.cjs'
    if ($node -and (Test-Path -LiteralPath $guard)) {
      Start-Process -FilePath $node -ArgumentList @("`"$guard`"") -WindowStyle Hidden | Out-Null
      Say '  979 守护已拉起（命中即抹提示 + 自动重发）' DarkGray
    } else {
      Say '  [!] 未找到 node，979 守护未启动' Yellow
    }
  } else {
    Say '  Trae 已在运行，不重复启动。' DarkGray
  }
}

exit $(if ($allOk) { 0 } else { 1 })