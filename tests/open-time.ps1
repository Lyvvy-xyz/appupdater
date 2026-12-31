# Times how long each given copy of AppUpdater takes from process start until its page is loaded, alternating between them.
# "new" launches get an empty browser profile, "again" launches reuse the one just made.
param([Parameter(Mandatory)][string[]]$HostPath, [int]$Rounds = 4, [int]$Port = 9444)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "appupdater-open-$([guid]::NewGuid().ToString('N'))"
$saved = $env:ProgramData, $env:LOCALAPPDATA, $env:APPUPDATER_DEBUG_PORT
$times = [ordered]@{}
function Measure-Open([string]$Path) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $app = Start-Process powershell.exe -PassThru -ArgumentList '-NoProfile', '-Sta', '-ExecutionPolicy', 'Bypass', '-File', "`"$Path`""
  try {
    while ($clock.Elapsed.TotalSeconds -lt 60 -and -not $app.HasExited) {
      # A refused connection takes Windows seconds to report, so each try is abandoned early.
      $client = New-Object Net.Sockets.TcpClient
      try { $open = $client.ConnectAsync('127.0.0.1', $Port).Wait(60) } catch { $open = $false } finally { $client.Dispose() }
      if ($open) {
        try { if (@(Invoke-RestMethod "http://127.0.0.1:$Port/json/list" -TimeoutSec 2 | ForEach-Object { $_ } | Where-Object { $_.title -eq 'AppUpdater' }).Count) { return $clock.Elapsed.TotalSeconds } } catch { $null = $_ }
      }
      Start-Sleep -Milliseconds 25
    }
    throw "$Path did not open."
  } finally {
    if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force }
    for ($i = 0; $i -lt 60 -and (Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe'" | Where-Object { $_.CommandLine -like "*$(Split-Path $root -Leaf)*" }); $i++) { Start-Sleep -Milliseconds 250 }
  }
}
try {
  $env:APPUPDATER_DEBUG_PORT = "$Port"
  $env:ProgramData = Join-Path $root 'ProgramData'
  [void](New-Item -ItemType Directory -Force -Path (Join-Path $env:ProgramData 'AppUpdater'))
  '{"OfflineMode":true,"OnboardingSeen":true,"DisableReleaseCheck":true}' | Set-Content (Join-Path $env:ProgramData 'AppUpdater/.appupdater-config') -Encoding UTF8
  # Round 0 warms the disk cache and downloads WebView2 where it is missing; it is not counted.
  foreach ($round in 0..$Rounds) {
    foreach ($path in $HostPath) {
      $env:LOCALAPPDATA = Join-Path $root "$([IO.Path]::GetFileNameWithoutExtension($path))-$round"
      [void](New-Item -ItemType Directory -Force -Path $env:LOCALAPPDATA)
      foreach ($kind in 'new', 'again') {
        $took = Measure-Open $path
        $key = "$([IO.Path]::GetFileNameWithoutExtension($path)) $kind"
        if ($round) { if (-not $times.Contains($key)) { $times[$key] = @() }; $times[$key] += $took }
      }
    }
  }
} finally { $env:ProgramData, $env:LOCALAPPDATA, $env:APPUPDATER_DEBUG_PORT = $saved }
$report = foreach ($key in $times.Keys) { $sorted = @($times[$key] | Sort-Object); '{0}: median {1:0.00}s ({2})' -f $key, $sorted[[int][Math]::Floor($sorted.Count / 2)], (($sorted | ForEach-Object { '{0:0.00}' -f $_ }) -join ', ') }
$report
if ($env:GITHUB_ACTIONS) { Write-Host "::notice title=Opening times::$($report -join '%0A')" }
