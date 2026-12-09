#Requires -Version 7
<#
.SYNOPSIS
  可復原的刪除：把檔案或資料夾移進同一磁碟的 .agent-trash，並記錄原始位置。
.EXAMPLE
  trash.ps1 build\old.txt src\legacy -Reason "移除舊版"
  trash.ps1 -List
  trash.ps1 -Restore last
  trash.ps1 -Restore 20261209-153012-a1b2c3 -To D:\elsewhere\old.txt
  trash.ps1 -Purge -Days 30
#>
[CmdletBinding(DefaultParameterSetName = 'Trash')]
param(
  [Parameter(ParameterSetName = 'Trash', Mandatory, Position = 0, ValueFromRemainingArguments)]
  [string[]]$Path,
  [Parameter(ParameterSetName = 'Trash')][string]$Reason = '',
  [Parameter(ParameterSetName = 'Trash')][switch]$Outside,
  [Parameter(ParameterSetName = 'List', Mandatory)][switch]$List,
  [Parameter(ParameterSetName = 'Restore', Mandatory)][string]$Restore,
  [Parameter(ParameterSetName = 'Restore')][string]$To,
  [Parameter(ParameterSetName = 'Purge', Mandatory)][switch]$Purge,
  [Parameter(ParameterSetName = 'Purge')][int]$Days = 30,
  [Parameter(ParameterSetName = 'Purge')][switch]$Auto
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$PSStyle.OutputRendering = 'PlainText'
$HomeTrash = Join-Path $HOME '.agent-trash'
$Index = Join-Path $HomeTrash 'index.jsonl'
$Sep = [IO.Path]::DirectorySeparatorChar

function Test-Under([string]$child, [string]$parent) {
  $child.StartsWith($parent.TrimEnd($Sep) + $Sep, [StringComparison]::OrdinalIgnoreCase)
}

function Get-TrashRoot([string]$full) {
  $root = [IO.Path]::GetPathRoot($full)
  if ($root -ieq [IO.Path]::GetPathRoot($HOME)) { return $HomeTrash }
  Join-Path $root '.agent-trash'
}

function New-HiddenDir([string]$dir) {
  if (Test-Path -LiteralPath $dir) { return }
  $d = New-Item -ItemType Directory -Force $dir
  if ($IsWindows) { $d.Attributes = $d.Attributes -bor [IO.FileAttributes]::Hidden }
}

function Read-Index {
  if (-not (Test-Path -LiteralPath $Index)) { return @() }
  @(Get-Content -LiteralPath $Index | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
}

function Get-Live { @(Read-Index | Where-Object { Test-Path -LiteralPath $_.stored }) }

switch ($PSCmdlet.ParameterSetName) {
  'Trash' {
    $cwd = (Get-Location).ProviderPath
    $items = foreach ($p in $Path) {
      $item = Get-Item -LiteralPath $p -Force
      $full = $item.FullName.TrimEnd($Sep)
      if ($full -eq [IO.Path]::GetPathRoot($full).TrimEnd($Sep) -or $full -ieq $HOME -or (Test-Under $cwd $full) -or $full -ieq $cwd) {
        throw "拒絕：$full 是磁碟根目錄、家目錄，或包含目前工作目錄"
      }
      if ($full -match '[\\/]\.agent-trash([\\/]|$)') { throw "拒絕：$full 已在回收區，永久刪除用 -Purge" }
      if (-not $Outside -and -not (Test-Under $full $cwd)) {
        throw "拒絕：$full 在工作目錄 $cwd 之外。確認這就是要刪的東西後加 -Outside"
      }
      [pscustomobject]@{ Item = $item; Full = $full }
    }

    $id = '{0:yyyyMMdd-HHmmss}-{1}' -f (Get-Date), [guid]::NewGuid().ToString('N').Substring(0, 6)
    New-HiddenDir $HomeTrash
    $n = 0
    foreach ($it in $items) {
      $root = Get-TrashRoot $it.Full
      New-HiddenDir $root
      $slot = Join-Path $root $id $n
      New-Item -ItemType Directory -Force $slot | Out-Null
      $stored = Join-Path $slot $it.Item.Name
      Move-Item -LiteralPath $it.Full -Destination $stored
      [ordered]@{
        id = $id; original = $it.Full; stored = $stored; batch = (Join-Path $root $id)
        trashedAt = (Get-Date).ToString('o'); reason = $Reason; cwd = $cwd
      } | ConvertTo-Json -Compress | Add-Content -LiteralPath $Index
      "已移到回收區 [$id] $($it.Full)"
      $n++
    }
    "還原：trash.ps1 -Restore $id"
  }

  'List' {
    Get-Live | Sort-Object trashedAt -Descending |
      Select-Object id, @{ n = 'trashedAt'; e = { ([datetime]$_.trashedAt).ToString('yyyy-MM-dd HH:mm') } }, reason, original |
      Format-Table -AutoSize -Wrap
  }

  'Restore' {
    $live = Get-Live
    $rid = if ($Restore -eq 'last') { ($live | Sort-Object trashedAt -Descending | Select-Object -First 1).id } else { $Restore }
    $batch = @($live | Where-Object id -eq $rid)
    if (-not $batch) { throw "回收區沒有 [$Restore]，用 -List 查看" }
    if ($To -and $batch.Count -gt 1) { throw "[$rid] 有 $($batch.Count) 個項目，-To 只能用在單一項目" }

    $plan = foreach ($e in $batch) { [pscustomobject]@{ E = $e; Dest = ($To ? $PSCmdlet.GetUnresolvedProviderPathFromPSPath($To) : $e.original) } }
    $taken = @($plan | Where-Object { Test-Path -LiteralPath $_.Dest })
    if ($taken) { throw "目標已存在，未還原任何項目：$($taken.Dest -join ', ')。用 -To 指定其他位置" }

    foreach ($x in $plan) {
      New-Item -ItemType Directory -Force (Split-Path $x.Dest) | Out-Null
      Move-Item -LiteralPath $x.E.stored -Destination $x.Dest
      [IO.Directory]::Delete((Split-Path $x.E.stored))
      "已還原 $($x.Dest)"
    }
    foreach ($b in ($batch.batch | Select-Object -Unique)) {
      if (-not (Get-ChildItem -LiteralPath $b -Force)) { [IO.Directory]::Delete($b) }
    }
  }

  'Purge' {
    # -Auto：保留本半月與上一個半月（1–15、16–月底），例如 3/1 起刪除 2/15 以前的項目
    $cut = if ($Auto) {
      $today = (Get-Date).Date
      $half = $today.AddDays(1 - $today.Day + ($today.Day -gt 15 ? 15 : 0))
      $half.Day -eq 1 ? $half.AddMonths(-1).AddDays(15) : $half.AddDays(-15)
    } else { (Get-Date).AddDays(-$Days) }
    $old = @(Get-Live | Where-Object { [datetime]$_.trashedAt -lt $cut })
    foreach ($b in ($old.batch | Select-Object -Unique)) {
      if ($b -notmatch '[\\/]\.agent-trash[\\/][^\\/]+$') { throw "回收區記錄異常，停止：$b" }
      Remove-Item -LiteralPath $b -Recurse -Force
      if (-not $Auto) { "已永久刪除 $b" }
    }
    $keep = @(Read-Index | Where-Object { Test-Path -LiteralPath $_.stored } | ForEach-Object { $_ | ConvertTo-Json -Compress })
    Set-Content -LiteralPath $Index -Value $keep
    if (-not $Auto) { "回收區剩 $($keep.Count) 個項目" }
  }
}
