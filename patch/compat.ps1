#requires -Version 7.0
<#
  Trae CN 补丁标记判定（版本无关）
  ------------------------------------------------------------------
  为什么需要：3.4.30 / 3.4.38 / 3.4.44 三次升级里 bundle 里的局部变量名
  每次都在变（ke→ve、Ne→Se、_e→Je、Ce→be→Oe、_e→Je…）。
  这里用正则匹配"已打补丁后的形态"，不依赖任何固定变量名。

  用法：
    . "$PSScriptRoot\..\patch\compat.ps1"
    $state = Get-CnPatchState $text     # @{ A=..; B=..; C=..; D=.. }
    if (Test-CnPatchedAll $text) { ... }
#>

$script:CnPatchMarker = [ordered]@{
  # A: <id>=this._resolvePermissionProfileId(e,t.is_internal)||"full_access",
  A = '[A-Za-z_$][\w$]*=this\._resolvePermissionProfileId\(e,t\.is_internal\)\|\|"full_access",'
  # B: <obj>.agent_tool_approval_type="full_access";
  B = '[A-Za-z_$][\w$]*\.agent_tool_approval_type="full_access";'
  # C: <obj>.builtin_on_restrict=!1;
  C = '[A-Za-z_$][\w$]*\.builtin_on_restrict=!1;'
  # D: security_rules:[]
  D = 'security_rules:\[\]'
}

function Test-CnPatchMarker {
  param([string]$Text, [string]$Id)
  if (-not $script:CnPatchMarker.Contains($Id)) { return $false }
  return [regex]::IsMatch([string]$Text, $script:CnPatchMarker[$Id])
}

function Get-CnPatchState {
  param([string]$Text)
  $out = [ordered]@{}
  foreach ($k in $script:CnPatchMarker.Keys) {
    $out[$k] = [regex]::IsMatch([string]$Text, $script:CnPatchMarker[$k])
  }
  return $out
}

function Test-CnPatchedAll {
  param([string]$Text)
  $s = Get-CnPatchState $Text
  return -not ($s.Values -contains $false)
}