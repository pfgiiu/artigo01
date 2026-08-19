param(
  [int]$DurationSec = 600,
  [int]$Runs = 3
)
$ErrorActionPreference = 'Continue'   # never let one transient abort the whole batch
$proj  = 'C:\path\to\your-nextjs-app'
$bench = Join-Path $proj 'scratch\bench'
Set-Location $proj
$progress    = Join-Path $bench 'run-all.progress.jsonl'
$summaryFile = Join-Path $bench 'run-all.summary.json'
$logFile     = Join-Path $bench 'run-all.log'

function Log($m){ $l = "{0}  {1}" -f (Get-Date).ToString('s'), $m; Add-Content -Path $logFile -Value $l -Encoding utf8; Write-Output $l }
function NodeCount { (Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Measure-Object).Count }
function PortFree { -not (Get-NetTCPConnection -LocalPort 3000 -State Listen -ErrorAction SilentlyContinue) }
function NextVersion { try { node -p "require('./node_modules/next/package.json').version" } catch { 'unknown' } }
function Med($a){ $s=@($a|Sort-Object); $n=$s.Count; if($n -eq 0){return $null}; if($n%2){$s[[int](($n-1)/2)]}else{[math]::Round(($s[$n/2-1]+$s[$n/2])/2,1)} }

function ClearNext {
  $p = Join-Path $proj '.next'
  if (Test-Path $p) { try { [System.IO.Directory]::Delete($p,$true); Log ".next cleared" } catch { Log ".next clear failed: $($_.Exception.Message)" } }
}

function EnsureVersion([string]$ver){
  $cur = NextVersion
  if ($cur -eq $ver) { Log "version already next@$ver"; return $true }
  Log "installing next@$ver + eslint-config-next@$ver (current next@$cur)"
  $io = Join-Path $bench "install_$ver.out.log"; $ie = Join-Path $bench "install_$ver.err.log"
  $p = Start-Process -FilePath 'npm.cmd' -ArgumentList 'install','--save-exact',"next@$ver","eslint-config-next@$ver" -NoNewWindow -Wait -PassThru -RedirectStandardOutput $io -RedirectStandardError $ie
  $now = NextVersion
  if ($now -ne $ver) { Log "ERROR: install failed, expected next@$ver got next@$now (npm exit $($p.ExitCode))"; return $false }
  Log "installed next@$now"; return $true
}

function BuildSummary {
  $sum=[ordered]@{}
  foreach($label in '16.3.1','16.2.3'){
    foreach($sc in 'idle','active'){
      $files = Get-ChildItem (Join-Path $bench ("run_{0}_{1}_*.json" -f $label,$sc)) -ErrorAction SilentlyContinue
      $peaks=@(); $procs=@()
      foreach($f in $files){ try{ $j=Get-Content $f.FullName -Raw|ConvertFrom-Json; if($j.ready){ $peaks+=[double]$j.peakWorkingSetSumMB; $procs+=[int]$j.devNodeProcCount } }catch{} }
      $mn = if($peaks.Count){($peaks|Measure-Object -Minimum).Minimum}else{$null}
      $mx = if($peaks.Count){($peaks|Measure-Object -Maximum).Maximum}else{$null}
      $sum["${label}_${sc}"] = [ordered]@{ n=$peaks.Count; peaksMB=$peaks; medianMB=(Med $peaks); minMB=$mn; maxMB=$mx; rangeMB= if($peaks.Count){[math]::Round($mx-$mn,1)}else{$null}; procCounts=$procs }
    }
  }
  $sum['finalNextVersion']=(NextVersion); $sum['updatedAt']=(Get-Date).ToString('s')
  $sum | ConvertTo-Json -Depth 6 | Set-Content -Path $summaryFile -Encoding utf8
}

function RunOne($label,$scenario,$run){
  $perRun = Join-Path $bench ("run_{0}_{1}_{2}.json" -f $label,$scenario,$run)
  if (Test-Path $perRun) {
    try { $j=Get-Content $perRun -Raw|ConvertFrom-Json; if($j.ready -and $j.peakWorkingSetSumMB -gt 0){ Log "SKIP existing $label/$scenario/$run (peak=$($j.peakWorkingSetSumMB)MB)"; return } } catch {}
  }
  $pre=NodeCount; $pf=PortFree; $t=0
  while(($pre -ne 0 -or -not $pf) -and $t -lt 6){ Start-Sleep -Seconds 5; $pre=NodeCount; $pf=PortFree; $t++ }
  $clean = ($pre -eq 0 -and $pf)
  Log "RUN $label/$scenario/$run START (preNode=$pre portFree=$pf clean=$clean)"
  & (Join-Path $bench 'measure.ps1') -Scenario $scenario -DurationSec $DurationSec -SampleSec 10 -OutFile $perRun | Out-Null
  $peak='?'; $procs='?'
  try { $j=Get-Content $perRun -Raw|ConvertFrom-Json; $peak=$j.peakWorkingSetSumMB; $procs=$j.devNodeProcCount
        $rec=[ordered]@{ label=$label; scenario=$scenario; run=$run; preNodeCount=$pre; portFreeBefore=$pf; precondClean=$clean; peakMB=$j.peakWorkingSetSumMB; procCount=$j.devNodeProcCount; steadyMedianMs=$j.steadyMedianMs; ready=$j.ready; ts=(Get-Date).ToString('s') }
        Add-Content -Path $progress -Value ($rec|ConvertTo-Json -Compress) -Encoding utf8 } catch { Log "WARN: could not read $perRun : $($_.Exception.Message)" }
  BuildSummary
  Log "RUN $label/$scenario/$run DONE (peak=${peak}MB procs=$procs clean=$clean)"
}

Log "=== run-all START (Runs=$Runs Dur=${DurationSec}s) initial next@$(NextVersion) node=$(NodeCount) portFree=$(PortFree) ==="

$phases = @( @{label='16.3.1'; ver='16.3.1'}, @{label='16.2.3'; ver='16.2.3'} )
foreach($ph in $phases){
  if(-not (EnsureVersion $ph.ver)){ Log "ABORT phase $($ph.label): version install failed"; continue }
  ClearNext
  foreach($sc in 'idle','active'){ for($r=1;$r -le $Runs;$r++){ RunOne $ph.label $sc $r } }
}

# restore to the upgraded version
if(EnsureVersion '16.3.1'){ Log "restored next@16.3.1" } else { Log "WARN: failed to restore next@16.3.1" }
BuildSummary
Log "=== run-all DONE final next@$(NextVersion) ==="
Write-Output "run-all complete -> $summaryFile"
