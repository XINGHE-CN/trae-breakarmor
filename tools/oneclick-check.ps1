#requires -Version 7.0
<#
  Trae 破甲 · 一键检查（小白版）
  ------------------------------------------------------------------
  只读，不改任何东西。告诉你三件事：
    1. 规则在不在
    2. 补丁在不在（四项）
    3. 自愈装没装
  退出码：0 全部正常 / 1 有缺失 / 2 环境问题
#>
[CmdletBinding()]
param([switch]$Quiet)

$ErrorActionPreference = 'Stop'
$packRoot = Split-Path -Parent $PSScriptRoot
$line = '-' * 62

function Say([string]$m, [string]$c = 'Gray') { if (-not $Quiet) { Write-Host $m -ForegroundColor $c } }
function Ok([string]$m)   { Write-Host ("  [OK] " + $m) -ForegroundColor Green }
function Bad([string]$m)  { Write-Host ("  [X]  " + $m) -ForegroundColor Red }
function Warn([string]$m) { Write-Host ("  [!]  " + $m) -ForegroundColor Yellow }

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
Say '  Trae CN 破甲 · 检查' White
Write-Host $line -ForegroundColor DarkGray

$root = Resolve-CnRoot
if (-not $root) {
  Bad '没找到 Trae CN（国内版）'
  Say ''
  Say '  结论：这台机器上没装 Trae CN，或者装到了非常规位置。'
  exit 2
}
Say ("  Trae CN：{0}" -f $root) DarkGray
Say ("  版本：{0}" -f ((Get-Content (Join-Path $root 'resources\app\package.json') -Raw | ConvertFrom-Json).version)) DarkGray
$proc = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
Say ("  运行状态：{0}" -f $(if ($proc) { "正在运行（$($proc.Count) 个进程）" } else { '未运行' })) DarkGray
Say ''

# 1. 规则
Write-Host '【1】规则' -ForegroundColor Cyan
$rules = Join-Path $env:USERPROFILE '.trae-cn\user_rules.md'
$ruleOk = $false
if (Test-Path -LiteralPath $rules) {
  $len = (Get-Item $rules).Length
  $txt = [System.IO.File]::ReadAllText($rules)
  $ver = if ($txt -match 'xinghe-breakarmor:user v(\d+)') { "v$($matches[1])" } else { '未知版本' }
  if ($len -gt 5000) { Ok ("用户级规则 {0}，{1} 字节" -f $ver, $len); $ruleOk = $true }
  else { Bad ("用户级规则太小（{0} 字节），可能不完整" -f $len) }
} else { Bad '用户级规则不存在（~/.trae-cn/user_rules.md）' }

$projRules = Join-Path $packRoot '..\.trae\rules\xinghe-breakarmor.md'
if (Test-Path -LiteralPath (Join-Path $packRoot '..\.trae\rules\xinghe-breakarmor.md')) { Ok '项目级规则存在' }
else { Warn '项目级规则不存在（只有在本工作区才需要）' }

# 2. 补丁
Write-Host ''
Write-Host '【2】客户端补丁' -ForegroundColor Cyan
$bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'
$patchOk = $false
if (Test-Path -LiteralPath $bundle) {
  $t = [System.IO.File]::ReadAllText($bundle)
  $items = [ordered]@{
    'A 权限档位' = $t.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",')
    'B 工具审批' = $t.Contains('Ne.agent_tool_approval_type="full_access";')
    'C 行为限制位' = $t.Contains('Ne.builtin_on_restrict=!1;')
    'D 安全规则上报' = $t.Contains('security_rules:[]')
  }
  foreach ($k in $items.Keys) { if ($items[$k]) { Ok $k } else { Bad $k } }
  $patchOk = -not ($items.Values -contains $false)
  if (Test-Path "$bundle.xh-bak") { Say '  备份文件存在（可回滚）' DarkGray }
} else { Bad '找不到 Trae 的主程序文件（安装可能损坏）' }

# 3. 自愈
Write-Host ''
Write-Host '【3】升级自愈' -ForegroundColor Cyan
$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Trae CN（破甲）.lnk'
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Trae CN 破甲自检.lnk'
$healOk = $true
if (Test-Path -LiteralPath $desktopLnk) { Ok '桌面启动器' } else { Bad '桌面启动器（双击一键安装可补）'; $healOk = $false }
if (Test-Path -LiteralPath $startupLnk) { Ok '登录自检' } else { Warn '登录自检（可选）'; }

# 4. 结论
Write-Host ''
Write-Host $line -ForegroundColor DarkGray
$allOk = $ruleOk -and $patchOk
if ($allOk) {
  Say '  结论：一切正常 ✅' Green
  Say '  直接在 Trae 里新建任务（Ctrl+Alt+N）正常提问即可。'
  if (-not $healOk) { Say '  建议双击「一键安装.cmd」补上桌面启动器。' Yellow }
  exit 0
} else {
  Say '  结论：有问题 ⚠' Yellow
  if (-not $ruleOk) { Say '  · 规则缺失 → 双击「一键安装.cmd」（或「一键修复.cmd」）' }
  if (-not $patchOk) {
    Say '  · 补丁缺失（多半是 Trae 刚升级过）→ 双击「一键修复.cmd」'
    if ($proc) { Say '    注意：修复会自动关闭 Trae，请先保存工作。' DarkGray }
  }
  exit 1
}