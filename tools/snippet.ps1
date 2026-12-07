param(
  [Parameter(Mandatory=$true)][string]$File,
  [Parameter(Mandatory=$true)][string]$Pattern,
  [int]$Before = 400,
  [int]$After = 700,
  [int]$Max = 6,
  [switch]$Raw
)
$t = [System.IO.File]::ReadAllText($File)
$ms = [regex]::Matches($t, $Pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
"### pattern '$Pattern' hits=$($ms.Count)"
$i = 0
foreach ($m in $ms) {
  if ($i -ge $Max) { break }
  $s = [Math]::Max(0, $m.Index - $Before)
  $len = [Math]::Min($Before + $After, $t.Length - $s)
  "----- hit#$i @ $($m.Index) -----"
  if ($Raw) { $t.Substring($s, $len) } else { $t.Substring($s, $len).Replace("`r"," ").Replace("`n"," ") }
  $i++
}
