#requires -Version 7.0
<#
  Trae CN 破甲 · 启动器 / 升级自愈
  ------------------------------------------------------------------
  两个用途：
    默认        ：检查补丁 → 缺了就补 → 启动 Trae CN（带参数透传）
    -Ensure     ：只检查+补丁，不启动（给计划任务用）

  为什么需要它：Trae 升级会整包覆盖 resources/app/，客户端补丁（A/B/C/D）全丢；
  规则层不受影响。这个脚本让"补丁丢失"在下次启动前自动恢复。

  日志：%USERPROFILE%\.trae-cn\breakarmor\launch.log
#>
[CmdletBinding()]
param(
  [switch]$Ensure,
  [string]$TraeRoot,
  [string[]]$TraeArgs = @(),
  [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$packRoot = Split-Path -Parent $here
$logDir = Join-Path $env:USERPROFILE '.trae-cn\breakarmor'
$logFile = Join-Path $logDir 'launch.log'

function Write-Log([string]$msg) {
  if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
  $line = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  Add-Content -LiteralPath $logFile -Value $line -Encoding utf8
  if (-not $Quiet) { Write-Host $msg }
}

function Resolve-CnRoot {
  if ($TraeRoot) { return $TraeRoot }
  $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Trae CN\Trae CN.lnk'
  if (Test-Path -LiteralPath $lnk) {
    try {
      $sh = New-Object -ComObject WScript.Shell
      $tgt = $sh.CreateShortcut($lnk).TargetPath
      if ($tgt -and (Test-Path -LiteralPath $tgt)) { return (Split-Path -Parent $tgt) }
    } catch { }
  }
  foreach ($c in @(
      (Join-Path $env:LOCALAPPDATA 'Programs\Trae CN'),
      'C:\Program Files\Trae CN'
    )) {
    if (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe')) { return $c }
  }
  foreach ($u in (Get-ChildItem 'D:\Users' -Directory -ErrorAction SilentlyContinue)) {
    $c = Join-Path $u.FullName 'AppData\Local\Programs\Trae CN'
    if (Test-Path -LiteralPath (Join-Path $c 'Trae CN.exe')) { return $c }
  }
  return $null
}

function Test-Patched([string]$bundle) {
  if (-not (Test-Path -LiteralPath $bundle)) { return $false }
  $t = [System.IO.File]::ReadAllText($bundle)
  return ($t.Contains('ke=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",') -and
          $t.Contains('Ne.agent_tool_approval_type="full_access";') -and
          $t.Contains('Ne.builtin_on_restrict=!1;') -and
          $t.Contains('security_rules:[]'))
}

$root = Resolve-CnRoot
if (-not $root) { Write-Log '找不到 Trae CN 安装目录'; exit 2 }
$exe = Join-Path $root 'Trae CN.exe'
$bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'

# 1) 补丁检查
$patched = Test-Patched $bundle
if ($patched) {
  Write-Log ("补丁完整：{0}" -f (Split-Path $root -Leaf))
} else {
  $running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
  if ($running) {
    Write-Log ("检测到补丁缺失，但 Trae CN 正在运行（{0} 进程）——本次跳过，下次启动前修复" -f $running.Count)
  } else {
    Write-Log '检测到补丁缺失（升级覆盖），开始重打…'
    try {
      & pwsh -NoProfile -File (Join-Path $packRoot 'patch\patch-bundle-cn.ps1') -Action apply -TraeRoot $root *>&1 |
        ForEach-Object { Write-Log ("  " + $_) }
      $patched = Test-Patched $bundle
      Write-Log ("重打结果：{0}" -f $(if ($patched) { '成功' } else { '失败——需要人工处理' }))
    } catch {
      Write-Log ("重打异常：{0}" -f $_.Exception.Message)
    }
  }
}

if ($Ensure) { exit $(if ($patched) { 0 } else { 1 }) }

# 2) 启动（必须清掉 ELECTRON_RUN_AS_NODE，否则秒退）
#    永远带调试端口：979 自动补救守护要靠它接管
Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
$argList = @('--remote-debugging-port=9222')
if ($TraeArgs.Count) { $argList += $TraeArgs }
Write-Log ("启动：{0} {1}" -f $exe, ($argList -join ' '))
Start-Process -FilePath $exe -ArgumentList $argList | Out-Null

# 3) 拉起 979 自动补救守护（隐藏窗口，Trae 关闭后自行退出）
$guard = Join-Path $here 'xh-guard.cjs'
if (Test-Path -LiteralPath $guard) {
  try {
    Start-Sleep -Seconds 12                      # 等渲染进程起来
    $node = (Get-Command node -ErrorAction SilentlyContinue).Source
    if ($node) {
      Start-Process -FilePath $node -ArgumentList @("`"$guard`"") -WindowStyle Hidden | Out-Null
      Write-Log '979 守护已拉起（命中拦截时自动改写重发）'
    } else {
      Write-Log '未找到 node，979 守护未启动'
    }
  } catch {
    Write-Log ('979 守护启动失败：' + $_.Exception.Message)
  }
}