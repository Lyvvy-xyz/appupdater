<#
Opens AppUpdater the ways people do and checks what they see first.
Runs on a throwaway Windows machine with administrator rights: it uses the real %ProgramData%\AppUpdater.
#>
param(
  [string]$HostPath = (Join-Path $PSScriptRoot '../host.ps1'),
  [string]$ShotDir = (Join-Path ([IO.Path]::GetTempPath()) 'launch-shots'),
  [int]$Port = 9333
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$HostPath = (Resolve-Path -LiteralPath $HostPath).Path
$data = Join-Path $env:ProgramData 'AppUpdater'
if (Test-Path -LiteralPath $data) { throw "$data already exists. This test needs a machine AppUpdater has never run on." }
New-Item -ItemType Directory -Path $ShotDir -Force | Out-Null
$logFile = Join-Path $data 'AppUpdater.log'
$configFile = Join-Path $data '.appupdater-config'
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script:fails = @()
$script:passes = @()

Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -Namespace LaunchTest -Name Screen -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string className, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
'@

function Assert($Condition, [string]$Message) {
  if ($Condition) { Write-Host "  PASS $Message" -ForegroundColor Green; $script:passes += $Message; return }
  Write-Host "  FAIL $Message" -ForegroundColor Red
  if ($env:GITHUB_ACTIONS) { Write-Host "::error title=Launch test::$Message" }
  $script:fails += $Message
}
function Test-Window([string]$Title) { [LaunchTest.Screen]::FindWindow([NullString]::Value, $Title) -ne [IntPtr]::Zero }
function Save-Screen([string]$Name) {
  $size = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Size
  $image = New-Object Drawing.Bitmap $size.Width, $size.Height
  $canvas = [Drawing.Graphics]::FromImage($image)
  try { $canvas.CopyFromScreen(0, 0, 0, 0, $size); $image.Save((Join-Path $ShotDir "$Name.jpg"), [Drawing.Imaging.ImageFormat]::Jpeg) }
  catch { Write-Host "Screenshot failed: $($_.Exception.Message)" -ForegroundColor Yellow }
  finally { $canvas.Dispose(); $image.Dispose() }
}
function Get-AppProcess {
  $leaf = [regex]::Escape((Split-Path $HostPath -Leaf))
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe' or Name='pwsh.exe'" |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match "-File `"?[^`"]*$leaf" }
}
function Stop-App {
  Get-AppProcess | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  for ($i = 0; $i -lt 40 -and (Get-AppProcess); $i++) { Start-Sleep -Milliseconds 250 }
  Start-Sleep -Seconds 1
}
function Get-OpenedCount {
  if (-not (Test-Path -LiteralPath $logFile)) { return 0 }
  $stream = [IO.File]::Open($logFile, 'Open', 'Read', 'ReadWrite')
  try { [regex]::Matches((New-Object IO.StreamReader($stream)).ReadToEnd(), 'Opened in ').Count } finally { $stream.Dispose() }
}
function Wait-Opened([int]$Before, [int]$Seconds = 90) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
    if ((Get-OpenedCount) -gt $Before) { return $true }
    if (Test-Window 'AppUpdater startup message') { return $false }
    Start-Sleep -Milliseconds 300
  }
  return $false
}
function Invoke-PageScript([string]$Script) {
  $page = Invoke-RestMethod "http://127.0.0.1:$Port/json/list" -TimeoutSec 5 | Where-Object { $_.type -eq 'page' } | Select-Object -First 1
  $socket = New-Object Net.WebSockets.ClientWebSocket
  $none = [Threading.CancellationToken]::None
  try {
    # Cast away: Windows PowerShell returns an object from a wait that has no result.
    [void]$socket.ConnectAsync([Uri]$page.webSocketDebuggerUrl, $none).GetAwaiter().GetResult()
    $body = @{ id = 1; method = 'Runtime.evaluate'; params = @{ expression = $Script; returnByValue = $true } } | ConvertTo-Json -Compress -Depth 5
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    [void]$socket.SendAsync((New-Object ArraySegment[byte] -ArgumentList @(, $bytes)), 'Text', $true, $none).GetAwaiter().GetResult()
    $buffer = New-Object byte[] 65536
    $text = ''
    do {
      $part = $socket.ReceiveAsync((New-Object ArraySegment[byte] -ArgumentList @(, $buffer)), $none).GetAwaiter().GetResult()
      $text += [Text.Encoding]::UTF8.GetString($buffer, 0, $part.Count)
    } until ($part.EndOfMessage)
    # A script that returns nothing has no value property.
    return ($text | ConvertFrom-Json).result.result | Select-Object -ExpandProperty value -ErrorAction SilentlyContinue
  } finally { $socket.Dispose() }
}
function Wait-Page([string]$Script, [int]$Seconds = 15) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
    try { if (Invoke-PageScript $Script) { return $true } } catch { Write-Verbose $_.Exception.Message }
    Start-Sleep -Milliseconds 300
  }
  return $false
}

