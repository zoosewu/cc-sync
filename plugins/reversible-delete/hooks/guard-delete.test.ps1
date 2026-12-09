# pwsh guard-delete.test.ps1：每個指令預期的 exit code（0 放行、2 擋下）
$hook = Join-Path $PSScriptRoot 'guard-delete.ps1'
$cwd = Join-Path ([IO.Path]::GetTempPath()) 'guard-delete-fixture'
New-Item -ItemType Directory -Force (Join-Path $cwd 'src-tauri') | Out-Null
New-Item -ItemType File -Force (Join-Path $cwd 'src-tauri/Cargo.toml') | Out-Null
$cases = [ordered]@{
  'rm -rf node_modules'                                   = 0
  'rm -rf src-tauri/target'                               = 0
  'cd x && rm -rf "packages/a/node_modules" dist'          = 2
  'rm -rf target'                                         = 2
  'Remove-Item -Recurse -Force node_modules -ErrorAction SilentlyContinue' = 0
  'Remove-Item -Recurse -Force src'                       = 2
  'Get-ChildItem *.log | Remove-Item'                     = 2
  'rm foo.txt'                                            = 2
  'del /s /q build'                                       = 2
  'find . -name "*.tmp" -delete'                          = 2
  'python -c "import shutil; shutil.rmtree(''x'')"'      = 2
  'pwsh -c "Remove-Item x"'                               = 2
  'git reset --hard HEAD~1'                               = 2
  'git update-ref refs/agent-backup/t $(git stash create) && git reset --hard' = 0
  'git reset --hard  # backup: refs/agent-backup/t'       = 0
  'git clean -fd'                                         = 2
  'git clean -nd'                                         = 0
  'git checkout -- src/a.ts'                              = 2
  'git checkout -b feature'                               = 0
  'git restore src/a.ts'                                  = 2
  'git restore --staged src/a.ts'                         = 0
  'git branch -D old'                                     = 2
  'git branch -d merged'                                  = 0
  'git push --force-with-lease'                           = 2
  'git push origin main'                                  = 0
  'git stash drop'                                        = 2
  'psql -c "DELETE FROM users"'                           = 2
  'git status && git diff'                                = 0
  'ls -la; cat README.md | grep remove'                   = 0
  "git commit -m `"rm unused DELETE FROM docs`""          = 0
  "git commit -m `"`$(cat <<'EOF'`nrm old files`nEOF`n)`"" = 0
  'npm rm lodash'                                         = 0
  'pnpm test:run'                                         = 0
  'grep -rn "DROP TABLE" src  # backup: n/a 搜尋文字'      = 0
  'pwsh -NoProfile -File ~/.claude/skills/reversible-delete/trash.ps1 a b' = 0
}
$fail = 0
foreach ($c in $cases.GetEnumerator()) {
  $json = @{ tool_name = 'Bash'; cwd = $cwd; tool_input = @{ command = $c.Key } } | ConvertTo-Json -Compress
  $err = $json | pwsh -NoProfile -File $hook 2>&1
  $code = $LASTEXITCODE
  $ok = $code -eq $c.Value
  if (-not $ok) { $fail++ }
  '{0} [{1}] {2}{3}' -f ($ok ? 'ok  ' : 'FAIL'), $code, $c.Key, ($code -eq 2 ? "  → $(($err | Select-Object -First 1))" : '')
}
"failures: $fail"
