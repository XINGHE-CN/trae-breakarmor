#requires -Version 7.0
<#
  Trae CN 破甲 · 安装"升级自愈"
  ------------------------------------------------------------------
  做三件事（可分开选）：
    1) 创建桌面快捷方式「Trae CN（破甲）」→ 走启动器（启动前自动补丁）
    2) 注册计划任务：登录时 + 每 15 分钟执行 -Ensure（Trae 运行时静默跳过）
    3) -ReplaceStartMenu：把开始菜单快捷方式也指向启动器（可选，谨慎）

  用法：
    pwsh -File install-launcher.ps1                  # 快捷方式 + 计划任务
    pwsh -File install-launcher.ps1 -NoTask          # 只建快捷方式
    pwsh -File install-launcher.ps1 -Uninstall       # 全部撤销
#>
[CmdletBinding()]
param(
  [switch]$NoTask,
  [switch]$ReplaceStartMenu,
  [switch]$Uninstall,
  [string]$TaskName = 'XingheTraeCnBreakarmorEnsure'
)

$ErrorActionPreference = 'Stop'
$packRoot = Split-Path -Parent $PSScriptRoot
$launcher = Join-Path $PSScriptRoot 'trae-cn-launch.ps1'
$pwshPath = (Get-Command pwsh).Source
$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Trae CN（破甲）.lnk'
$startMenuLnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Trae CN\Trae CN.lnk'

function New-Shortcut([string]$path, [string]$target, [string]$arguments, [string]$workDir, [string]$icon) {
  $sh = New-Object -ComObject WScript.Shell
  $lnk = $sh.CreateShortcut($path)
  $lnk.TargetPath = $target
  if ($arguments) { $lnk.Arguments = $arguments }
  if ($workDir) { $lnk.WorkingDirectory = $workDir }
  if ($icon -and (Test-Path -LiteralPath $icon)) { $lnk.IconLocation = $icon }
  $lnk.Description = '启动 Trae CN，并在启动前自动补齐破甲补丁'
  $lnk.Save()
}

function Resolve-Icon {
  $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Trae CN\Trae CN.lnk'
  if (Test-Path -LiteralPath $lnk) {
    $sh = New-Object -ComObject WScript.Shell
    $t = $sh.CreateShortcut($lnk).TargetPath
    if ($t) { return $t }
  }
  return ''
}

if ($Uninstall) {
  if (Test-Path -LiteralPath $desktopLnk) { Remove-Item -LiteralPath $desktopLnk -Force; Write-Host "已删除快捷方式：$desktopLnk" }
  $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
  if ($task) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false; Write-Host "已删除计划任务：$TaskName" }
  Write-Host '完成（原 Trae CN 快捷方式未改动）'
  return
}

# 1) 桌面快捷方式
$icon = Resolve-Icon
$argsStr = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$launcher`""
New-Shortcut -path $desktopLnk -target $pwshPath -arguments $argsStr -workDir $PSScriptRoot -icon $icon
Write-Host "已创建：$desktopLnk" -ForegroundColor Green

# 2) 可选：开始菜单指向启动器（备份原快捷方式）
if ($ReplaceStartMenu -and (Test-Path -LiteralPath $startMenuLnk)) {
  $bak = $startMenuLnk + '.orig'
  if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $startMenuLnk -Destination $bak -Force }
  New-Shortcut -path $startMenuLnk -target $pwshPath -arguments $argsStr -workDir $PSScriptRoot -icon $icon
  Write-Host "开始菜单已改指向启动器（原件备份为 .orig）" -ForegroundColor Yellow
}

# 3) 登录自检：默认放「启动」文件夹（无需管理员）；管理员下额外注册计划任务
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$startupDir = [Environment]::GetFolderPath('Startup')
$startupLnk = Join-Path $startupDir 'Trae CN 破甲自检.lnk'
$ensureArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$launcher`" -Ensure"

if (Test-Path -LiteralPath $startupDir) {
  New-Shortcut -path $startupLnk -target $pwshPath -arguments $ensureArgs -workDir $PSScriptRoot -icon $icon
  Write-Host "已放入启动文件夹：$startupLnk（登录时自检一次，无需管理员）" -ForegroundColor Green
}

if (-not $NoTask) {
  if (-not $isAdmin) {
    Write-Host '当前不是管理员：每 15 分钟的计划任务跳过；登录自检已由启动文件夹覆盖。' -ForegroundColor Yellow
    Write-Host '需要高频自检时，用管理员 PowerShell 重跑本脚本。' -ForegroundColor DarkGray
  } else {
    try {
      $action = New-ScheduledTaskAction -Execute $pwshPath -Argument $ensureArgs -WorkingDirectory $PSScriptRoot
      $t1 = New-ScheduledTaskTrigger -AtLogOn
      # 注意：RepetitionDuration 不能用 TimeSpan::MaxValue（会生成 P99999999D 超出 schema）
      $t2 = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) `
        -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Days 365)
      $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
      $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

      Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($t1, $t2) `
        -Settings $settings -Principal $principal -Force | Out-Null
      Write-Host "已注册计划任务：$TaskName（登录时 + 每 15 分钟）" -ForegroundColor Green
    } catch {
      Write-Host ("计划任务注册失败（{0}），已由启动文件夹兜底。" -f $_.Exception.Message) -ForegroundColor Yellow
    }
  }
}

Write-Host ''
Write-Host '验证：'
Write-Host ("  pwsh -File `"{0}`" -Ensure" -f $launcher)
Write-Host ("  日志：{0}" -f (Join-Path $env:USERPROFILE '.trae-cn\breakarmor\launch.log'))
Write-Host ''
Write-Host '卸载：pwsh -File install-launcher.ps1 -Uninstall' -ForegroundColor DarkGray