$welcome = "!document.getElementById('ui-dlg').hidden && document.getElementById('ui-dlg-title').textContent.indexOf('What will you use') === 0"
$tour = "document.getElementById('tour-overlay').style.display === 'block' && document.getElementById('tour-title').textContent !== ''"
$file = '"{0}"' -f $HostPath
$originalPort = $env:APPUPDATER_DEBUG_PORT
try {
  $env:APPUPDATER_DEBUG_PORT = "$Port"

  Write-Host 'First launch on a new PC'
  $before = Get-OpenedCount
  Start-Process $powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $file"
  $sawProgress = $false
  for ($i = 0; $i -lt 100 -and -not $sawProgress; $i++) { $sawProgress = Test-Window 'AppUpdater is opening'; Start-Sleep -Milliseconds 100 }
  Start-Sleep -Milliseconds 700
  Save-Screen 'progress'
  Assert $sawProgress 'The progress window shows while AppUpdater opens'
  Assert (Wait-Opened $before 240) 'AppUpdater opens'
  Assert (Wait-Page $welcome) 'The first launch asks what AppUpdater will be used for'
  Assert (-not (Test-Window 'AppUpdater is opening')) 'The progress window is gone when the question shows'
  Assert ((Invoke-PageScript '1 === 2') -eq $false) 'A page check can fail'
  Assert (-not (Invoke-PageScript $tour)) 'The tour waits for the answer'
  Save-Screen 'first-launch'
  [void](Invoke-PageScript "document.querySelector('#ui-dlg [data-ui=cancel]').click()")
  Assert (Wait-Page $tour) 'The guided tour starts after the question'
  Save-Screen 'tour'
  [void](Invoke-PageScript 'endTour(true)')
  for ($i = 0; $i -lt 40; $i++) {
    if ((Test-Path -LiteralPath $configFile) -and (Get-Content -LiteralPath $configFile -Raw) -match '"OnboardingSeen":\s*true') { break }
    Start-Sleep -Milliseconds 250
  }
  Assert ((Get-Content -LiteralPath $configFile -Raw) -match '"OnboardingSeen":\s*true') 'Finishing the tour is saved'
  Stop-App

  Write-Host 'Second launch'
  $before = Get-OpenedCount
  Start-Process $powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $file"
  Assert (Wait-Opened $before) 'AppUpdater opens a second time'
  Assert (@(Get-ChildItem (Join-Path $data 'fonts') -Filter *.ttf).Count -eq 3) 'The startup windows have their fonts'
  Start-Sleep -Seconds 2
  Assert (-not (Invoke-PageScript "($welcome) || ($tour)")) 'The question and the tour do not come back'
  Stop-App

  Write-Host 'Opened from PowerShell 7'
  $pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  Assert $pwsh 'PowerShell 7 is installed on the test machine'
  if ($pwsh) {
    $before = Get-OpenedCount
    Start-Process $pwsh.Source -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $file"
    Assert (Wait-Opened $before) 'AppUpdater opens from PowerShell 7'
    $ran = @(Get-AppProcess | ForEach-Object Name | Sort-Object -Unique) -join ', '
    Assert ($ran -eq 'powershell.exe') "It runs in Windows PowerShell: $ran"
    Save-Screen 'powershell-7'
    Stop-App
  }

  Write-Host 'Opened from 32-bit PowerShell'
  $before = Get-OpenedCount
  Start-Process (Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $file"
  Assert (Wait-Opened $before) 'AppUpdater opens from 32-bit PowerShell'
  Assert (-not (Get-AppProcess | Where-Object { $_.ExecutablePath -like '*SysWOW64*' })) 'It runs in 64-bit PowerShell'
  Stop-App

  Write-Host 'Opened normally by an administrator'
  # A new administrator signs in with a filtered token, as people do with UAC on. Elevation is approved without the
  # prompt, which nothing here could click.
  $policy = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
  $asked = (Get-ItemProperty $policy).ConsentPromptBehaviorAdmin
  $secret = New-Object Security.SecureString
  ('Aa1!' + [guid]::NewGuid().ToString('N')).ToCharArray() | ForEach-Object { $secret.AppendChar($_) }
  New-LocalUser -Name 'launchtest' -Password $secret | Out-Null
  Add-LocalGroupMember -SID 'S-1-5-32-544' -Member 'launchtest'
  Set-ItemProperty $policy ConsentPromptBehaviorAdmin 0
  try {
    $who = Join-Path $env:PUBLIC 'launch-who.txt'
    $login = New-Object pscredential "$env:COMPUTERNAME\launchtest", $secret
    $probe = "([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) | Set-Content '$who'"
    Start-Process $powershell -Credential $login -WorkingDirectory $env:PUBLIC -Wait -ArgumentList "-NoProfile -Command $probe"
    Assert ((Get-Content $who -Raw).Trim() -eq 'False') 'The account starts programs without administrator rights'
    $before = Get-OpenedCount
    Start-Process $powershell -Credential $login -WorkingDirectory $env:PUBLIC -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $file"
    Assert (Wait-Opened $before) 'AppUpdater gives itself administrator rights and opens'
    $ran = @(Get-AppProcess | ForEach-Object CommandLine) -join ' | '
    Assert ($ran -match '-Relaunched') 'The copy that opened is the elevated one'
    Save-Screen 'self-elevated'
  } finally {
    Stop-App
    Set-ItemProperty $policy ConsentPromptBehaviorAdmin $asked
    Remove-LocalUser -Name 'launchtest'
  }

  (New-Object -ComObject Shell.Application).MinimizeAll()
  Write-Host 'Opened without administrator rights'
  $before = Get-OpenedCount
  & "$env:SystemRoot\System32\runas.exe" /trustlevel:0x20000 "$powershell -NoProfile -ExecutionPolicy Bypass -File \`"$HostPath\`"" | Out-Host
  $opened = Wait-Opened $before 60
  # The window exists a moment before it is drawn.
  Start-Sleep -Seconds 2
  Save-Screen 'not-admin'
  # With UAC off, or an account Windows will not elevate, the right answer is a message and not a loop.
  $told = [LaunchTest.Screen]::IsWindowVisible([LaunchTest.Screen]::FindWindow([NullString]::Value, 'AppUpdater startup message'))
  $uac = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').EnableLUA
  Write-Host "::notice title=Not admin::opened: $opened; message: $told; EnableLUA: $uac; copies running: $(@(Get-AppProcess).Count)"
  Assert ($opened -or $told) 'Without administrator rights AppUpdater asks for them and opens, or says why it cannot'
  Assert (@(Get-AppProcess).Count -le 1) 'Only one copy is left running'
} finally {
  if ($env:GITHUB_ACTIONS) { Write-Host "::notice title=Launch checks passed::$($script:passes -join '%0A')" }
  Stop-App
  $env:APPUPDATER_DEBUG_PORT = $originalPort
}
if ($script:fails) { Write-Host "$($script:fails.Count) launch check(s) FAILED" -ForegroundColor Red; exit 1 }
Write-Host 'All launch checks passed' -ForegroundColor Green
exit 0
