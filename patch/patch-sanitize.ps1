#requires -Version 7.0
<#
  Trae CN · 输入改写器（sanitize）补丁
  ------------------------------------------------------------------
  把 patch/xh-sanitize.inject.js 追加到 workbench.desktop.main.js 末尾。
  作用：小白直接在输入框发纯脏话/器官词时，发送前自动改写为低触发提示词，
        避免服务端 979（input sensitive content）。

  用法：
    pwsh -File patch-sanitize.ps1 -Action status
    pwsh -File patch-sanitize.ps1 -Action apply
    pwsh -File patch-sanitize.ps1 -Action rollback
#>
[CmdletBinding()]
param(
  [ValidateSet('apply', 'rollback', 'status')]
  [string]$Action = 'status',
  [string]$TraeRoot,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$injectFile = Join-Path $here 'xh-sanitize.inject.js'
$BEGIN = '/* XH_SANITIZE_BEGIN */'
$END = '/* XH_SANITIZE_END */'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Resolve-CnRoot {
  if ($TraeRoot) { return $TraeRoot }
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

$root = Resolve-CnRoot
if (-not $root) { throw '找不到 Trae CN 安装目录' }
$bundle = Join-Path $root 'resources\app\out\vs\workbench\workbench.desktop.main.js'
if (-not (Test-Path -LiteralPath $bundle)) { throw "找不到 bundle：$bundle" }

function Get-Text { [System.IO.File]::ReadAllText($bundle) }
function Set-Text([string]$t) { [System.IO.File]::WriteAllText($bundle, $t, $utf8) }
function Test-Installed([string]$t) { return $t.Contains($BEGIN) -and $t.Contains($END) }
function Remove-Block([string]$t) {
  $i = $t.IndexOf($BEGIN)
  $j = $t.IndexOf($END)
  if ($i -lt 0 -or $j -lt $i) { return $t }
  return $t.Substring(0, $i) + $t.Substring($j + $END.Length)
}

switch ($Action) {
  'status' {
    $t = Get-Text
    [ordered]@{
      bundle      = $bundle
      bundleMB    = [math]::Round((Get-Item $bundle).Length / 1MB, 2)
      installed   = (Test-Installed $t)
      injectBytes = if (Test-Path $injectFile) { (Get-Item $injectFile).Length } else { 0 }
      beginCount  = ([regex]::Matches($t, [regex]::Escape($BEGIN))).Count
      endCount    = ([regex]::Matches($t, [regex]::Escape($END))).Count
    } | ConvertTo-Json -Depth 3
    return
  }

  'rollback' {
    $t = Get-Text
    if (-not (Test-Installed $t)) { Write-Host '未安装，无需回滚' -ForegroundColor Yellow; return }
    Set-Text (Remove-Block $t)
    Write-Host '已移除注入器' -ForegroundColor Green
    return
  }

  'apply' {
    if (-not (Test-Path -LiteralPath $injectFile)) { throw "找不到注入脚本：$injectFile" }
    $running = Get-Process -Name 'Trae CN' -ErrorAction SilentlyContinue
    if ($running -and -not $Force) { throw "Trae CN 正在运行（$($running.Count) 进程）。先退出，或加 -Force。" }

    $t = Get-Text
    $t = Remove-Block $t                       # 幂等：先移除旧版本
    $inject = [System.IO.File]::ReadAllText($injectFile)
    $block = "`n;$BEGIN`n$inject`n$END`n"
    $before = $t.Length
    Set-Text ($t + $block)

    # 语法校验
    $check = & node --check $bundle 2>&1
    if ($LASTEXITCODE -ne 0) {
      Set-Text $t
      throw ("注入后语法校验失败，已回滚：`n" + ($check -join "`n"))
    }

    Write-Host ''
    Write-Host '== 输入改写器已注入 ==' -ForegroundColor Green
    Write-Host ("  bundle : {0}" -f $bundle)
    Write-Host ("  增长   : {0} → {1} 字节" -f $before, (Get-Item $bundle).Length)
    Write-Host ("  注入体 : {0} 字节" -f (Get-Item $injectFile).Length)
    Write-Host '  重启 Trae 后生效（从桌面启动器启动会自动保活）' -ForegroundColor Yellow
  }
}
