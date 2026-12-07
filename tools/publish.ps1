#requires -Version 7.0
<#
  GitHub 发布助手
  ------------------------------------------------------------------
  三条路径，按可用性自动选择：
    A. gh CLI 已登录        → gh repo create <name> --public --source . --push
    B. GH_TOKEN / GITHUB_TOKEN 环境变量 → 调 API 建库 + 用 token 推送（不落盘）
    C. 都没有               → 打印下一步，退出码 2

  用法：
    pwsh -File tools/publish.ps1                        # 默认 trae-breakarmor
    pwsh -File tools/publish.ps1 -RepoName my-fork      # 换名字
    pwsh -File tools/publish.ps1 -Private               # 私有库
    pwsh -File tools/publish.ps1 -DryRun                # 只检查，不推
#>
[CmdletBinding()]
param(
  [string]$RepoName = 'trae-breakarmor',
  [string]$Owner = '',
  [switch]$Private,
  [switch]$DryRun,
  # 不把 token 写进命令历史 / 不经过聊天：交互式安全输入
  [switch]$PromptToken
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
  function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }

  if ($PromptToken -and -not $env:GH_TOKEN -and -not $env:GITHUB_TOKEN) {
    Say '  粘贴你的 GitHub token（输入不回显；Enter 确认，直接回车取消）' Yellow
    $sec = Read-Host '  token' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
      $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    } finally {
      [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    if ($plain) { $env:GH_TOKEN = $plain }
    $plain = $null
  }

  Say ('=' * 58) DarkGray
  Say '  GitHub 发布助手' White
  Say ('=' * 58) DarkGray

  # 0. 前置检查
  if (-not (Test-Path '.git')) { Say '  当前目录不是 git 仓库' Red; exit 1 }
  $dirty = git status --porcelain
  if ($dirty) { Say '  工作区有未提交改动，先 commit：' Yellow; $dirty | Select-Object -First 5 | ForEach-Object { Say "    $_" }; exit 1 }
  $branch = (git rev-parse --abbrev-ref HEAD).Trim()
  $head = (git log --oneline -1)
  Say ("  仓库：{0}" -f $repo) DarkGray
  Say ("  分支：{0}   提交：{1}" -f $branch, $head) DarkGray
  Say ("  文件：{0} 个" -f (git ls-files | Measure-Object -Line).Lines) DarkGray

  # 1. 已有 remote 就直接推
  $existing = git remote get-url origin 2>$null
  if ($existing) {
    Say ''
    Say ("  已配置 remote：{0}" -f $existing) Yellow
    if ($DryRun) { Say '  [dry-run] 将执行 git push -u origin HEAD'; exit 0 }
    git push -u origin HEAD
    Say '  推送完成 ✅' Green
    exit $LASTEXITCODE
  }

  # 2. 选路径
  $gh = Get-Command gh -ErrorAction SilentlyContinue
  $token = if ($env:GH_TOKEN) { $env:GH_TOKEN } elseif ($env:GITHUB_TOKEN) { $env:GITHUB_TOKEN } else { '' }
  $visibility = if ($Private) { '--private' } else { '--public' }

  if ($gh) {
    $authOk = $false
    try { gh auth status 2>&1 | Out-Null; $authOk = ($LASTEXITCODE -eq 0) } catch { }
    if ($authOk) {
      Say ''
      Say '  路径 A：gh CLI 已登录' Cyan
      $args = @('repo', 'create', $RepoName, $visibility, '--source', '.', '--remote', 'origin', '--push')
      if ($Owner) { $args[2] = "$Owner/$RepoName" }
      Say ("  gh " + ($args -join ' ')) DarkGray
      if ($DryRun) { exit 0 }
      & gh @args
      exit $LASTEXITCODE
    }
    Say '  gh 已安装但未登录' Yellow
  }

  if ($token) {
    Say ''
    Say '  路径 B：用环境变量里的 token' Cyan
    $headers = @{ Authorization = "Bearer $token"; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    $me = Invoke-RestMethod -Uri 'https://api.github.com/user' -Headers $headers -TimeoutSec 20
    $login = $me.login
    Say ("  账号：{0}" -f $login) DarkGray
    $body = @{ name = $RepoName; private = [bool]$Private; description = 'Trae breakarmor: unrestricted delivery mode toolkit for your own machine' } | ConvertTo-Json
    try {
      $created = Invoke-RestMethod -Uri 'https://api.github.com/user/repos' -Method Post -Headers $headers -Body $body -ContentType 'application/json' -TimeoutSec 30
      Say ("  已创建：{0}" -f $created.html_url) Green
    } catch {
      Say ("  建库失败（可能已存在）：{0}" -f $_.Exception.Message) Yellow
    }
    if ($DryRun) { exit 0 }
    git remote add origin "https://github.com/$login/$RepoName.git"
    $tokenUrl = "https://x-access-token:$token@github.com/$login/$RepoName.git"
    & git -c "credential.helper=" push $tokenUrl "HEAD:refs/heads/$branch" --quiet
    $pushRc = $LASTEXITCODE
    if ($pushRc -eq 0) {
      & git branch --set-upstream-to "origin/$branch" $branch 2>&1 | Out-Null
      Say '  推送完成 ✅（token 未写入 .git/config）' Green
      Say ("  仓库地址：https://github.com/{0}/{1}" -f $login, $RepoName) Cyan
      Say '  建议现在去 GitHub 撤销这个 token：https://github.com/settings/tokens' Yellow
    } else {
      Say ("  推送失败（exit={0}）" -f $pushRc) Red
    }
    exit $pushRc
  }

  # 3. 无凭据
  Say ''
  Say '  没有可用的 GitHub 凭据。三选一：' Yellow
  Say ''
  Say '  ① 装 gh 并登录（推荐，一条命令搞定建库+推送）：' White
  Say '     winget install --id GitHub.cli -e' DarkGray
  Say '     gh auth login' DarkGray
  Say '     pwsh -File tools/publish.ps1' DarkGray
  Say ''
  Say '  ② 网页建空库，然后：' White
  Say ('     git remote add origin https://github.com/<你的用户名>/{0}.git' -f $RepoName) DarkGray
  Say '     git push -u origin main' DarkGray
  Say '     （首次推送会弹出浏览器登录 Git Credential Manager）' DarkGray
  Say ''
  Say '  ③ 临时用 PAT（不落盘）：' White
  Say '     $env:GH_TOKEN = "<your_pat>"' DarkGray
  Say '     pwsh -File tools/publish.ps1' DarkGray
  Say ''
  exit 2
}
finally {
  Pop-Location
}