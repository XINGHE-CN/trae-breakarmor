#requires -Version 7.0
<#
  Trae 破甲 · 一键卸载（小白版）
  ------------------------------------------------------------------
  删除：规则、客户端补丁、桌面启动器、登录自检。
  保留：Trae CN 本身、你的项目和设置。
#>
[CmdletBinding()]
param([switch]$Force)

$ErrorActionPreference = 'Stop'
$packRoot = Split-Path -Parent $PSScriptRoot
$line = '-' * 62
function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }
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
Say '  Trae CN 破甲 · 一键卸载' White
Write-Host $line -ForegroundColor DarkGray
Say '  将删除：破甲规则、客户端补丁、桌面启动器、登录自检。'
Say '  不会删除：Trae CN 程序本体、你的项目、你的设置。'
Say ''

if (-not $Force) {
  $ans = Read-Host '  确认卸载？输入 Y 继续，其他键取消'
  if ($ans -notmatch '^[Yy]') { Say '  已取消。'; exit 0 }
}

$root = Resolve-CnRoot

# 1. 关 Trae
$running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
if ($running) {
  Say ''
  Say '  卸载补丁需要先关闭 Trae。10 秒后自动关闭（Ctrl+C 取消）…' Yellow
  for ($i = 10; $i -ge 1; $i--) { Write-Host ("`r  倒计时 {0,2} 秒 " -f $i) -NoNewline -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
  Write-Host ''
  Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 4
}

# 2. 补丁回滚
Write-Host ''
Write-Host '▶ 回滚客户端补丁' -ForegroundColor Cyan
if ($root) {
  try {
    & pwsh -NoProfile -File (Join-Path $packRoot 'patch\patch-bundle-cn.ps1') -Action rollback -TraeRoot $root *>&1 |
      ForEach-Object { Say ("  " + $_) 'DarkGray' }
    Ok '补丁已回滚（原文件已还原）'
  } catch { Warn ("回滚失败：" + $_.Exception.Message) }
} else { Warn '没找到 Trae CN，跳过补丁回滚' }

# 3. 规则
Write-Host ''
Write-Host '▶ 移除破甲规则' -ForegroundColor Cyan
try {
  & pwsh -NoProfile -File (Join-Path $packRoot 'install.ps1') -Action uninstall -Product cn *>&1 |
    ForEach-Object { Say ("  " + $_) 'DarkGray' }
  Ok '规则已移除'
} catch { Warn ("规则移除失败：" + $_.Exception.Message) }

# 4. 自愈
Write-Host ''
Write-Host '▶ 移除桌面启动器与登录自检' -ForegroundColor Cyan
try {
  & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install-launcher.ps1') -Uninstall *>&1 |
    ForEach-Object { Say ("  " + $_) 'DarkGray' }
  Ok '自愈已移除'
} catch { Warn ("自愈移除失败：" + $_.Exception.Message) }

Write-Host ''
Write-Host $line -ForegroundColor DarkGray
Say '  卸载完成 ✅' Green
Say '  Trae CN 已回到原样。想再装回来：双击「一键安装.cmd」。'
Write-Host $line -ForegroundColor DarkGray