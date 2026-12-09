#Requires -Version 7
# PreToolUse（Bash、PowerShell）：沒有復原點的刪除一律擋下，改走 reversible-delete skill。
# 放行：可自動產生的資料夾（node_modules、target…）、指令含 `# backup: <復原點>` 或 refs/agent-backup。
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$hook = [Console]::In.ReadToEnd() | ConvertFrom-Json
$cmd = [string]$hook.tool_input.command
$cwd = [string]$hook.cwd
if (-not $cmd) { exit 0 }
if ($cmd -match '#\s*backup:\s*\S') { exit 0 }

$ByName = 'node_modules', '__pycache__', '.pytest_cache', '.mypy_cache', '.ruff_cache', '.next', '.nuxt',
  '.svelte-kit', '.turbo', '.parcel-cache', '.vite'
$ByMarker = @{ target = 'Cargo.toml' }

# commit 訊息與 PR 內文不是指令
$scan = $cmd -replace '(?s)\$\(cat\s*<<-?\s*[''"]?(\w+)[''"]?.*?\n\1\s*\)', '' `
             -replace '(?:\s-m|--message|--body|--title)\s+("(?:[^"\\]|\\.)*"|''[^'']*'')', ''

function Resolve-Arg([string]$t) {
  $t = $t.Trim('"', "'").TrimEnd('/', '\')
  $t = $t -replace '^~(?=[\\/]|$)', $HOME -replace '^/([a-zA-Z])(?=/)', '$1:'
  if (-not [IO.Path]::IsPathRooted($t) -and $cwd) { $t = Join-Path $cwd $t }
  $t
}

function Test-Regenerable([string]$arg) {
  $leaf = ($arg.Trim('"', "'").TrimEnd('/', '\') -split '[\\/]')[-1]
  if ($ByName -contains $leaf) { return $true }
  $marker = $ByMarker[$leaf]
  if (-not $marker -or $arg -match '[\$`*?\[]') { return $false }
  Test-Path -LiteralPath (Join-Path (Split-Path (Resolve-Arg $arg)) $marker)
}

$problems = [Collections.Generic.List[string]]::new()

# 刪檔指令：取出目標，全是可自動產生的資料夾才放行
$verb = '(?im)(?:^|[;&|(\n{"''`]|\bxargs|\s-exec|\bsudo|\bcmd(?:\.exe)?\s+/c|\bcall)\s*(rm|rmdir|unlink|shred|del|erase|rd|ri|Remove-Item)(?=\s|$)([^;&|\n)]*)'
foreach ($m in [regex]::Matches($scan, $verb)) {
  $tokens = [regex]::Matches($m.Groups[2].Value, '"[^"]*"|''[^'']*''|\S+') | ForEach-Object Value
  $targets = @()
  $skip = $false
  foreach ($t in $tokens) {
    if ($skip) { $skip = $false; continue }
    if ($t -match '^-(ErrorAction|ea|WarningAction|wa|InformationAction|ia)$') { $skip = $true; continue }
    if ($t -match '^(-|/[a-zA-Z]$|\d?>|>)') { continue }
    $targets += $t.Trim('"', "'", '`')
  }
  $bad = @($targets | Where-Object { -not (Test-Regenerable $_) })
  if (-not $targets -or $bad) {
    $what = if ($targets) { $bad -join ', ' } else { '（目標來自管線或萬用字元，無法確認）' }
    $problems.Add("$($m.Groups[1].Value)：$what")
  }
}

$rules = @(
  @{ p = '\bfind\b[^;&|\n]*\s-delete\b'; n = 'find -delete' }
  @{ p = '\[(System\.)?IO\.(File|Directory)\]::Delete|\b(shutil\.rmtree|os\.(remove|unlink|rmdir)|fs(Promises)?\.(rm|rmSync|unlink|unlinkSync|rmdir|rmdirSync))\b|\.unlink\(|Clear-Content\b'; n = '程式碼裡的刪檔呼叫' }
  @{ p = '(?i)\b(drop\s+(table|database|schema|collection|view)|truncate\s+(table\s+)?\w|delete\s+from|flushall|flushdb|dropDatabase|deleteMany)\b'; n = '刪除資料庫資料' }
)
foreach ($r in $rules) { if ($scan -match $r.p) { $problems.Add($r.n) } }

$git = @(
  @{ p = '\sreset\b.*--hard'; n = 'git reset --hard' }
  @{ p = '\sclean\b'; unless = '\s(-[a-zA-Z]*n[a-zA-Z]*|--dry-run)\b'; n = 'git clean' }
  @{ p = '\scheckout\b.*(\s--(\s|$)|\s\.(\s|$)|\s-f\b|\s--force\b)'; n = 'git checkout 丟棄修改' }
  @{ p = '\srestore\b'; unless = '--staged(?!.*(--worktree|\s-W\b))'; n = 'git restore' }
  @{ p = '\sswitch\b.*(\s-f\b|--force|--discard-changes)'; n = 'git switch 丟棄修改' }
  @{ p = '\sbranch\b.*(\s-D\b|\s-f\b|--force)'; n = 'git branch -D/-f' }
  @{ p = '\sstash\s+(drop|clear)\b'; n = 'git stash drop/clear' }
  @{ p = '\sworktree\s+remove\b'; n = 'git worktree remove' }
  @{ p = '\spush\b.*(\s-f\b|--force|\s\+\S|--delete|\s-d\b|\s:\S)'; n = 'git push 強制或刪除遠端' }
)
if ($scan -notmatch 'refs/agent-backup') {
  foreach ($seg in $scan -split '&&|\|\||[;|\n]') {
    if ($seg -notmatch '\bgit\b') { continue }
    foreach ($g in $git) {
      if ($seg -cmatch $g.p -and -not ($g.unless -and $seg -cmatch $g.unless)) { $problems.Add($g.n) }
    }
  }
}

if (-not $problems.Count) { exit 0 }
$trash = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../skills/reversible-delete/trash.ps1'))
[Console]::Error.WriteLine(@"
已擋下沒有復原點的刪除：$(($problems | Select-Object -Unique) -join '；')
依 reversible-delete skill 處理：
- 檔案、資料夾：改用 pwsh -NoProfile -File "$trash" <路徑...> -Reason "<原因>"。
- git、資料庫、設定：先建立復原點，再執行原指令並在末尾加上 `# backup: <復原點>`（refs/agent-backup/…、回收區 id）。
- 這個指令其實不刪任何東西（例如搜尋文字）：在末尾加上 `# backup: n/a <原因>`。
"@)
exit 2
