param(
  [ValidateSet('idle','active')] [string]$Scenario = 'idle',
  [int]$DurationSec = 600,
  [int]$SampleSec = 10,
  [string]$OutFile
)

$ErrorActionPreference = 'Stop'
$proj = 'C:\path\to\your-nextjs-app'
Set-Location $proj
if (-not $OutFile) { $OutFile = Join-Path $proj "scratch\bench\$Scenario.json" }
$log = Join-Path $proj "scratch\bench\$Scenario.devlog.txt"
$target = Join-Path $proj 'src\app\page.tsx'

function Get-LastGetMs([string]$logPath) {
  if (-not (Test-Path $logPath)) { return @{ ms = $null; line = $null } }
  $get = Get-Content $logPath -ErrorAction SilentlyContinue |
         Where-Object { $_ -match 'GET / 200 in ' } | Select-Object -Last 1
  if (-not $get) { return @{ ms = $null; line = $null } }
  $ms = $null
  if     ($get -match 'in ([\d.]+)ms') { $ms = [double]$Matches[1] }
  elseif ($get -match 'in ([\d.]+)s')  { $ms = [double]$Matches[1] * 1000 }
  return @{ ms = $ms; line = ($get.Trim() -replace '\s+', ' ') }
}

function Invoke-TimedGet([string]$url, [string]$logPath) {
  $wall = Measure-Command { try { Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 60 | Out-Null } catch {} }
  Start-Sleep -Milliseconds 400
  $r = Get-LastGetMs $logPath
  return [ordered]@{ wallMs = [math]::Round($wall.TotalMilliseconds); serverMs = $r.ms; devlog = $r.line }
}

function Get-DescendantPids([int]$rootPid) {
  $all = Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId, Name
  $out = New-Object System.Collections.Generic.List[object]
  $q = New-Object System.Collections.Generic.Queue[int]
  $q.Enqueue($rootPid)
  while ($q.Count -gt 0) {
    $cur = $q.Dequeue()
    foreach ($p in ($all | Where-Object { $_.ParentProcessId -eq $cur })) {
      $out.Add($p); $q.Enqueue([int]$p.ProcessId)
    }
  }
  return $out
}

