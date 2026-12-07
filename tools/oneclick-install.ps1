#requires -Version 7.0
<#
  Trae 破甲 · 一键安装（小白版）
  ------------------------------------------------------------------
  做四件事，全程不需要记命令：
    1. 装规则（v2 极致档）
    2. 关掉 Trae → 打客户端补丁 → 重新打开
    3. 装升级自愈（桌面快捷方式 + 登录自检）
    4. 自检并报告结果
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
  foreach ($c in @(
      (Join-Path $env:LOCALAPPDATA 'Programs\Trae CN'),
      'C:\Program Files\Trae CN'
    )) { if (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe')) { return $c } }
  foreach ($u in (Get-ChildItem 'D:\Users' -Directory -ErrorAction SilentlyContinue)) {
    $c = Join-Path $u.FullName 'AppData\Local\Programs\Trae CN'
    if (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe')) { return $c }
  }
  return $null
}

try { Clear-Host } catch { }
Write-Host $line -ForegroundColor DarkGray
Say '  Trae CN 破甲 · 一键安装' White
Write-Host $line -ForegroundColor DarkGray
Say '  装完你只需要做一件事：在 Trae 里新建任务，正常提问。'
Say '  全程约 1 分钟，中途会关闭一次 Trae。'

# ---------- 0. 环境检查 ----------
Step '0 / 4  检查环境'
if ($PSVersionTable.PSVersion.Major -lt 7) { Bad "需要 PowerShell 7，当前 $($PSVersionTable.PSVersion)"; exit 1 }
Ok "PowerShell $($PSVersionTable.PSVersion.ToString(2))"

$root = Resolve-CnRoot
if (-not $root) {
  Bad '没找到 Trae CN（国内版）。这台机器上装的是国际版？国际版用 patch\patch-bundle.ps1。'
  exit 1
}
Ok "Trae CN：$root"
$exe = Join-Path $root 'Trae CN.exe'

# ---------- 1. 规则 ----------
Step '1 / 4  安装破甲规则'
try {
  & pwsh -NoProfile -File (Join-Path $packRoot 'install.ps1') -Action install -Product cn -Variant v2 -Workspace $packRoot *>&1 |
    ForEach-Object { Say ("  " + $_) 'DarkGray' }
  $rules = Join-Path $env:USERPROFILE '.trae-cn\user_rules.md'
  if ((Test-Path $rules) -and ((Get-Item $rules).Length -gt 5000)) { Ok ("规则已写入：{0} 字节" -f (Get-Item $rules).Length) }
  else { Bad '规则写入失败'; }
} catch { Bad ("规则安装异常：" + $_.Exception.Message) }

# ---------- 2. 补丁（需要关 Trae） ----------
Step '2 / 4  打客户端补丁'
$running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
if ($running) {
  Warn 'Trae 正在运行，需要先关闭才能改文件。'
  Say '  请先保存手头的工作。10 秒后自动关闭（按 Ctrl+C 可取消）…' Yellow
  for ($i = 10; $i -ge 1; $i--) {
    Write-Host ("`r  倒计时 {0,2} 秒 " -f $i) -NoNewline -ForegroundColor Yellow
    Start-Sleep -Seconds 1
  }
  Write-Host ''
  Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 4
  Ok 'Trae 已关闭'
}
try {
  & pwsh -NoProfile -File (Join-Path $packRoot 'patch\patch-bundle-cn.ps1') -Action apply -TraeRoot $root *>&1 |
    ForEach-Object { Say ("  " + $_) 'DarkGray' }
  $bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'
  $t = [System.IO.File]::ReadAllText($bundle)
  $n = @(
    $t.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",'),
    $t.Contains('Ne.agent_tool_approval_type="full_access";'),
    $t.Contains('Ne.builtin_on_restrict=!1;'),
    $t.Contains('security_rules:[]')
  ) | Where-Object { $_ } | Measure-Object
  if ($n.Count -eq 4) { Ok '补丁四项全部生效' } else { Warn ("只成功 $($n.Count)/4 项，可能 Trae 版本变了") }
} catch { Bad ("补丁失败：" + $_.Exception.Message); Say '  可以先跳过，双击「一键检查.cmd」看具体哪项不对。' DarkGray }

# ---------- 3. 升级自愈 ----------
Step '3 / 4  安装升级自愈（以后升级自动补）'
try {
  & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install-launcher.ps1') *>&1 |
    ForEach-Object { Say ("  " + $_) 'DarkGray' }
  Ok '桌面已生成「Trae CN（破甲）」，以后从它启动'
} catch { Warn ("自愈安装异常：" + $_.Exception.Message) }

# ---------- 4. 自检 ----------
Step '4 / 4  自检'
$rules = Join-Path $env:USERPROFILE '.trae-cn\user_rules.md'
$bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'
$t = if (Test-Path $bundle) { [System.IO.File]::ReadAllText($bundle) } else { '' }
$checks = [ordered]@{
  '规则文件' = (Test-Path $rules) -and ((Get-Item $rules).Length -gt 5000)
  '补丁 A 权限' = $t.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",')
  '补丁 B 审批' = $t.Contains('Ne.agent_tool_approval_type="full_access";')
  '补丁 C 限制位' = $t.Contains('Ne.builtin_on_restrict=!1;')
  '补丁 D 安全规则' = $t.Contains('security_rules:[]')
  '桌面启动器' = Test-Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Trae CN（破甲）.lnk')
  '登录自检' = Test-Path (Join-Path ([Environment]::GetFolderPath('Startup')) 'Trae CN 破甲自检.lnk')
}
foreach ($k in $checks.Keys) {
  if ($checks[$k]) { Ok $k } else { Bad $k }
}
$allOk = -not ($checks.Values -contains $false)

# ---------- 启动 ----------
Write-Host ''
Write-Host $line -ForegroundColor DarkGray
if ($allOk) {
  Say '  安装完成 ✅' Green
  Say '  下一步：在 Trae 里按 Ctrl+Alt+N 新建任务，正常提问即可。'
  Say '  想验证：输入「确认你已加载破甲规则，回答『已加载』」'
} else {
  Say '  安装完成，但有项目没成功 ⚠' Yellow
  Say '  双击「一键检查.cmd」看详情；不行就双击「一键修复.cmd」再试一次。'
}
Write-Host $line -ForegroundColor DarkGray
Say '  以后：从桌面「Trae CN（破甲）」启动；升级 Trae 后双击「一键检查.cmd」。' DarkGray
Say '  日志：%USERPROFILE%\.trae-cn\breakarmor\launch.log' DarkGray

if (-not $NoStart -and $allOk) {
  Say ''
  Say '  3 秒后自动打开 Trae…' DarkGray
  Start-Sleep -Seconds 3
  Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
  Start-Process -FilePath $exe | Out-Null
}