# ---- start dev server ----
if (Test-Path $log) { Remove-Item $log -Force }
$dev = Start-Process -FilePath 'npm.cmd' -ArgumentList 'run','dev' -WorkingDirectory $proj `
  -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru -WindowStyle Hidden

# ---- wait for ready (parse dev log) ----
$port = 3000
$ready = $false
$deadline = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 1
  if (Test-Path $log) {
    $txt = Get-Content $log -Raw -ErrorAction SilentlyContinue
    if ($txt -match 'localhost:(\d+)') { $port = [int]$Matches[1] }
    if ($txt -match 'Ready in') { $ready = $true; break }
  }
}

$base = "http://localhost:$port/"
$pidPeak = @{}          # pid -> max PeakWorkingSet64 seen
$maxInstantSum = 0      # max over time of sum(WorkingSet64)
$maxProcCount = 0
$edits = New-Object System.Collections.Generic.List[string]
$recompileGets = New-Object System.Collections.Generic.List[object]
$steadyGets = New-Object System.Collections.Generic.List[object]
$initialGet = $null
$origContent = Get-Content $target -Raw

# For active scenario, initial compile via one GET (route cold compile)
if ($Scenario -eq 'active' -and $ready) {
  $initialGet = Invoke-TimedGet $base $log
}

# edit schedule (seconds from start of measurement window): 5 edits every ~2 min
$editTimes = @(60,180,300,420,540)
$editIdx = 0
$anchor = "Hero heading"

$start = Get-Date
while (((Get-Date) - $start).TotalSeconds -lt $DurationSec) {
  # sample RAM across dev node processes
  $nodes = Get-DescendantPids $dev.Id | Where-Object { $_.Name -eq 'node.exe' }
  $instant = 0; $count = 0
  foreach ($n in $nodes) {
    try {
      $pr = Get-Process -Id $n.ProcessId -ErrorAction Stop
      $instant += $pr.WorkingSet64
      $count++
      $pk = $pr.PeakWorkingSet64
      if (-not $pidPeak.ContainsKey($n.ProcessId) -or $pk -gt $pidPeak[$n.ProcessId]) {
        $pidPeak[$n.ProcessId] = $pk
      }
    } catch {}
  }
  if ($instant -gt $maxInstantSum) { $maxInstantSum = $instant }
  if ($count -gt $maxProcCount) { $maxProcCount = $count }

  # active: fire scheduled edits
  if ($Scenario -eq 'active') {
    $elapsed = ((Get-Date) - $start).TotalSeconds
    if ($editIdx -lt $editTimes.Count -and $elapsed -ge $editTimes[$editIdx]) {
      $n = $editIdx + 1
      $newLine = "$anchor (edit $n)"
      $cur = Get-Content $target -Raw
      # replace whatever the hero text currently is with the new numbered variant
      $pattern = [regex]::Escape($anchor) + '(?: \(edit \d+\))?'
      $cur = [regex]::Replace($cur, $pattern, $newLine, 1)
      Set-Content -Path $target -Value $cur -NoNewline -Encoding utf8
      $edits.Add($newLine)
      Start-Sleep -Milliseconds 800   # let the file watcher register the change, then GET blocks on recompile
      # GET #1 forces the on-demand recompile (slow); GET #2 is steady-state (cached, fast)
      $rc = Invoke-TimedGet $base $log
      $rc.Insert(0, 'edit', $n)
      $recompileGets.Add($rc)
      Start-Sleep -Seconds 1
      $st = Invoke-TimedGet $base $log
      $st.Insert(0, 'edit', $n)
      $steadyGets.Add($st)
      $editIdx++
    }
  }

  Start-Sleep -Seconds $SampleSec
}

# ---- stop dev tree ----
$toKill = Get-DescendantPids $dev.Id
foreach ($p in $toKill) { try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch {} }
try { Stop-Process -Id $dev.Id -Force -ErrorAction Stop } catch {}

# ---- restore edited file ----
if ($Scenario -eq 'active') {
  & git -C $proj checkout -- src/app/page.tsx 2>$null
}

$sumPeak = 0; foreach ($v in $pidPeak.Values) { $sumPeak += $v }
# steady-state = median of the 5 post-edit steady GET server times
$steadyMs = @($steadyGets | ForEach-Object { $_.serverMs } | Where-Object { $_ -ne $null } | Sort-Object)
$steadyMedian = if ($steadyMs.Count) { $steadyMs[[int]([math]::Floor($steadyMs.Count/2))] } else { $null }
$result = [ordered]@{
  scenario          = $Scenario
  ready             = $ready
  port              = $port
  durationSec       = $DurationSec
  devNodeProcCount  = $maxProcCount
  peakWorkingSetSumBytes = $sumPeak
  peakWorkingSetSumMB    = [math]::Round($sumPeak/1MB,1)
  maxInstantSumBytes = $maxInstantSum
  maxInstantSumMB    = [math]::Round($maxInstantSum/1MB,1)
  perPidPeakMB      = ($pidPeak.GetEnumerator() | ForEach-Object { "$($_.Key)=$([math]::Round($_.Value/1MB,1))MB" }) -join ', '
  edits             = $edits
  initialGet        = $initialGet
  recompileGets     = $recompileGets
  steadyGets        = $steadyGets
  steadyMedianMs    = $steadyMedian
  finishedAt        = (Get-Date).ToString('s')
}
$result | ConvertTo-Json -Depth 5 | Set-Content -Path $OutFile -Encoding utf8
Write-Output "DONE $Scenario -> $OutFile (peakSum=$($result.peakWorkingSetSumMB)MB, procs=$maxProcCount, ready=$ready)"
