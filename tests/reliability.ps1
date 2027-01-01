param([string]$HostPath = (Join-Path $PSScriptRoot '../host.ps1'))
$ErrorActionPreference = 'Stop'
$hostSource = [IO.File]::ReadAllText((Resolve-Path $HostPath))
$block = [regex]::Match($hostSource, '(?ms)^\$__CoreText = @''\r?\n(.*?)\r?\n^''@').Groups[1].Value
$coreSource = (($block -split '\r?\n') | ForEach-Object { $_.Substring(1) }) -join "`n"
foreach ($testScript in @('../click-test.ps1','package-roundtrip.ps1','real-installs.ps1')) {
  $tokens = $null; $parseErrors = $null
  [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $testScript), [ref]$tokens, [ref]$parseErrors) | Out-Null
  if ($parseErrors) { throw ($parseErrors.Message -join '; ') }
}
foreach ($source in @($coreSource, $hostSource)) {
  $tokens = $null; $parseErrors = $null
  $ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
  if ($parseErrors) { throw ($parseErrors.Message -join '; ') }
  foreach ($node in $ast.EndBlock.Statements) {
    if ($node -is [Management.Automation.Language.FunctionDefinitionAst]) {
      . ([scriptblock]::Create($node.Extent.Text))
    }
    if ($node -is [Management.Automation.Language.AssignmentStatementAst] -and
        $node.Left.Extent.Text -match '^\$(script:(Install|Detect|Uninstall)PrinterScriptSrc|EpmCheckScript|EpmWorkflow|AzureEpmNames)$') {
      . ([scriptblock]::Create($node.Extent.Text))
    }
  }
}
function Assert($Condition, [string]$Message) {
  if (-not $Condition) { throw $Message }
  Write-Host "PASS $Message"
}
function Assert-Throws([scriptblock]$Body, [string]$Message) {
  $thrown = $false
  try { & $Body } catch { $thrown = $true }
  Assert $thrown $Message
}
# Windows PowerShell reads a .ps1 without a BOM as ANSI, where UTF-8 bytes such as 0x93 become quote characters.
$ansiRisk = @(Get-ChildItem -Path (Join-Path $PSScriptRoot '..'), $PSScriptRoot -Filter '*.ps1' -File | Where-Object {
  $bytes = [IO.File]::ReadAllBytes($_.FullName)
  -not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) -and @($bytes | Where-Object { $_ -gt 0x7F }).Count
} | ForEach-Object { $_.Name })
Assert (-not $ansiRisk.Count) "Scripts with non-ASCII characters carry a UTF-8 BOM: $($ansiRisk -join ', ')"
# Startup cost and safety, read from the source because a window cannot open here.
$hostAst = [Management.Automation.Language.Parser]::ParseInput($hostSource, [ref]$null, [ref]$null)
$coreAst = [Management.Automation.Language.Parser]::ParseInput($coreSource, [ref]$null, [ref]$null)
$topLevel = { param($n) while ($n) { if ($n -is [Management.Automation.Language.FunctionDefinitionAst]) { return $false }; $n = $n.Parent }; $true }
$compiles = @(foreach ($tree in $hostAst, $coreAst) {
  $tree.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-Type' -and $n.Extent.Text -match '-(TypeDefinition|MemberDefinition)' -and (& $topLevel $n) }, $true)
})
Assert (-not $compiles.Count) 'Nothing on the main startup path compiles C#'
$nativeSource = [regex]::Match($hostSource, '(?ms)^\$__nativeSource = @''\r?\n(.*?)\r?\n^''@').Groups[1].Value
Add-Type -TypeDefinition $nativeSource
Assert (('Native.Win32' -as [type]) -and ('WinCredManager' -as [type]) -and ('AppUpdater.Win32Drag' -as [type])) 'The one compile provides every native type'
Assert ($hostSource -match "(?s)'recovery-import-result' @\{ ok = \`$true \}.{0,200}?'licence-data'") 'Restoring a recovery bundle refreshes the licence on the page'
Assert ($hostSource -notmatch 'generated\.ps1') 'The engine runs from memory, not from a file in the temp folder'
Assert ([regex]::Matches($hostSource, "(?s)'-NoProfile(',\s*')? ?-Sta").Count -eq 2) 'Both elevation relaunches skip the PowerShell profile'
Assert ($hostSource -notmatch '(?m)^[^|\r\n]*Join-Path \$PSHOME') 'The elevation relaunch does not depend on which PowerShell opened the script'
$enginePath = Join-Path ([IO.Path]::GetTempPath()) 'AppUpdater.ps1'
$inMemory = [Management.Automation.Language.Parser]::ParseInput('param([switch]$LoadFunctionsOnly) function Get-Probe { $PSCommandPath }; if ($LoadFunctionsOnly) { return }; throw', $enginePath, [ref]$null, [ref]$null).GetScriptBlock()
. $inMemory -LoadFunctionsOnly
Assert ((Get-Probe) -eq $enginePath) 'An engine loaded from memory keeps its functions and the path of its file'
$wv2Dir = Join-Path ([IO.Path]::GetTempPath()) "appupdater-wv2-$([guid]::NewGuid())"
[void](New-Item -ItemType Directory -Path $wv2Dir)
$wv2File = Join-Path $wv2Dir 'Core.dll'
[IO.File]::WriteAllText($wv2File, 'known')
& {
  $__wv2Hashes = @((Get-FileHash -LiteralPath $wv2File -Algorithm SHA256).Hash)
  function Get-AuthenticodeSignature { [pscustomobject]@{ Status = $script:wv2Status; SignerCertificate = [pscustomobject]@{ Subject = $script:wv2Subject } } }
  $script:wv2Status = 'NotSigned'; $script:wv2Subject = ''
  Assert (Test-WebView2Binary $wv2File) 'A WebView2 file with a known hash is accepted'
  [IO.File]::WriteAllText($wv2File, 'replaced')
  Assert (-not (Test-WebView2Binary $wv2File)) 'A replaced WebView2 file is refused'
  $script:wv2Status = 'Valid'; $script:wv2Subject = 'CN=Example, O=Example Ltd, C=GB'
  Assert (-not (Test-WebView2Binary $wv2File)) 'A WebView2 file signed by another company is refused'
  $script:wv2Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond'
  Assert (Test-WebView2Binary $wv2File) 'Another WebView2 build signed by Microsoft is accepted'
}
Remove-Item -LiteralPath $wv2Dir -Recurse -Force
$realInstalls = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'real-installs.ps1'), [ref]$null, [ref]$null)
$accepted = @($realInstalls.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Scenario' } | ForEach-Object { $_.Attributes } |
  Where-Object { $_.TypeName.Name -eq 'ValidateSet' } | ForEach-Object { $_.PositionalArguments.Value })
$listed = @((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'apps.json') -Raw | ConvertFrom-Json) | ForEach-Object { $_.scenario } | Where-Object { $_ } | Sort-Object -Unique)
Assert (-not @($listed | Where-Object { $_ -notin $accepted }).Count) "Every CI scenario in tests/apps.json is one real-installs.ps1 accepts: $($listed -join ', ')"
function Write-AppLog { param($Message, $Level) }
$epmJson = { param($Text) $Text | ConvertFrom-Json }
$epmApp = ConvertTo-EpmApp (& $epmJson '{"id":"pt","name":"PowerToys","winget":"Microsoft.PowerToys","source":{"type":"github","repo":"microsoft/PowerToys","asset":"x64\\.exe$"}}')
Assert ($epmApp.source.repo -eq 'microsoft/PowerToys' -and $epmApp.source.asset -eq 'x64\.exe$') 'A watched GitHub app keeps its repo and file pattern'
Assert ((ConvertTo-EpmApp (& $epmJson '{"id":"7zip","name":"7-Zip","source":{"type":"page","url":"https://www.7-zip.org/download.html","versionRegex":"7-Zip (\\d+)","download":"https://www.7-zip.org/a/7z{nodots}-x64.exe"}}')).source.download -like '*{nodots}*') 'A web page source keeps its download template'
foreach ($bad in @(
    '{"id":"x","name":"X","source":{"type":"redirect","url":"http://example.com/x.exe"}}',
    '{"id":"../x","name":"X","source":{"type":"github","repo":"a/b"}}',
    '{"id":"x","name":"X","source":{"type":"github","repo":"a/b/../c"}}',
    '{"id":"x","name":"X","source":{"type":"github","repo":"a/b","asset":"(("}}',
    '{"id":"x","name":"X","source":{"type":"page","url":"https://a.example/","download":"https://a.example/{version}.exe"}}',
    '{"id":"x","name":"X","winget":"no spaces","source":{"type":"github","repo":"a/b"}}')) {
  Assert-Throws { ConvertTo-EpmApp (& $epmJson $bad) } "A malformed watched app is refused: $bad"
}
& {
  # The engine defines Find-ARPEntry from text it also writes into generated scripts.
  . ([scriptblock]::Create([regex]::Match($coreSource, "(?ms)^\`$global:ArpMatchFnText = @'\r?\n(.*?)\r?\n^'@").Groups[1].Value))
  $sample = Join-Path ([IO.Path]::GetTempPath()) "Sample Tool $([guid]::NewGuid().ToString('N')).exe"
  [IO.File]::WriteAllText($sample, 'MZ Nullsoft.NSIS')
  $clean = [powershell]::Create()
  try {
    [void]$clean.AddScript((Get-BuildFunctionSource -Roots @('Invoke-InstallerInspector')) + "`nfunction Write-AppLog { }`nInvoke-InstallerInspector -InstallerPath '$sample'")
    $read = @($clean.Invoke())[-1]
    $missing = @($clean.Streams.Error | Where-Object { $_.Exception -is [Management.Automation.CommandNotFoundException] })
    Assert ($read.InstallerType -eq 'NSIS' -and $read.AppID -and $read.SilentArgs -and -not $missing.Count) 'An installer is read in a runspace that holds only the collected functions'
  } finally { $clean.Dispose(); Remove-Item -LiteralPath $sample }
}
$wingetJob = (Get-Item Function:\Start-WingetLookupJob).ScriptBlock.Ast
$wingetList = @($wingetJob.Find({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] }, $true).Condition.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object Value)
$wingetMissing = @(foreach ($name in $wingetList) {
  $fn = Get-Item "Function:\$name" -ErrorAction SilentlyContinue; if (-not $fn) { continue }
  $fn.ScriptBlock.Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } |
    Where-Object { $_ -and $_ -notin $wingetList -and $_ -ne 'Write-AppLog' -and @(Get-Item "Function:\$_" -ErrorAction SilentlyContinue | Where-Object { -not $_.ModuleName }).Count }
}) | Sort-Object -Unique
Assert (-not $wingetMissing.Count) "The winget lookup job loads every function its functions call: missing $($wingetMissing -join ', ')"
Assert ($EpmWorkflow -match 'id-token: write' -and $EpmCheckScript -match 'Get-AuthenticodeSignature') 'The release-check job is embedded'
& {
  # Cloudflare actions against a recorded fake API.
  $cf = [Collections.Generic.List[object]]::new(); $log = [Collections.Generic.List[string]]::new()
  $script:cfReply = @{}
  function Invoke-CF { param($Method, $Path, $Body, $ContentType, $RawBody) $cf.Add([pscustomobject]@{ Method = $Method; Path = $Path; Body = $Body })
    $key = "$Method $($Path -replace '\?.*$', '')"; if ($script:cfReply[$key] -is [scriptblock]) { & $script:cfReply[$key] } else { $script:cfReply[$key] } }
  function Write-Step { param($n, $m) $log.Add("step $m") }
  function Write-OK { param($m) $log.Add("ok $m") }
  function Write-Warn { param($m) $log.Add("warn $m") }
  function Write-Info { param($m) $log.Add("info $m") }
  function Write-AppLog { }
  function Save-PersistedConfig { param($Config, $Path) $script:savedConfig = $Config.Clone(); $script:savedPath = $Path; $true }
  $ConfigFile = 'C:\AppUpdater\.appupdater-config'
  $KVNamespace = 'APP_MANIFEST'; $WorkerName = 'app-updater'; $WorkerSource = 'export default {}'; $XmlFile = Join-Path ([IO.Path]::GetTempPath()) 'missing-appVersions.xml'
  $active = @{ result = @{ status = 'active' } }
  $cfg = @{ AccountID = 'acc1'; WorkerURL = 'https://app-updater.x.workers.dev'; ManifestToken = '' }

  Assert ((ConvertTo-WorkerCustomDomain 'https://status.example.com/') -eq 'status.example.com') 'A custom domain keeps its leading letters when https:// is stripped'
  foreach ($bad in @('Updates.example.com', 'nodot', 'a_b.example.com', 'x.example.com/evil', '-x.example.com', '')) {
    Assert-Throws { ConvertTo-WorkerCustomDomain $bad } "An invalid custom domain is refused: '$bad'"
  }

  $script:cfReply = @{ 'GET /user/tokens/verify' = $active; 'GET /zones' = @{ result = @(@{ id = 'z1' }) } }
  Set-WorkerCustomDomainCore -Config $cfg -Domain 'updates.example.com'
  $put = $cf | Where-Object Method -eq 'PUT' | Select-Object -First 1
  Assert ($put.Path -eq '/accounts/acc1/workers/domains' -and $put.Body.hostname -eq 'updates.example.com' -and $put.Body.zone_id -eq 'z1' -and $put.Body.service -eq 'app-updater') 'A custom domain is routed to the worker in its zone'
  Assert (($cf | Where-Object Path -like '/zones*').Path -eq '/zones?name=example.com') 'The zone is looked up by the root domain'
  $script:cfReply['GET /zones'] = @{ result = @() }
  Assert-Throws { Set-WorkerCustomDomainCore -Config $cfg -Domain 'updates.example.com' } 'A domain outside the Cloudflare account is reported'
  $script:cfReply['GET /user/tokens/verify'] = @{ result = @{ status = 'disabled' } }
  Assert-Throws { Set-WorkerCustomDomainCore -Config $cfg -Domain 'updates.example.com' } 'An inactive Cloudflare token stops the action'

  $cf.Clear(); $log.Clear()
  $script:cfReply = @{ 'GET /user/tokens/verify' = $active; 'GET /accounts/acc1/storage/kv/namespaces' = @{ result = @() } }
  Assert-Throws { Invoke-WorkerRedeployCore -Config $cfg } 'Re-deploy stops when the KV namespace is gone'
  Assert (-not ($cf | Where-Object Method -eq 'PUT')) 'Re-deploy uploads nothing without its KV namespace'
  $script:cfReply['GET /accounts/acc1/storage/kv/namespaces'] = @{ result = @(@{ title = 'OTHER'; id = 'k0' }, @{ title = 'APP_MANIFEST'; id = 'k1' }) }
  $cf.Clear(); $log.Clear()
  Invoke-WorkerRedeployCore -Config $cfg
  Assert (($cf | Where-Object Method -eq 'PUT').Path -join ',' -eq '/accounts/acc1/workers/scripts/app-updater,/accounts/acc1/storage/kv/namespaces/k1/values/evtsec') 'Re-deploy uploads the script and rotates the event secret in the right namespace'
  Assert ($log -match 'skipping manifest push') 'Re-deploy without a manifest token says the manifest was not pushed'

  $cf.Clear()
  $script:cfReply = @{}
  $newToken = New-WorkerAuthTokenCore -Config $cfg
  $secret = $cf | Where-Object Method -eq 'PUT'
  Assert ($newToken -match '^[0-9a-f]{64}$' -and $secret.Body.text -eq $newToken -and $secret.Body.name -eq 'AUTH_TOKEN' -and $secret.Path -eq '/accounts/acc1/workers/scripts/app-updater/secrets') 'Token rotation sets the new token as the worker secret'
  Assert-Throws { New-WorkerAuthTokenCore -Config @{ AccountID = '' } } 'Token rotation needs a saved account'

  $cf.Clear(); $log.Clear()
  $script:cfReply = @{ 'GET /user/tokens/verify' = $active; 'GET /accounts/acc1/storage/kv/namespaces' = @{ result = @(@{ title = 'APP_MANIFEST'; id = 'k1' }) }
    'DELETE /accounts/acc1/storage/kv/namespaces/k1' = { throw 'kv busy' } }
  Assert (-not (Remove-CloudflareWorkerCore -Config $cfg)) 'A failed KV delete is reported as incomplete'
  Assert ($cf | Where-Object { $_.Method -eq 'DELETE' -and $_.Path -eq '/accounts/acc1/workers/scripts/app-updater' }) 'The worker script is deleted even when the KV delete fails'
  $script:cfReply.Remove('DELETE /accounts/acc1/storage/kv/namespaces/k1')
  Assert (Remove-CloudflareWorkerCore -Config $cfg) 'A full delete is reported as complete'

  $rest = [Collections.Generic.List[string]]::new()
  function Invoke-RestMethod { param($Uri, $Method, $Headers, $Body, $ErrorAction) $rest.Add("$Method $Uri") }
  $CF_API = 'https://api.cloudflare.com/client/v4'; $global:ApiToken = 'tok'
  Reset-WorkerStatusPasswordCore -Config $cfg
  Assert ($rest -join '|' -eq 'DELETE https://api.cloudflare.com/client/v4/accounts/acc1/storage/kv/namespaces/k1/values/auth_password|PUT https://api.cloudflare.com/client/v4/accounts/acc1/storage/kv/namespaces/k1/values/auth_session_secret') 'Password reset clears the password and signs out every session'
  $global:ApiToken = $null

  $c2 = @{ WorkerURL = 'https://app-updater.x.workers.dev'; WorkerDevURL = '' }
  Assert-Throws { Set-WorkerUrl -Config $c2 -Url 'http://plain.example.com' } 'A plain http worker address is refused'
  Assert ((Set-WorkerUrl -Config $c2 -Url 'updates.example.com/') -eq 'https://updates.example.com' -and $c2.WorkerDevURL -eq 'https://app-updater.x.workers.dev') 'A new worker address keeps the workers.dev address as fallback'
  $ManifestTokenFile = Join-Path ([IO.Path]::GetTempPath()) 'no-such-token-file'
  $c3 = @{ WorkerURL = 'https://a.example.com'; WorkerDevURL = 'https://b.example.com'; AccountID = 'acc1'; ManifestToken = 'secret' }
  Clear-WorkerConnection -Config $c3
  Assert (-not ($c3.WorkerURL + $c3.WorkerDevURL + $c3.AccountID + $c3.ManifestToken) -and $c3.OfflineMode -and $script:savedConfig.OfflineMode) 'Disconnecting clears and saves the worker settings'
  Assert ($script:savedPath -eq $ConfigFile) 'Worker settings are saved to the config file by name'
}
& {
  # EPM rules policy in the settings-catalog shape Graph returns.
  $p = 'device_vendor_msft_policy_privilegemanagement_elevationrules_{elevationrulename}'
  $simple = { param($k, $v) @{ settingDefinitionId = "${p}_$k"; simpleSettingValue = @{ value = $v } } }
  $choice = { param($k, $v, $kids) @{ settingDefinitionId = "${p}_$k"; choiceSettingValue = @{ value = "${p}_$v"; children = @($kids) } } }
  $settings = @(@{ settingInstance = @{ settingDefinitionId = $p; groupSettingCollectionValue = @(
      @{ children = @((& $simple 'name' '7-Zip 26.06'), (& $simple 'filename' '7z2606-x64.exe'), (& $simple 'filehash' '9b697f65ecc2'),
                      (& $choice 'ruletype' 'self' @(@{ settingDefinitionId = "${p}_ruletype_validation"; choiceSettingCollectionValue = @(@{ value = "${p}_ruletype_validation_1"; children = @() }) })),
                      (& $choice 'appliesto' 'allusers' @())) },
      @{ children = @((& $simple 'name' 'PowerToys'), (& $simple 'filename' 'PowerToysSetup.exe'), (& $choice 'ruletype' 'automatic' @()),
                      (& $simple 'certificatefileupload' 'MIIB...'), (& $simple 'newfield' 'x')) }) } },
    @{ settingInstance = @{ settingDefinitionId = 'device_vendor_msft_policy_privilegemanagement_elevationclientsettings'; simpleSettingValue = @{ value = 'on' } } })
  $rules = @(ConvertFrom-EpmRuleSettings $settings)
  Assert ($rules.Count -eq 2) 'Each elevation rule in a policy is read'
  Assert ($rules[0].name -eq '7-Zip 26.06' -and $rules[0].fileName -eq '7z2606-x64.exe' -and $rules[0].hash -eq '9B697F65ECC2' -and $rules[0].ruleType -eq 'self' -and -not $rules[0].certificate) 'A hash rule keeps its name, file, upper-case hash and type'
  Assert ($rules[1].ruleType -eq 'automatic' -and $rules[1].certificate -and $rules[1].other.newfield -eq 'x') 'A certificate rule is marked and unknown fields are kept'

  $calls = [Collections.Generic.List[string]]::new()
  function Invoke-GraphGet { param($Token, $Path) $calls.Add($Path)
    if ($Path -match '^/deviceManagement/configurationPolicies\?') { return @(
      @{ id = '11111111-1111-1111-1111-111111111111'; name = 'EPM · 7-Zip'; templateReference = @{ templateId = 'cff02aad-51b1-498d-83ad-81161a393f56_1' } },
      @{ id = '22222222-2222-2222-2222-222222222222'; name = 'EPM settings'; templateReference = @{ templateId = 'e7dcaba4-959b-46ed-88f0-16ba39b14fd8_1' } }) }
    if ($Path -like '*/assignments') { return @(@{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = '33333333-3333-3333-3333-333333333333' } },
                                                  @{ target = @{ '@odata.type' = '#microsoft.graph.exclusionGroupAssignmentTarget'; groupId = '33333333-3333-3333-3333-333333333333' } }) }
    if ($Path -like '/groups/*') { return @{ displayName = 'IT-Devs' } }
    if ($Path -like '*/settings') { return $settings }
  }
  $epmRead = Get-IntuneEpmPolicies -Token 't'; $pols = @($epmRead.policies)
  Assert ($epmRead.settingsPolicies -eq 1) 'Elevation settings policies are counted so setup can say whether EPM is on'
  Assert ($pols.Count -eq 1 -and $pols[0].name -eq 'EPM · 7-Zip' -and @($pols[0].rules).Count -eq 2) 'Only elevation rules policies are listed, with their rules'
  Assert ($pols[0].assignments[0].name -eq 'IT-Devs' -and -not $pols[0].assignments[0].exclude -and $pols[0].assignments[1].exclude) 'Policy assignments show group names and exclusions'
  Assert (@($calls | Where-Object { $_ -like '/groups/*' }).Count -eq 1) 'Each group name is looked up once'
  Assert (-not ($calls | Where-Object { $_ -like '*22222222*' })) 'Elevation settings policies are not read'
  Assert ((Get-JwtClaims ('x.' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"upn":"admin@contoso.com"}')).TrimEnd('=').Replace('+', '-').Replace('/', '_') + '.y')).upn -eq 'admin@contoso.com') 'The signed-in account is read from the token'
}
& {
  # Writing EPM rules, against a fake Graph.
  $hash = 'AB' * 32
  $first = New-EpmRuleValue -Name '7-Zip 26.07' -FileName '7z2607-x64.exe' -Hash $hash.ToLower() -Description 'Signed by Igor Pavlov.' -First
  $json = ConvertTo-Json -Depth 30 -Compress -InputObject @{ groupSettingCollectionValue = @($first) }
  Assert ($json -match '"groupSettingCollectionValue":\[\{' -and $json -match 'e4436e2c-1584-4fba-8e38-78737cbbbfdf' -and $json -match '"children":\[\]') 'A first rule serialises as a list with Intune''s template references'
  $later = New-EpmRuleValue -Name 'x' -FileName 'x.exe' -Hash $hash -RuleType automatic
  Assert ((ConvertTo-Json -Depth 30 -Compress -InputObject $later) -notmatch 'TemplateId') 'Later rules carry no template references'
  $prefix = 'device_vendor_msft_policy_privilegemanagement_elevationrules_{elevationrulename}'
  $roundTrip = @(ConvertFrom-EpmRuleSettings @(@{ settingInstance = (ConvertFrom-Json (ConvertTo-Json -Depth 30 -InputObject @{ settingDefinitionId = $prefix; groupSettingCollectionValue = @($first, $later) })) }))
  Assert ($roundTrip.Count -eq 2 -and $roundTrip[0].name -eq '7-Zip 26.07' -and $roundTrip[0].fileName -eq '7z2607-x64.exe' -and $roundTrip[0].hash -eq $hash -and $roundTrip[0].ruleType -eq 'self' -and $roundTrip[1].ruleType -eq 'automatic') 'A written rule reads back with the same name, file, hash and type'

  $existing = @(1..4 | ForEach-Object { New-EpmRuleValue -Name "7-Zip 26.0$_" -FileName "7z260$_.exe" -Hash $hash -First:($_ -eq 1) })
  $policyJson = ConvertTo-Json -Depth 30 -InputObject ([ordered]@{ id = '11111111-1111-1111-1111-111111111111'; name = 'Dev Tools EPM'; description = 'd'; platforms = 'windows10'; technologies = 'endpointPrivilegeManagement'
    roleScopeTagIds = @('0'); templateReference = @{ templateId = 'cff02aad-51b1-498d-83ad-81161a393f56_1' }; settings = @(@{ id = '0'; settingInstance = @{ settingDefinitionId = $prefix; groupSettingCollectionValue = $existing } }) })
  $writes = [Collections.Generic.List[object]]::new()
  function Invoke-GraphGet { param($Token, $Path) ConvertFrom-Json $policyJson }
  function Invoke-GraphWrite { param($Token, $Method, $Path, $Body) $writes.Add([pscustomobject]@{ Method = $Method; Path = $Path; Body = ConvertFrom-Json (ConvertTo-Json -Depth 30 -Compress -InputObject $Body) }); if ($Method -eq 'Post' -and $Path -notlike '*/assign') { @{ id = '22222222-2222-2222-2222-222222222222' } } }
  Set-IntuneEpmPolicyRules -Token 't' -PolicyId '11111111-1111-1111-1111-111111111111' -Rule $later -RemoveNames @('7-Zip 26.01', '7-Zip 26.02')
  $put = $writes[0]; $names = @($put.Body.settings[0].settingInstance.groupSettingCollectionValue | ForEach-Object { Get-EpmRuleName $_ })
  Assert ($put.Method -eq 'Put' -and $put.Path -eq '/deviceManagement/configurationPolicies/11111111-1111-1111-1111-111111111111') 'Adding a rule replaces the policy it belongs to'
  Assert (($names -join ',') -eq '7-Zip 26.03,7-Zip 26.04,x') 'The new rule is added after the kept ones and the removed ones are gone'
  Assert ($put.Body.name -eq 'Dev Tools EPM' -and $put.Body.templateReference.templateId -like 'cff02aad*' -and @($put.Body.roleScopeTagIds)[0] -eq '0' -and -not $put.Body.PSObject.Properties['id']) 'The policy keeps its name, template and scope tags'
  $existing = @(1..100 | ForEach-Object { New-EpmRuleValue -Name "r$_" -FileName 'r.exe' -Hash $hash })
  $policyJson = ConvertTo-Json -Depth 30 -InputObject ([ordered]@{ name = 'Full'; settings = @(@{ settingInstance = @{ settingDefinitionId = $prefix; groupSettingCollectionValue = $existing } }) })
  Assert-Throws { Set-IntuneEpmPolicyRules -Token 't' -PolicyId '11111111-1111-1111-1111-111111111111' -Rule $later } 'A policy at 100 rules is not written past the limit'

  $writes.Clear()
  $newId = New-IntuneEpmPolicy -Token 't' -Name 'EPM · 7-Zip' -Rule $first -Target '33333333-3333-3333-3333-333333333333'
  Assert ($newId -eq '22222222-2222-2222-2222-222222222222' -and $writes[0].Body.technologies -eq 'endpointPrivilegeManagement' -and @($writes[0].Body.settings[0].settingInstance.groupSettingCollectionValue).Count -eq 1) 'A new policy is created with the one rule'
  Assert ($writes[1].Path -eq '/deviceManagement/configurationPolicies/22222222-2222-2222-2222-222222222222/assign' -and $writes[1].Body.assignments[0].target.groupId -eq '33333333-3333-3333-3333-333333333333') 'A new policy is assigned to the chosen group'
  $writes.Clear(); [void](New-IntuneEpmPolicy -Token 't' -Name 'n' -Rule $first -Target 'allUsers')
  Assert ($writes[1].Body.assignments[0].target.'@odata.type' -eq '#microsoft.graph.allLicensedUsersAssignmentTarget') 'A new policy can be assigned to all users'

  $readBack = ConvertTo-Json -Depth 30 -InputObject @(@{ settingInstance = @{ settingDefinitionId = $prefix; groupSettingCollectionValue = @($first) } })
  function Invoke-GraphGet { param($Token, $Path) ConvertFrom-Json $readBack }
  Assert ((Confirm-IntuneEpmRule -Token 't' -PolicyId 'p' -Name '7-Zip 26.07' -FileName '7z2607-x64.exe' -Hash $hash -RuleType 'self') -eq 1) 'Read-back confirms a rule written exactly'
  Assert-Throws { Confirm-IntuneEpmRule -Token 't' -PolicyId 'p' -Name '7-Zip 26.07' -FileName '7z2607-x64.exe' -Hash ('CD' * 32) -RuleType 'self' } 'Read-back fails when the hash differs'
  Assert-Throws { Confirm-IntuneEpmRule -Token 't' -PolicyId 'p' -Name 'Missing 1.0' -FileName 'a.exe' -Hash $hash -RuleType 'self' } 'Read-back fails when the rule is missing'
  Assert-Throws { Confirm-IntuneEpmRule -Token 't' -PolicyId 'p' -Name '7-Zip 26.07' -FileName '7z2607-x64.exe' -Hash $hash -RuleType 'self' -RemoveNames @('7-Zip 26.07') } 'Read-back fails when a removed rule is still there'
}
& {
  # Azure agent, against a fake Azure Resource Manager and Graph.
  $runbook = New-EpmAzureRunbook
  $rbErrors = $null; [void][Management.Automation.Language.Parser]::ParseInput($runbook, [ref]$null, [ref]$rbErrors)
  Assert (-not $rbErrors) "The Azure runbook parses: $($rbErrors.Message -join '; ')"
  Assert ($runbook -match 'function Test-EpmRelease' -and $runbook -match 'function Resolve-Latest' -and $runbook -match 'function Set-IntuneEpmPolicyRules' -and $runbook -match "Get-AutomationVariable -Name 'EpmStorageAccount'") 'The runbook carries the shared checks and the Intune rule functions'
  Assert ($EpmCheckScript -match 'Test-EpmRelease \$item\.app') 'The GitHub check uses the same release check as Azure'

  $arm = [Collections.Generic.List[object]]::new()
  function Start-Sleep { }
  function Write-Step { } ; function Write-OK { } ; function Write-Info { }
  function Invoke-Arm { param($Token, $Path, $Api, $Method = 'GET', $Body, $ContentType)
    $arm.Add([pscustomobject]@{ Method = $Method; Path = $Path; Api = $Api; Body = $Body; ContentType = $ContentType })
    if ($Path -like '*/storageAccounts' -and $Method -eq 'GET') { return @{ value = @() } }
    if ($Path -like '*/storageAccounts/*' -and $Method -eq 'GET') { return @{ id = 'sa'; properties = @{ provisioningState = 'Succeeded' } } }
    if ($Path -like '*/automationAccounts/appupdater-epm' -and $Method -eq 'Put') { return @{ identity = @{ principalId = '55555555-5555-5555-5555-555555555555' } } }
    if ($Path -like '*/jobSchedules' -and $Method -eq 'GET') { return @{ value = @() } }
    if ($Path -like '*/ListServiceSas') { return @{ serviceSasToken = 'sv=2023&sig=abc' } }
    if ($Path -like '*/roleAssignments/*' -and -not $script:roleTried) { $script:roleTried = $true; throw 'Azure refused: Principal 5555 does not exist in the directory' }
  }
  $agent = New-EpmAzureAgent -Token 't' -SubscriptionId '11111111-2222-3333-4444-555555555555' -Location 'uksouth' -Runbook 'Write-Output hi'
  $puts = @($arm | Where-Object Method -eq 'Put' | ForEach-Object { ($_.Path -split '/')[-2..-1] -join '/' })
  Assert ($agent.sas -eq 'sv=2023&sig=abc' -and $agent.principalId -eq '55555555-5555-5555-5555-555555555555' -and $agent.storageAccount -match '^auepm[a-z0-9]{10}$') 'Setup returns the identity, storage account and container key'
  Assert ((@($arm | Where-Object { $_.Path -like '*/providers/Microsoft.Automation/register' -or $_.Path -like '*/providers/Microsoft.Storage/register' }).Count -eq 2) -and $arm[0].Method -eq 'Post') 'Setup registers the Automation and Storage services first'
  Assert (($puts -join ',') -match 'resourceGroups/appupdater-epm.*containers/epm.*automationAccounts/appupdater-epm.*variables/EpmStorageAccount.*runbooks/epm-check.*draft/content.*schedules/every-6-hours.*jobSchedules') 'Setup creates the group, storage, account, runbook and schedule in order'
  $rb = $arm | Where-Object { $_.Path -like '*/runbooks/epm-check' -and $_.Method -eq 'Put' }
  Assert ($rb.Body.properties.runbookType -eq 'PowerShell72' -and ($arm | Where-Object { $_.Path -like '*/draft/content' }).ContentType -eq 'text/powershell') 'The runbook is PowerShell 7.2 and its text is uploaded as PowerShell'
  $sa = $arm | Where-Object { $_.Path -match '/storageAccounts/auepm[a-z0-9]+$' -and $_.Method -eq 'Put' }
  Assert ($sa.Body.properties.allowBlobPublicAccess -eq $false -and $sa.Body.sku.name -eq 'Standard_LRS') 'Storage is private and the cheapest kind'
  $roles = @($arm | Where-Object { $_.Path -like '*/roleAssignments/*' })
  Assert ($roles.Count -eq 2 -and $roles[1].Body.properties.roleDefinitionId -like '*/ba92f5b4-2d11-453d-a403-e96b0029c9fe' -and $roles[1].Body.properties.principalId -eq $agent.principalId) 'The storage role is retried until the new identity is known'
  $sasCall = $arm | Where-Object { $_.Path -like '*/ListServiceSas' }
  Assert ($sasCall.Body.signedResource -eq 'c' -and $sasCall.Body.signedPermission -eq 'rwl' -and $sasCall.Body.canonicalizedResource -eq "/blob/$($agent.storageAccount)/epm") 'AppUpdater''s key reaches only the epm container'

  $gw = [Collections.Generic.List[object]]::new()
  function Invoke-GraphGet { param($Token, $Path) @{ id = 'graph-sp'; appRoles = @(@{ value = 'DeviceManagementConfiguration.Read.All'; id = 'r-read' }, @{ value = 'DeviceManagementConfiguration.ReadWrite.All'; id = 'r-write' }) } }
  function Invoke-GraphWrite { param($Token, $Method, $Path, $Body) $gw.Add([pscustomobject]@{ Path = $Path; Body = $Body }) }
  Grant-EpmAgentIntune -GraphToken 'g' -PrincipalId '55555555-5555-5555-5555-555555555555'
  Assert ($gw[0].Path -eq '/servicePrincipals/55555555-5555-5555-5555-555555555555/appRoleAssignments' -and $gw[0].Body.appRoleId -eq 'r-write' -and $gw[0].Body.resourceId -eq 'graph-sp') 'The identity gets only the Intune configuration write permission'

  function Invoke-EpmAzureBlob { param($Account, $Sas, $Name, $Value, [switch]$Write)
    switch ($Name) { 'apps.json' { @{ apps = @(@{ id = '7zip'; name = '7-Zip' }); known = @{} } } 'results.json' { @{ '7zip' = @{ status = 'ok'; version = '26.07' } } } 'runs.json' { , @(@{ at = '2026-11-22T12:17:00Z'; items = @() }) } } }
  $st = Get-EpmAzureState -Agent @{ storageAccount = 'auepmabc'; resourceGroup = 'appupdater-epm'; subscriptionId = 's' } -Sas 'x'
  Assert ($st.cfg.runner -eq 'azure' -and @($st.apps).Count -eq 1 -and $st.results.'7zip'.version -eq '26.07' -and $st.last.at -eq '2026-11-22T12:17:00Z' -and @($st.runs).Count -eq 1) 'Azure results read back in the same shape as the worker''s, with runs'
}
Assert-Throws { Invoke-EpmAzureBlob -Account 'Bad Name' -Sas 'x' -Name 'apps.json' } 'A storage account name outside Azure''s rules is refused'
Assert-Throws { Invoke-EpmAzureBlob -Account 'auepmabc' -Sas 'x' -Name '../secret.json' } 'Only the agent''s own JSON files can be read'
& {
  # The runbook's main loop, with the vendor, storage and Intune faked.
  $main = $runbookMain = (New-EpmAzureRunbook)
  $main = $main.Substring($main.IndexOf("`$ErrorActionPreference = 'Stop'"))
  $cmpAst = [Management.Automation.Language.Parser]::ParseInput($runbookMain, [ref]$null, [ref]$null).Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Compare-Version' }, $true)
  . ([scriptblock]::Create($cmpAst.Extent.Text))
  $env:IDENTITY_ENDPOINT = 'http://identity.local/token'; $env:IDENTITY_HEADER = 'h'
  $puts = @{}; $changes = [Collections.Generic.List[object]]::new()
  function Get-AutomationVariable { param($Name) 'auepmtest' }
  function Invoke-RestMethod { param($Uri, $Method = 'GET', $Headers, $ContentType, $Body)
    if ($Uri -like 'http://identity.local/*') { return @{ access_token = 'mi-token' } }
    $name = ($Uri -split '/')[-1]
    if ($Method -eq 'Put') { $puts[$name] = ConvertFrom-Json $Body; return }
    switch ($name) {
      'apps.json' { return ConvertFrom-Json '{"apps":[{"id":"7zip","name":"7-Zip","publisher":"Igor Pavlov"},{"id":"pt","name":"PowerToys"},{"id":"npp","name":"Notepad++","publisher":"Notepad++"}],"known":{"7zip":"26.06","pt":"0.102.3101"}}' }
      default { $e = [Net.WebException]::new('not found'); throw [Management.Automation.RuntimeException]::new('404', $e) }
    }
  }
  function Resolve-Latest($App) { @{ '7zip' = @{ version = '26.07'; file = '7z2607-x64.exe'; url = 'https://x/7z.exe' }; 'pt' = @{ version = '0.102.3101'; file = 'p.exe'; url = 'https://x/p.exe' }; 'npp' = @{ version = '8.7'; file = 'npp.exe'; url = 'https://x/n.exe' } }[$App.id] }
  function Test-EpmRelease($App, $Latest, $TempDir) {
    if ($App.id -eq 'npp') { return [ordered]@{ id = 'npp'; name = $App.name; version = '8.7'; status = 'blocked'; reason = "Signed by 'Unknown Ltd', not the approved publisher 'Notepad++'." } }
    [ordered]@{ id = $App.id; name = $App.name; version = $Latest.version; file = $Latest.file; sha256 = ('AB' * 32); signer = 'Igor Pavlov'; status = 'ok' } }
  function Get-IntuneEpmPolicies { param($Token) @{ policies = @(@{ id = '11111111-1111-1111-1111-111111111111'; name = 'Dev Tools EPM'; rules = @(@{ name = '7-Zip 26.06'; fileName = '7z2606-x64.exe'; hash = 'CD' * 32 }) }) } }
  function Set-IntuneEpmPolicyRules { param($Token, $PolicyId, $Rule, $RemoveNames) $changes.Add($PolicyId) }
  function Confirm-IntuneEpmRule { param($Token, $PolicyId, $Name, $FileName, $Hash, $RuleType) 1 }
  # The runbook's helper functions return 404s as defaults by status code; this fake signals 404 by message.
  $main = $main.Replace("if ([int]`$_.Exception.Response.StatusCode -eq 404)", "if (`$_.Exception.Message -eq '404' -or [int]`$_.Exception.Response.StatusCode -eq 404)")
  . ([scriptblock]::Create($main)) | Out-Null
  $items = @($puts['runs.json'])[0].items
  Assert ($changes.Count -eq 1 -and $changes[0] -eq '11111111-1111-1111-1111-111111111111') 'A new verified version is added to the policy that holds the app''s rules'
  Assert ($puts['results.json'].'7zip'.intune.status -eq 'added' -and $puts['results.json'].'7zip'.intune.policy -eq 'Dev Tools EPM') 'The result says where the rule went'
  Assert ((@($items | Where-Object id -eq 'pt')[0].status) -eq 'unchanged' -and (@($items | Where-Object id -eq 'pt')[0].note) -like '*download skipped*') 'An unchanged version is skipped without downloading'
  Assert ((@($items | Where-Object id -eq 'npp')[0].status) -eq 'blocked' -and -not $puts['results.json'].npp.intune) 'A blocked version never reaches Intune'
  Assert ($puts['apps.json'].known.'7zip' -eq '26.07' -and -not $puts['apps.json'].known.npp) 'Only verified versions are remembered as known'
}
function Invoke-TestWorker([string]$FunctionName, [hashtable]$Variables, [string]$Setup = '') {
  $definition = Get-Item "Function:\$FunctionName"
  $call = $definition.ScriptBlock.Ast.Find({ param($node)
    $node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Member.Value -eq 'AddScript'
  }, $true)
  $body = $call.Arguments[0].ScriptBlock.Extent.Text
  $runspace = [runspacefactory]::CreateRunspace()
  $powershell = [powershell]::Create()
  try {
    $runspace.Open()
    foreach ($key in $Variables.Keys) { $runspace.SessionStateProxy.SetVariable($key, $Variables[$key]) }
    $powershell.Runspace = $runspace
    [void]$powershell.AddScript($Setup + "`n" + $body.Substring(1, $body.Length - 2))
    $handle = $powershell.BeginInvoke()
    if (-not $handle.AsyncWaitHandle.WaitOne(30000)) { $powershell.Stop(); throw "$FunctionName timed out" }
    $powershell.EndInvoke($handle) | Out-Null
    if ($powershell.Streams.Error.Count -gt 0) { throw ($powershell.Streams.Error -join '; ') }
  } finally { $powershell.Dispose(); $runspace.Dispose() }
}
$root = Join-Path ([IO.Path]::GetTempPath()) ('appupdater-tests-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($root) | Out-Null
try {
  $DeployStatusFile = Join-Path $root 'deploy-status.json'
  $DeployHistoryFile = Join-Path $root 'deploy-history.json'
  $DeployHistoryMaxEvents = 500
  $AppMemoryFile = Join-Path $root 'app-memory.json'
  $AppMemoryMaxBuilds = 20
  $AppMemorySettingKeys = @('AppID','DisplayName','RegistryName','SilentArgs','Mode','SimplePkgTarget','PSADTVersion','ProfileName','ProcessesToKill','AllowDefer','BundleFolder','PerUser','DownloadURL','PreInstallHookPath','PostInstallHookPath','PostUninstallHookPath','RemoveOlderVersions')
  Set-DeployStatus -AppID 'Example' -AppName "O'Brien & Sons" -Target 'intunewin' -OutputDir 'example'
  Set-DeployStatus -AppID 'Example' -MarkDeployed
  $store = Get-DeployStatusStore
  Assert ($store.Example -is [hashtable] -and $store.Example.deployedAt) 'Deployment status survives save/reload/update'
  Assert (@(Get-DeployHistory).Count -eq 2) 'History appends after reload'
  $savedStatusWriter = (Get-Item Function:\Save-DeployStatusStore).ScriptBlock
  function Save-DeployStatusStore { param($Store) throw 'Simulated write failure' }
  Assert-Throws { Set-DeployStatus -AppID Example -MarkDeployed } 'Status write failure reaches the caller'
  Assert (@(Get-DeployHistory).Count -eq 2) 'Failed status writes do not create successful history entries'
  Set-Item Function:\Save-DeployStatusStore -Value $savedStatusWriter
  Assert (Test-Path "$DeployStatusFile.bak") 'Atomic writes retain previous state'
  [IO.File]::WriteAllText($DeployStatusFile, '{broken')
  Assert-Throws { Set-DeployStatus -AppID Example -MarkDeployed } 'Corrupt state blocks writes instead of erasing records'
  Assert ([IO.File]::ReadAllText($DeployStatusFile) -eq '{broken') 'Corrupt input remains available for recovery'
  Write-AtomicText -Path $DeployHistoryFile -Text '[]'
  Assert (@(Get-DeployHistory).Count -eq 0) 'Empty history remains an array'

  $file = Join-Path $root 'locked.json'
  Write-AtomicText -Path $file -Text '{"v":1}'
  $stream = [IO.File]::Open($file, 'Open', 'Read', 'None')
  try {
    if ($env:OS -eq 'Windows_NT') {
      Assert-Throws { Write-AtomicText -Path $file -Text '{"v":2}' } 'Locked state replacement fails safely'
    }
  } finally { $stream.Dispose() }
  Assert (@(Get-ChildItem $root -Filter '.write-*' -Force).Count -eq 0) 'Temporary state writes are cleaned up'

  $OutputBase = Join-Path $root 'output'
  $TempBase = Join-Path $root 'temp'
  $XmlFile = Join-Path $root 'appVersions.xml'
  $IntuneWinUtilPath = Join-Path $root 'fake-packager.exe'
  $IntuneWinUtilURL = 'https://invalid.example.test/never-used'
  $installer = Join-Path $root 'sample.exe'
  [IO.File]::WriteAllText($installer, 'Nullsoft fixture')
  [IO.File]::WriteAllText($IntuneWinUtilPath, 'fixture')
  $global:ArpMatchFnText = [regex]::Match($coreSource, "(?ms)^\`$global:ArpMatchFnText = @'\r?\n(.*?)^'@").Groups[1].Value
  $global:_DpapiPrefix = 'DPAPI:'; $global:_CredMgrSentinel = 'CREDMGR'
  $PSADTCacheDir = Join-Path $root 'toolkit'
  $config = @{ OfflineMode = $true; WorkerURL = ''; ManifestToken = ''; OrgName = "O'Brien" }
  $form = @{ AppID = 'Example'; DisplayName = "O'Brien & Sons"; PackageKind = 'App'; Mode = 'simple'; SimplePkgTarget = 'intunewin'; PSADTVersion = 'v3'; InstallerPath = $installer; RegistryName = "O'Brien & Sons" }
  function Test-DownloadAuthenticode { param($FilePath, $ExpectedPublisher) }
  if ($env:OS -ne 'Windows_NT') {
    function Unblock-File { [CmdletBinding()]param([Parameter(ValueFromPipeline)]$InputObject) process {} }
  }
  function New-FakeProcess([int]$Code) {
    $process = [pscustomobject]@{ ExitCode = $Code; HasExited = $true }
    $process | Add-Member ScriptMethod WaitForExit { param($Timeout) return $true }
    $process | Add-Member ScriptMethod Refresh {}
    $process | Add-Member ScriptMethod Dispose {}
    return $process
  }
  function Start-Process {
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru, $WindowStyle)
    $destination = [regex]::Match($ArgumentList, '-o "([^"]+)"').Groups[1].Value
    $setup = [regex]::Match($ArgumentList, '-s "([^"]+)"').Groups[1].Value
    [IO.File]::WriteAllText((Join-Path $destination ([IO.Path]::GetFileNameWithoutExtension($setup) + '.intunewin')), 'fixture artifact')
    return New-FakeProcess 0
  }
  function Show-WpfMsg { param($Title, $Message, $Type, [switch]$Confirm, $Detail, $YesLabel, $NoLabel)
    if ($Type -eq 'error') { throw "$Title $Message" }
    if ($Confirm) { return $true }
  }
  function Write-Host { param($Object, $ForegroundColor, [switch]$NoNewline) Microsoft.PowerShell.Utility\Write-Host $Object }
  $result = Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{}
  Assert (Test-Path (Join-Path $result.OutputDir 'install.ps1')) 'Simple mode uses the simple generator'
  Assert (Test-Path (Join-Path $result.OutputDir 'detect.ps1')) 'Simple packages include detection'
  Assert ((Get-Content (Join-Path $result.OutputDir 'detect.ps1') -Raw) -match 'function Find-ARPEntry') 'Generated detection includes the shared registry matcher'
  $installText = Get-Content (Join-Path $result.OutputDir 'install.ps1') -Raw
  Assert ($installText -match '/S') 'Detected installer arguments reach generated install script'
  Assert ($installText.Contains('$proc.WaitForExit()') -and $installText -notmatch 'Wait = \$true') 'Install waits for the installer, not for programs it launches'
  Assert ($result.OutputDir -notmatch '\.building-') 'Only completed outputs are published'
  & {
    $IntuneWinUtilPath = Join-Path $root 'downloaded-packager.exe'
    $packagerArgs = "-c `"$($result.OutputDir)`" -s `"install.ps1`" -o `"$root`" -q"
    $script:downloads = 0; $script:failures = 2
    function Start-Sleep { param($Seconds) }
    function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec)
      $script:downloads++
      if ($script:downloads -le $script:failures) { throw '(503) Server Unavailable.' }
      [IO.File]::WriteAllText($OutFile, 'fixture')
    }
    Invoke-VerifiedPackager -Arguments $packagerArgs | Out-Null
    Assert ($script:downloads -eq 3 -and (Test-Path -LiteralPath $IntuneWinUtilPath)) 'The packaging tool download survives two failed attempts'
    Remove-Item -LiteralPath $IntuneWinUtilPath
    $script:downloads = 0; $script:failures = 99
    Assert-Throws { Invoke-VerifiedPackager -Arguments $packagerArgs } 'A packaging tool that cannot be downloaded stops the build'
    Assert ($script:downloads -eq 3 -and -not @(Get-ChildItem $root -Filter 'downloaded-packager*').Count) 'The download gives up after three attempts and leaves nothing behind'
  }
  $ManifestPath = $XmlFile
  Write-AtomicText -Path $DeployStatusFile -Text '{}'
  Set-DeployStatus -AppID Example -AppName 'Simple Example' -Target intunewin -OutputDir $result.OutputDir
  Assert (@((Get-FleetPayload -Config $config).apps | Where-Object id -eq Example).Count -eq 1) 'Simple builds appear in Fleet without a runtime manifest'
  $form.Mode = 'runtime'
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{} } 'Runtime without an installer URL is rejected'
  $form.DownloadURL = 'https://vendor.example.test/example.exe'
  $form.Version = '1.2.3'
  $runtime = Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{}
  Assert (Test-Path (Join-Path $runtime.OutputDir 'Deploy-Example.ps1')) 'Runtime build creates a deploy script'
  Assert (Test-Path $XmlFile) 'Runtime manifest is published after packaging'
  Assert (@(Get-ChildItem $OutputBase -Directory -Filter '.building-*' -Force).Count -eq 0) 'Successful builds remove their staging copies'
  $script:packagedErrors = @(); $script:packagedUninstall = ''; $script:packagedFiles = @{}
  function Start-Process {
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru, $WindowStyle)
    $destination = [regex]::Match($ArgumentList, '-o "([^"]+)"').Groups[1].Value
    $setup = [regex]::Match($ArgumentList, '-s "([^"]+)"').Groups[1].Value
    $content = [regex]::Match($ArgumentList, '-c "([^"]+)"').Groups[1].Value
    foreach ($packaged in @(Get-ChildItem -LiteralPath $content -Filter '*.ps1' -File)) {
      $text = [IO.File]::ReadAllText($packaged.FullName)
      $syntax = Test-PSSyntaxErrors -Code $text
      if ($syntax) { $script:packagedErrors += "$($packaged.Name): $syntax" }
      if ($packaged.Name -eq 'uninstall.ps1') { $script:packagedUninstall = $text }
      if ($packaged.Name -eq 'install.ps1') { $script:packagedInstall = $text }
      if ($script:packagedFiles) { $script:packagedFiles[$packaged.Name] = $text }
    }
    [IO.File]::WriteAllText((Join-Path $destination ([IO.Path]::GetFileNameWithoutExtension($setup) + '.intunewin')), 'fixture artifact')
    return New-FakeProcess 0
  }
  $awkward = $form.Clone()
  $awkward.DisplayName = 'Cash $1 "Pro" O''Brien'
  $awkward.RegistryName = 'Cash $1 "Pro" O''Brien'
  $awkward.ExpectedPublisher = "O'Brien M$([char]0xFC)ller {u+0041} Ltd"
  $awkward.LaunchExe = 'C:\Program Files\O''Brien $(x) "q"\app.exe'
  $awkward.InstallerSHA256 = 'ab' * 32
  $online = @{ OfflineMode = $false; WorkerURL = 'https://worker.invalid'; ManifestToken = ''; OrgName = 'Test' }
  $onlineBuild = Invoke-HeadlessPackageBuild -Config $online -FormData $awkward -Profile @{}
  $deployText = Get-Content (Join-Path $onlineBuild.OutputDir 'Deploy-Example.ps1') -Raw
  Assert ($deployText -match '(?m)^\|\$ExpectedPublisher = ' -and $deployText -notmatch '[A-Za-z0-9+/]{400}') 'The deploy script carries the endpoint script as readable text'
  $agentText = [regex]::Match($deployText, '(?s)\$combinedContent = @''\r?\n.*?(?=\r?\n\$combinedContent \| Out-File)').Value
  Assert ($agentText -and $agentText -notmatch '[^\x00-\x7F]') 'The embedded endpoint script is ASCII, so an upload cannot damage it'
  $agent = & ([scriptblock]::Create("$agentText`n`$combinedContent"))
  Assert ($script:packagedErrors.Count -eq 0) "Packaged scripts parse with quotes and dollar signs in form values: $($script:packagedErrors -join '; ')"
  Assert ($agent.Contains("`$ExpectedPublisher = 'O''Brien M$([char]0xFC)ller {u+0041} Ltd'") -and $agent.Contains('O''Brien `$(x) `"q`"\app.exe')) 'Form values are escaped in the endpoint script'
  Assert ($agent -match 'ToUnixTimeSeconds' -and $agent -notmatch '\[double\]::Parse') 'Endpoint telemetry timestamps are UTC'
  $versionRead = $agent.IndexOf('$xmlVersion = ([string]$appEntry.Version)')
  Assert ($versionRead -ge 0 -and $versionRead -lt $agent.IndexOf('-not (ConvertTo-LooseVersion $xmlVersion)')) 'Manifest version is read before it is validated'
  Assert ($agent.Contains("-eq 'NotSigned' -and -not `$ExpectedPublisher")) 'Unsigned installers never satisfy a pinned publisher'
  Assert ($agent.Contains('D0-CF-11-E0-A1-B1-1A-E1') -and $agent.Contains("'msiexec.exe'")) 'MSI downloads run through msiexec'
  Assert ($agent.Contains("ResponseUri.Scheme -ne 'https'") -and $agent.Contains('$bytesRead -ne $totalLen')) 'Downloads reject downgrades and truncation'
  Assert ($agent.Contains('$usRest = $matches[2].Trim()') -and $agent.Contains('"$usRest $usSilent".Trim()')) 'Agent removal keeps the uninstall string arguments'
  Assert ($agent.Contains('the agent stays to retry the removal')) 'Agent removal only removes itself once the app is gone'
  Assert (@(@($script:InstallPrinterScriptSrc, $script:DetectPrinterScriptSrc, $script:UninstallPrinterScriptSrc) -notmatch 'PSScriptRoot').Count -eq 3) 'Printer scripts find their folder without $PSScriptRoot, which is empty in Windows PowerShell parameter defaults'
  $rootInfo = Get-InstallerFolderInfo -InstallerPath ([IO.Path]::Combine([IO.Path]::GetPathRoot($root), 'setup.exe'))
  Assert ($rootInfo.IsRoot -and $rootInfo.Files -eq 0) 'A drive-root installer is refused without walking the drive'
  [xml]$awkwardManifest = [IO.File]::ReadAllText($XmlFile)
  $awkwardEntry = @($awkwardManifest.AppManifest.App | Where-Object ID -eq Example)
  Assert ($awkwardEntry.Count -eq 1 -and $awkwardEntry[0].DisplayName -ceq $awkward.DisplayName) 'Manifest replacement keeps dollar signs literal'
  Assert ($awkwardEntry[0].SHA256 -eq $awkward.InstallerSHA256) 'Manifest carries the pinned installer hash'
  $awkward.Mode = 'simple'
  Invoke-HeadlessPackageBuild -Config $config -FormData $awkward -Profile @{} | Out-Null
  Assert ($script:packagedErrors.Count -eq 0 -and $script:packagedUninstall.Contains("`$silent = '/S'")) "Simple uninstall uses the installer's own silent switch: $($script:packagedErrors -join '; ')"
  Assert ($script:packagedUninstall.Contains('QuietUninstallString')) 'Simple uninstall prefers the vendor silent command'
  Assert ($script:packagedUninstall.Contains('while ((Find-ARPEntry -Target') -and $script:packagedUninstall.Contains('-lt $deadline')) 'Uninstall waits for uninstallers that finish in the background'
  Assert ($script:packagedUninstall.Contains("-match 'Nullsoft') { `$silent = '/S' }")) 'Simple uninstall checks the uninstaller engine, not only the installer type'
  Assert ($script:packagedInstall.Contains('while (-not (Find-ARPEntry -Target') -and $script:packagedInstall.Contains('function Find-ARPEntry')) 'Simple install waits for launcher-style setups to register the app'
  Invoke-Expression $global:ArpMatchFnText
  Assert ($null -eq (Find-ARPEntry -Target '---')) 'An empty registry name matches nothing'
  function Get-ItemProperty { @([pscustomobject]@{ DisplayName = '+++'; UninstallString = 'x' }, [pscustomobject]@{ DisplayName = "$([char]0x5FAE)$([char]0x4FE1)"; UninstallString = 'y' }) }
  Assert ((Find-ARPEntry -Target "$([char]0x5FAE)$([char]0x4FE1)").UninstallString -eq 'y') 'Registry names in non-Latin scripts match'
  Assert ($null -eq (Find-ARPEntry -Target 'Other App')) 'An entry whose name has no letters or digits matches nothing'
  Remove-Item Function:\Get-ItemProperty
  Assert ((Test-MinimumVersion '8.6.9' '8.6.9.0') -and (Test-MinimumVersion '1, 0, 0, 3' '1.0.0.2') -and -not (Test-MinimumVersion '1.9.9' '2.0') -and (Test-MinimumVersion 'latest' '2.0')) 'Minimum versions pad missing parts and let unreadable versions through'
  $versioned = $awkward.Clone(); $versioned.RegistryName = 'Versioned App'; $versioned.DetectVersion = ' 2.0 '
  $versionedDetect = Get-Content (Join-Path (Invoke-HeadlessPackageBuild -Config $config -FormData $versioned -Profile @{}).OutputDir 'detect.ps1') -Raw
  $runDetect = [scriptblock]::Create(($versionedDetect -replace '\bexit (\d)', 'return $1'))
  function Get-ItemProperty { [pscustomobject]@{ DisplayName = 'Versioned App'; DisplayVersion = $script:installedVersion; UninstallString = 'x' } }
  $script:installedVersion = '1.9.4'; $older = (& $runDetect)[-1]
  $script:installedVersion = '2.0.0.0'; $current = (& $runDetect)[-1]
  Remove-Item Function:\Get-ItemProperty
  Assert ($older -eq 1 -and $current -eq 0) "Detection with a minimum version treats older copies as not installed (older $older, current $current)"
  $preHook = Join-Path $root 'pre.ps1'; $postUninstall = Join-Path $root 'post-uninstall.ps1'
  Set-Content -LiteralPath $preHook -Value 'Write-Host pre'; Set-Content -LiteralPath $postUninstall -Value 'Write-Host post'
  $scripted = $versioned.Clone(); $scripted.DetectVersion = '2.0'; $scripted.RemoveOlderVersions = $true; $scripted.SimplePkgTarget = 'intunewin'
  $scripted.PreInstallHookPath = $preHook; $scripted.PostUninstallHookPath = $postUninstall
  $script:packagedErrors = @(); $script:packagedFiles = @{}
  Invoke-HeadlessPackageBuild -Config $config -FormData $scripted -Profile @{} | Out-Null
  Assert ($script:packagedErrors.Count -eq 0 -and @('PreInstall.ps1', 'PostUninstall.ps1', 'uninstall-app.ps1', 'remove-older.ps1', 'uninstall.ps1' | Where-Object { $script:packagedFiles.ContainsKey($_) }).Count -eq 5 -and
          $script:packagedFiles['uninstall.ps1'].Contains("'PostUninstall.ps1'") -and $script:packagedFiles['install.ps1'].Contains("'remove-older.ps1', 'PreInstall.ps1'")) "Packages carry the pre-install, post-uninstall and remove-older scripts: $($script:packagedErrors -join '; ')"
  $removeOlder = [scriptblock]::Create(($script:packagedFiles['remove-older.ps1'] -replace '\bexit ', 'return '))
  $script:removed = @()
  & {
    function Start-Process { param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru, $WindowStyle) $script:removed += "$FilePath $ArgumentList"; New-FakeProcess 0 }
    function Get-ItemProperty { @(
      [pscustomobject]@{ PSChildName = '{11111111-1111-1111-1111-111111111111}'; DisplayName = 'Versioned App 1.5.3 (x64)'; DisplayVersion = '1.5.3'; UninstallString = 'MsiExec.exe /X{11111111-1111-1111-1111-111111111111}' }
      [pscustomobject]@{ PSChildName = 'new'; DisplayName = 'Versioned App 2.0.1 (x64)'; DisplayVersion = '2.0.1'; QuietUninstallString = 'new.exe /S' }
      [pscustomobject]@{ PSChildName = 'helper'; DisplayName = 'Versioned App Helper'; DisplayVersion = '1.0'; QuietUninstallString = 'helper.exe /S' }
      [pscustomobject]@{ PSChildName = 'quiet'; DisplayName = 'Versioned App 1.2'; DisplayVersion = '1.2'; QuietUninstallString = 'old.exe /S' }
      [pscustomobject]@{ PSChildName = 'loud'; DisplayName = 'Versioned App 1.1'; DisplayVersion = '1.1'; UninstallString = 'old11.exe' }) }
    & $removeOlder | Out-Null
  }
  Assert (($script:removed -join '|') -eq 'msiexec.exe /x {11111111-1111-1111-1111-111111111111} /qn /norestart|cmd.exe /c old.exe /S') "Remove older versions removes only older copies of the same app, silently: $($script:removed -join '|')"
  $scripted.DetectVersion = ''
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $scripted -Profile @{} } 'Removing older versions without a minimum version is refused'
  $versioned.DetectVersion = 'latest'
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $versioned -Profile @{} } 'A minimum version that is not a number is refused'
  $configPath = Join-Path $root 'config.json'
  Write-AtomicText -Path $configPath -Text '{"OrgName":"First"}'
  Write-AtomicText -Path $configPath -Text '{"OrgName":"Second"}'
  [IO.File]::WriteAllText($configPath, '{broken')
  Assert ((Read-PersistedConfig -Path $configPath).OrgName -eq 'First') 'Damaged config falls back to its backup'
  Assert ($null -eq (Read-PersistedConfig -Path (Join-Path $root 'absent.json'))) 'Missing config stays a first run'
  [IO.File]::Delete("$XmlFile.bak")
  $form.Mode = 'simple'
  $manifestBefore = [IO.File]::ReadAllText($XmlFile)
  $result = Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{}
  Assert ([IO.File]::ReadAllText($XmlFile) -ceq $manifestBefore -and -not (Test-Path "$XmlFile.bak")) 'Simple builds leave the runtime manifest untouched'

  [IO.Directory]::CreateDirectory((Join-Path $PSADTCacheDir 'AppDeployToolkit')) | Out-Null
  [IO.Directory]::CreateDirectory((Join-Path $PSADTCacheDir 'PSAppDeployToolkit')) | Out-Null
  [IO.File]::WriteAllText((Join-Path $PSADTCacheDir 'AppDeployToolkit/AppDeployToolkitMain.ps1'), '# toolkit fixture')
  [IO.File]::WriteAllText((Join-Path $PSADTCacheDir 'PSAppDeployToolkit/PSAppDeployToolkit.psd1'), "@{ ModuleVersion = '4.1.8' }")
  function Get-PSADTToolkit { return $PSADTCacheDir }
  $form.SimplePkgTarget = 'psadt'; $form.PSADTVersion = 'both'
  $both = Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{}
  Assert ($both.OutputDirs.Count -eq 2) 'PSADT both produces two completed variants'
  foreach ($path in $both.OutputDirs) {
    Assert (Test-Path (Join-Path $path 'Deploy-Application.ps1')) "PSADT deployment script exists: $([IO.Path]::GetFileName($path))"
  }
  $form.Mode = 'runtime'
  $bothRuntime = Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{}
  Assert ($bothRuntime.OutputDirs.Count -eq 2) 'Runtime PSADT both produces two completed variants'
  $form.Mode = 'simple'
  $form.SimplePkgTarget = 'intunewin'

  $closing = $form.Clone()
  $closing.SimplePkgTarget = 'psadt'; $closing.PSADTVersion = 'both'; $closing.AllowDefer = $false
  $closing.ProcessesToKill = "notepad.exe, o'app;explorer,NOTEPAD,svchost.exe"
  foreach ($mode in @('simple', 'runtime')) {
    $closing.Mode = $mode
    $script:packagedErrors = @()
    $closingBuild = Invoke-HeadlessPackageBuild -Config $config -FormData $closing -Profile @{}
    $v3 = Get-Content (@($closingBuild.OutputDirs) -match 'PSADT-v3' | ForEach-Object { Join-Path $_ 'Deploy-Application.ps1' }) -Raw
    $v4 = Get-Content (@($closingBuild.OutputDirs) -match 'PSADT-v4' | ForEach-Object { Join-Path $_ 'Deploy-Application.ps1' }) -Raw
    Assert (-not $v4.Contains('''-File'',"`"')) "PSADT v4 $mode packages pass script paths without extra quotes"
    Assert ($v4.Contains("-CloseProcesses @('notepad', 'o''app')") -and $v3.Contains("-CloseApps 'notepad,o''app'")) "PSADT $mode packages pass each process to close separately"
    Assert ($v3 -notmatch 'explorer|svchost' -and $v4 -notmatch 'explorer|svchost') "PSADT $mode packages never close shell or system processes"
    Assert ($v3 -notmatch '-AllowDefer' -and $v4 -notmatch '-AllowDefer' -and $script:packagedErrors.Count -eq 0) "PSADT $mode packages honour Allow deferral being off"
  }
  $closing.AllowDefer = $true; $closing.Mode = 'simple'; $closing.PSADTVersion = 'v4'
  $deferred = Invoke-HeadlessPackageBuild -Config $config -FormData $closing -Profile @{}
  Assert ((Get-Content (Join-Path $deferred.OutputDir 'Deploy-Application.ps1') -Raw).Contains('-AllowDefer -DeferTimes 3')) 'PSADT packages allow deferral by default'

  Assert ((ConvertTo-LooseVersion '1.2.3-beta') -eq [version]'1.2.3' -and (ConvertTo-LooseVersion '2024.10 build 5') -eq [version]'2024.10' -and
          (ConvertTo-LooseVersion '1, 0, 0, 3') -eq [version]'1.0.0.3' -and (ConvertTo-LooseVersion '7') -eq [version]'7.0') 'Loose versions read the leading dotted number'
  Assert ($null -eq (ConvertTo-LooseVersion 'latest') -and $null -eq (ConvertTo-LooseVersion '99999999999.1')) 'Unparseable versions compare as unknown'
  Assert ($runtime -and (Get-Content (Join-Path $runtime.OutputDir 'Deploy-Example.ps1') -Raw) -notmatch '\[version\]\(`?\$fv') 'Runtime agent no longer casts raw file versions'
  foreach ($case in @(@('Advanced Installer', 'AdvancedInstaller', '/exenoui'), @('InstallAware', 'InstallAware', '/s'), @('SquirrelSetup', 'Squirrel', '--silent'))) {
    $marked = Join-Path $root "marked-$($case[1]).exe"
    [IO.File]::WriteAllText($marked, "MZ fixture $($case[0]) fixture")
    $type = Get-InstallerType -Path $marked
    Assert ($type -eq $case[1] -and (Get-SilentArgs -Type $type).StartsWith($case[2])) "$($case[1]) installers are recognised"
  }
  $deepInno = Join-Path $root 'deep-inno.exe'
  [IO.File]::WriteAllBytes($deepInno, [byte[]](@(0) * 700000) + [Text.Encoding]::ASCII.GetBytes('Inno Setup'))
  Assert ((Get-InstallerType -Path $deepInno) -eq 'InnoSetup') 'Inno markers about 700 KB into the file are found'
  $wideSquirrel = Join-Path $root 'wide-squirrel.exe'
  [IO.File]::WriteAllBytes($wideSquirrel, [Text.Encoding]::Unicode.GetBytes('MZ SquirrelInstall'))
  Assert ((Get-InstallerType -Path $wideSquirrel) -eq 'Squirrel') 'UTF-16 installer markers are found'
  $unknown = Join-Path $root 'mystery.exe'
  [IO.File]::WriteAllText($unknown, 'MZ fixture with no installer marker')
  Assert ((Get-InstallerType -Path $unknown) -eq 'Unknown' -and -not (Get-SilentArgs -Type 'Unknown')) 'Unknown installers get no guessed switch'
  $mystery = $form.Clone(); $mystery.InstallerPath = $unknown; $mystery.SilentArgs = ''
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $mystery -Profile @{} } 'Unknown installers need an explicit silent switch'
  $inspected = Invoke-InstallerInspector -InstallerPath $unknown
  Assert ($inspected.DisplayName -eq 'mystery' -and $inspected.RegistryName -eq 'mystery') 'Installers without version info are named after the file, not another installed app'

  $vendorDir = Join-Path $root "vendor O'Brien"
  [IO.Directory]::CreateDirectory((Join-Path $vendorDir 'cabs')) | Out-Null
  $vendorSetup = Join-Path $vendorDir "setup `$x'.exe"
  [IO.File]::WriteAllText($vendorSetup, 'InstallShield fixture')
  [IO.File]::WriteAllText((Join-Path $vendorDir 'setup.iss'), '[fixture]')
  [IO.File]::WriteAllText((Join-Path $vendorDir 'cabs/data1.cab'), 'fixture')
  $bundle = $form.Clone()
  $bundle.InstallerPath = $vendorSetup; $bundle.BundleFolder = $true; $bundle.SilentArgs = '/s /f1"{pkg}\setup.iss"'
  $script:packagedErrors = @()
  $bundled = Invoke-HeadlessPackageBuild -Config $config -FormData $bundle -Profile @{}
  $bundledInstall = Get-Content (Join-Path $bundled.OutputDir 'install.ps1') -Raw
  Assert ($script:packagedErrors.Count -eq 0) "Bundled-folder scripts parse with awkward file names: $($script:packagedErrors -join '; ')"
  Assert ($bundledInstall.Contains("'src\setup `$x''.exe'") -and $bundledInstall.Contains(".Replace('{pkg}'")) 'Bundled install keeps the vendor file name and expands {pkg}'
  $bundle.SimplePkgTarget = 'psadt'
  $bundledPsadt = Invoke-HeadlessPackageBuild -Config $config -FormData $bundle -Profile @{}
  Assert ($script:packagedErrors.Count -eq 0) "Bundled-folder PSADT scripts parse: $($script:packagedErrors -join '; ')"
  foreach ($path in $bundledPsadt.OutputDirs) {
    Assert ((Test-Path (Join-Path $path 'SupportFiles/src/cabs/data1.cab')) -and (Test-Path (Join-Path $path 'SupportFiles/src/setup.iss'))) "PSADT package carries the whole installer folder: $([IO.Path]::GetFileName($path))"
  }
  $bundle.SimplePkgTarget = 'intunewin'; $bundle.Mode = 'runtime'; $bundle.DownloadURL = 'https://vendor.example.test/setup.exe'
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $bundle -Profile @{} } 'Runtime packages refuse folder bundling'
  $bundle.BundleFolder = $false
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $bundle -Profile @{} } 'Runtime packages refuse {pkg} in the silent switch'
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  function New-ZipFixture([string]$Path, [hashtable]$Entries) {
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try { foreach ($name in $Entries.Keys) { $w = [IO.StreamWriter]::new($zip.CreateEntry($name).Open()); try { $w.Write($Entries[$name]) } finally { $w.Dispose() } } }
    finally { $zip.Dispose() }
  }
  $msix = Join-Path $root "Vendor O'App.msix"
  New-ZipFixture $msix @{ 'AppxManifest.xml' = "<Package xmlns='http://schemas.microsoft.com/appx/manifest/foundation/windows10'><Identity Name=""Vendor.OApp"" Version=""1.2.3.0"" Publisher=""CN=Vendor O'Brien, O=Vendor""/><Properties><DisplayName>ms-resource:AppName</DisplayName><PublisherDisplayName>Vendor</PublisherDisplayName></Properties></Package>" }
  $msixInfo = Invoke-InstallerInspector -InstallerPath $msix
  Assert ($msixInfo.InstallerType -eq 'MSIX' -and $msixInfo.PackageName -eq 'Vendor.OApp' -and $msixInfo.DisplayName -eq 'Vendor.OApp' -and $msixInfo.Version -eq '1.2.3.0') 'MSIX identity is read from its manifest'
  $msixForm = $form.Clone(); $msixForm.InstallerPath = $msix; $msixForm.SilentArgs = ''; $msixForm.RegistryName = $msixInfo.PackageName; $msixForm.Version = $msixInfo.Version
  $script:packagedErrors = @()
  $msixBuild = Invoke-HeadlessPackageBuild -Config $config -FormData $msixForm -Profile @{}
  $msixDetect = Get-Content (Join-Path $msixBuild.OutputDir 'detect.ps1') -Raw
  Assert ($script:packagedErrors.Count -eq 0 -and (Get-Content (Join-Path $msixBuild.OutputDir 'install.ps1') -Raw).Contains('Add-AppxProvisionedPackage') -and
          $msixDetect.Contains("-eq 'Vendor.OApp'") -and $msixDetect.Contains("'1.2.3.0'")) "MSIX packages provision for all users and detect by package name: $($script:packagedErrors -join '; ')"
  $msixBundle = Join-Path $root 'bundle.msixbundle'
  New-ZipFixture $msixBundle @{ 'AppxMetadata/AppxBundleManifest.xml' = "<Bundle xmlns='http://schemas.microsoft.com/appx/2013/bundle'><Identity Name=""Vendor.B"" Version=""2024.1015.1200.0"" Publisher=""CN=Vendor""/><Packages><Package Type=""resource"" Version=""9.9.9.9""/><Package Type=""application"" Version=""3.4.0.0""/></Packages></Bundle>" }
  Assert ((Read-AppxIdentity -Path $msixBundle).Version -eq '3.4.0.0') 'Bundles report the version of the application package inside them'
  $msixForm.SimplePkgTarget = 'psadt'
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $msixForm -Profile @{} } 'MSIX packages are .intunewin only'

  $portable = Join-Path $root 'portable.zip'
  New-ZipFixture $portable @{ 'Tool/tool.exe' = ('MZ' + ('x' * 4000)); 'Tool/uninstall.exe' = ('MZ' + ('x' * 9000)); 'Tool/readme.txt' = 'fixture' }
  $zipInfo = Invoke-InstallerInspector -InstallerPath $portable
  Assert ($zipInfo.InstallerType -eq 'Zip' -and $zipInfo.EntryExe -eq 'Tool\tool.exe' -and $zipInfo.DisplayName -eq 'tool') 'Portable zips name their main program, skipping helpers'
  $zipForm = $form.Clone(); $zipForm.InstallerPath = $portable; $zipForm.SilentArgs = ''; $zipForm.EntryExe = $zipInfo.EntryExe; $zipForm.Version = '2.0'
  $zipForm.DisplayName = 'Tool: "Pro"'; $zipForm.RegistryName = "Tool O'Pro"
  $script:packagedErrors = @(); $script:packagedUninstall = ''
  $zipBuild = Invoke-HeadlessPackageBuild -Config $config -FormData $zipForm -Profile @{}
  $zipInstall = Get-Content (Join-Path $zipBuild.OutputDir 'install.ps1') -Raw
  Assert ($script:packagedErrors.Count -eq 0 -and $zipInstall.Contains("'Tool\tool.exe'") -and $zipInstall.Contains("DisplayName = 'Tool O''Pro'") -and
          $zipInstall.Contains('Programs\Tool Pro.lnk') -and $script:packagedUninstall.Contains('AppUpdater-Example')) "Portable zips install, register and uninstall themselves: $($script:packagedErrors -join '; ')"
  Assert ((Get-Content (Join-Path $zipBuild.OutputDir 'detect.ps1') -Raw).Contains("`$minimum = '2.0'")) 'Portable zips require the version they register'
  $epm = @(Import-Csv -LiteralPath (Join-Path $zipBuild.OutputDir 'EPM-rules.csv'))
  Assert ($epm.Count -eq 1 -and $epm[0].Role -eq 'installer' -and $epm[0].SHA256 -eq (Get-FileHash -LiteralPath $portable -Algorithm SHA256).Hash -and $epm[0].SuggestedRule -eq 'File hash') 'Simple builds export the installer hash for EPM elevation rules'
  Assert ($zipBuild.OutputDir -like '*-Simple-2.0') 'Simple output folders carry the version, so the previous package is kept'
  $versionedExe = Join-Path $root 'Tool 2.4.1 (x64).exe'
  [IO.File]::WriteAllText($versionedExe, 'MZ fixture')
  Assert ((Invoke-InstallerInspector -InstallerPath $versionedExe).AppID -eq 'Tool') 'App IDs leave out versions and architectures'
  Save-AppMemoryBuild -FormData @{ AppID = 'Tool'; DisplayName = 'Tool'; RegistryName = 'Tool App'; SilentArgs = '/S'; Mode = 'simple'; SimplePkgTarget = 'psadt'
    Version = '2.4.1'; DetectVersion = '2.4.1'; Identity = @{ name = 'Tool 2.4.1'; publisher = 'Vendor Inc.'; installerVersion = '2.4.1'; wingetId = 'Vendor.Tool' } } -Installer @{ sha256 = 'AB' } -OutputDir 'out'
  $known = Find-KnownApp -Name 'Tool 2.5.0 (x64)' -Publisher 'Vendor'
  Assert ($known.appId -eq 'Tool' -and $known.settings.RegistryName -eq 'Tool App' -and $known.settings.SimplePkgTarget -eq 'psadt' -and
          $known.lastVersion -eq '2.4.1' -and $known.lastDetectVersion -eq $known.lastInstallerVersion) 'A newer installer of a packaged app brings back its settings'
  Assert ((Find-KnownApp -WingetId 'Vendor.Tool').appId -eq 'Tool' -and -not (Find-KnownApp -Name 'Other' -Publisher 'Vendor')) 'Known apps match by winget package or name, not by publisher alone'
  foreach ($n in 1..22) { Save-AppMemoryBuild -FormData @{ AppID = 'Tool'; Version = "2.$n"; Identity = @{} } }
  Assert (@((Get-AppMemory)['Tool'].builds).Count -eq 20 -and (Find-KnownApp -WingetId 'Vendor.Tool').lastVersion -eq '2.22') 'App memory keeps the last 20 builds and the identity keys'
  $signed = @{ version = '2.0'; signed = 'Valid'; signer = 'CN="Vendor, Inc.", O="Vendor, Inc.", C=US' }
  $codes = { param($f) @($f | ForEach-Object { "$($_.level):$($_.code)" }) -join ',' }
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.1' } -History @($signed) -Installer @{ sha256 = 'A'; status = 'NotSigned' })
  Assert ((& $codes $pf) -eq 'red:signature-missing') "An unsigned installer of a previously signed app is blocked: $(& $codes $pf)"
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.1' } -History @($signed) -Installer @{ sha256 = 'A'; status = 'Valid'; signer = 'CN=Someone Else, O=Other' })
  Assert ((& $codes $pf) -eq 'red:signer-changed') "A different signer is blocked: $(& $codes $pf)"
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.1' } -History @($signed) -Installer @{ sha256 = 'A'; status = 'Valid'; signer = 'CN="Vendor, Inc.", O="Vendor, Inc.", L=Renewed' })
  Assert ($pf.Count -eq 0) "A renewed certificate from the same signer passes: $(& $codes $pf)"
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.1' } -Installer @{ status = 'HashMismatch' })
  Assert ((& $codes $pf) -eq 'red:signature-broken') 'An installer changed after signing is blocked'
  $winget = @{ Id = 'Vendor.Tool'; Version = '2.1'; Match = 'name'; VersionMatch = $true; Latest = '2.3'; Files = @(@{ File = 'tool-2.1.exe'; Sha256 = 'GOOD' }) }
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.1'; InstallerPath = (Join-Path $root 'tool-2.1.exe'); Winget = $winget } -Installer @{ sha256 = 'BAD'; status = 'Valid'; signer = 'CN=V' })
  Assert ((& $codes $pf) -eq 'red:winget-hash,amber:newer-available') "A file whose hash differs from winget's listing for that version is blocked: $(& $codes $pf)"
  $realInstalls = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'real-installs.ps1'), [ref]$null, [ref]$null)
  . ([scriptblock]::Create($realInstalls.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-BlockingFindings' }, $true).Extent.Text))
  $zoom = @{ Id = 'Zoom.Zoom' }; $zoomSigned = @{ status = 'Valid'; signer = 'CN="Zoom Communications, Inc.", O="Zoom Communications, Inc."' }
  Assert (@(Get-BlockingFindings $pf $zoomSigned $zoom).Count -eq 0) 'Real installs accept a hash mismatch on a file its own vendor signed'
  Assert (@(Get-BlockingFindings $pf @{ status = 'Valid'; signer = 'CN=Someone Else' } $zoom).Count -eq 1) 'Real installs fail a hash mismatch signed by another publisher'
  Assert (@(Get-BlockingFindings $pf @{ status = 'NotSigned' } $zoom).Count -eq 1) 'Real installs fail a hash mismatch on an unsigned file'
  Assert (@(Get-BlockingFindings @(@{ level = 'red'; code = 'signer-changed' }) $zoomSigned $zoom).Count -eq 1) 'Real installs fail any other blocking finding'
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.1'; InstallerPath = (Join-Path $root 'renamed.exe'); Winget = $winget } -Installer @{ sha256 = 'BAD'; status = 'Valid'; signer = 'CN=V' })
  Assert ((& $codes $pf) -eq 'amber:newer-available') 'A differently named file is not compared with the listing'
  $pf = @(Get-PreflightFindings -FormData @{ Version = '2.0' } -History @(@{ version = '2.0'; deployOutcome = 'failed' }) -Installer @{ status = 'NotSigned' })
  Assert ((& $codes $pf) -eq 'amber:unsigned,amber:version-not-newer,amber:last-deploy-failed') "History findings warn without blocking: $(& $codes $pf)"
  $kevFile = Join-Path $root 'kev.json'
  Set-Content -LiteralPath $kevFile -Encoding UTF8 -Value (@{ vulnerabilities = @(
    @{ cveID = 'CVE-2025-0411'; vendorProject = '7-Zip'; product = '7-Zip'; dateAdded = '2025-02-06' }
    @{ cveID = 'CVE-2024-9680'; vendorProject = 'Mozilla'; product = 'Firefox'; dateAdded = '2024-10-15' }
    @{ cveID = 'CVE-2019-5786'; vendorProject = 'Google'; product = 'Chrome Blink'; dateAdded = '2021-11-03' }
    @{ cveID = 'CVE-2010-0840'; vendorProject = 'Oracle'; product = 'Java Runtime Environment (JRE)'; dateAdded = '2022-05-25' }) } | ConvertTo-Json -Depth 4)
  $kevFor = { param($n, $p) @(Get-KevMatches -Path $kevFile -Name $n -Publisher $p | ForEach-Object { $_.cveID }) -join ',' }
  Assert ((& $kevFor '7-Zip 24.08 (x64)' 'Igor Pavlov') -eq 'CVE-2025-0411' -and (& $kevFor 'Mozilla Firefox (x64 en-US)' 'Mozilla') -eq 'CVE-2024-9680' -and
          (& $kevFor 'Google Chrome' 'Google LLC') -eq 'CVE-2019-5786' -and (& $kevFor 'Eclipse Temurin JRE with Hotspot 17.0.13+11 (x64)' 'Eclipse Adoptium') -eq '' -and
          (& $kevFor 'Notepad++' 'Notepad++ Team') -eq '') 'CISA entries match by vendor and product, not by product alone'
  $pf = @(Get-PreflightFindings -FormData @{ Version = '24.08'; KevPath = $kevFile; Identity = @{ name = '7-Zip 24.08 (x64)'; publisher = 'Igor Pavlov' } } -Installer @{ status = 'Valid'; signer = 'CN=x' })
  Assert ((& $codes $pf) -eq 'amber:known-exploited' -and $pf[0].message -like '*CVE-2025-0411*24.08*') "Known-exploited vulnerabilities warn without blocking: $($pf.message)"
  $nvdApi = @{
    'cpes/2.0?keywordSearch=Notepad%2B%2B&resultsPerPage=200' = @{ products = @(@{ cpe = @{ cpeName = 'cpe:2.3:a:don_ho:notepad\+\+:8.6.9:*:*:*:*:*:*:*' } }, @{ cpe = @{ cpeName = 'cpe:2.3:a:don_ho:notepad\+\+:8.6.8:*:*:*:*:*:*:*' } }) }
    'cpes/2.0?cpeMatchString=cpe%3A2.3%3Aa%3Adon_ho%3Anotepad%5C%2B%5C%2B%3A8.6.9' = @{ products = @(@{ cpe = @{ cpeName = 'cpe:2.3:a:don_ho:notepad\+\+:8.6.9:*:*:*:*:*:*:*'; deprecated = $false } }) }
    'cpes/2.0?cpeMatchString=cpe%3A2.3%3Aa%3Adon_ho%3Anotepad%5C%2B%5C%2B%3A9.0' = @{ products = @() }
    'cves/2.0?cpeName=cpe%3A2.3%3Aa%3Adon_ho%3Anotepad%5C%2B%5C%2B%3A8.6.9%3A%2A%3A%2A%3A%2A%3A%2A%3A%2A%3A%2A%3A%2A' = @{ vulnerabilities = @(
      @{ cve = @{ id = 'CVE-2024-1'; metrics = @{ cvssMetricV31 = @(@{ cvssData = @{ baseScore = 5.5 } }) } } }, @{ cve = @{ id = 'CVE-2024-2'; metrics = @{ cvssMetricV31 = @(@{ cvssData = @{ baseScore = 7.8 } }) } } }) }
  }
  $nvdGet = { param($Url) $key = $Url.Substring('https://services.nvd.nist.gov/rest/json/'.Length) -replace '\*', '%2A'; if (-not $nvdApi.ContainsKey($key)) { throw "unexpected NVD request $key" }; $nvdApi[$key] }.GetNewClosure()
  $nvd = Get-NvdVulnerabilities -Name 'Notepad++ (64-bit x64)' -Publisher 'Notepad++ Team' -Version '8.6.9' -GetJson $nvdGet
  Assert ($nvd.Product -eq 'notepad\+\+' -and $nvd.Cves.Count -eq 2 -and $nvd.Cves[0].Id -eq 'CVE-2024-2') "NVD finds the CVEs for the exact version, highest score first: $($nvd.Product) $($nvd.Cves.Count)"
  Assert ((Get-NvdVulnerabilities -Name 'Notepad++' -Publisher '' -Version '9.0' -GetJson $nvdGet).Unknown) 'A version NVD does not list is reported as unknown, not as clean'
  $script:SessionStartedAt = (Get-Date).AddMinutes(5)
  Set-DeployStatus -AppID 'Tool' -AppName 'Tool' -Target 'intunewin' -OutputDir 'out'
  Save-AppMemoryBuild -FormData @{ AppID = 'Tool'; Version = '2.23'; Identity = @{} }
  Set-DeployStatus -AppID 'Tool' -MarkDeployed
  Assert (@((Get-FleetPayload -Config $config).feedbackDue | Where-Object id -eq 'Tool').Count -eq 1) 'Apps deployed before this launch are asked about'
  Set-DeployOutcome -AppID 'Tool' -Outcome 'failed'
  Assert (@((Get-FleetPayload -Config $config).feedbackDue | Where-Object id -eq 'Tool').Count -eq 0 -and (Find-KnownApp -WingetId 'Vendor.Tool') -and
          @((Get-AppMemory)['Tool'].builds)[-1].deployOutcome -eq 'failed') 'A deployment outcome is recorded once'
  $zipForm.EntryExe = ''
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $zipForm -Profile @{} } 'A zip without a program is refused'

  $folderInfo = Get-InstallerFolderInfo -InstallerPath $vendorSetup
  Assert ($folderInfo.Files -eq 3 -and -not $folderInfo.IsRoot -and -not $folderInfo.TooMany) 'Folder info counts every bundled file'

  $global:WingetSqliteSource = [regex]::Match($coreSource, "(?ms)^\`$global:WingetSqliteSource = @'\r?\n(.*?)^'@").Groups[1].Value
  if ($env:OS -ne 'Windows_NT') { $global:WingetSqliteSource = $global:WingetSqliteSource.Replace('"winsqlite3.dll"', '"libsqlite3.so.0"') }
  $wingetIndex = Join-Path $PSScriptRoot 'fixtures/winget-index.db'
  $wingetFile = Join-Path $root 'VendorAppSetup.exe'
  [IO.File]::WriteAllText($wingetFile, 'MZ vendor app fixture')
  $wingetSha = (Get-FileHash -LiteralPath $wingetFile -Algorithm SHA256).Hash
  $wingetManifests = @{
    'manifests/v/Vendor/App/1.0.0/aaaa' = @"
PackageIdentifier: Vendor.App
Description: A long description that
  folds onto a second line.
Copyright: "\xA9 Vendor \u00AE"
InstallerType: inno
Scope: machine
InstallerSwitches:
  Custom: /MERGETASKS=!runcode
Installers:
- Architecture: x86
  InstallerSha256: 0000
- Architecture: x64
  InstallerUrl: https://example.invalid/downloads/vendor%20app-1.0.0.exe
  InstallerSha256: $wingetSha
  AppsAndFeaturesEntries:
  - DisplayName: 'Vendor App ''One'''
Tags:
- one
- two
"@
    'manifests/v/Vendor/App/2.0.0/bbbb' = @"
InstallerType: exe
Installers:
- Architecture: x64
  Scope: user
  InstallerSwitches:
    Silent: --silent
  InstallerSha256: FFFF
"@
    'manifests/v/Vendor/App/Beta/3.0.0-beta/cccc' = "InstallerType: nullsoft`nInstallers:`n- Architecture: x64`n  InstallerSha256: EEEE"
    'manifests/o/Other/App/2.0.0/dddd' = "InstallerType: msi`nInstallers:`n- Architecture: x64`n  ProductCode: '{11111111-2222-3333-4444-555555555555}'`n  InstallerSha256: DDDD"
  }
  $fetch = { param($Path) $wingetManifests[$Path] }.GetNewClosure()
  $yaml = ConvertFrom-SimpleYaml $wingetManifests['manifests/v/Vendor/App/1.0.0/aaaa']
  Assert ($yaml.Description -eq 'A long description that folds onto a second line.' -and $yaml.Copyright -eq "$([char]0xA9) Vendor $([char]0xAE)") 'YAML reader folds scalars and decodes escapes'
  Assert ($yaml.Installers.Count -eq 2 -and $yaml.Installers[1].AppsAndFeaturesEntries[0].DisplayName -eq "Vendor App 'One'" -and ($yaml.Tags -join ',') -eq 'one,two') 'YAML reader handles lists of maps and scalars'
  $exact = Find-WingetInstaller -InstallerPath $wingetFile -Name 'Vendor App' -Publisher 'Vendor Inc.' -Version '1.0.0' -IndexPath $wingetIndex -GetManifest $fetch
  Assert ($exact.Id -eq 'Vendor.App' -and $exact.Version -eq '1.0.0' -and $exact.Match -eq 'hash' -and $exact.InstallerType -eq 'inno' -and $exact.Scope -eq 'machine') 'winget matches an older version by file hash'
  Assert ($exact.SilentArgs -eq '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /MERGETASKS=!runcode' -and $exact.ArpName -eq "Vendor App 'One'") 'winget switches add Custom to the family default and carry the ARP name'
  $registered = @{ DisplayName = "Vendor App 'One' 1.0"; DisplayVersion = '1.0.0.5'; Publisher = 'Vendor Inc.'; ProductCode = 'VendorApp_is1' }
  Assert ($null -eq (Get-WingetContribution -Id 'Vendor.App' -Version '1.0.0' -Sha256 $wingetSha -Registered $registered -IndexPath $wingetIndex -GetManifest $fetch)) 'Nothing is offered to winget when its entry already describes the app'
  $bare = { param($Path) $wingetManifests[$Path] -replace "(?m)^  AppsAndFeaturesEntries:\r?\n  - DisplayName: .*\r?\n", '' }.GetNewClosure()
  $offer = Get-WingetContribution -Id 'Vendor.App' -Version '1.0.0' -Sha256 $wingetSha -Registered $registered -IndexPath $wingetIndex -GetManifest $bare
  Assert ($offer.Kind -eq 'arp-data' -and $offer.Path -eq 'manifests/v/Vendor/App/1.0.0') "A tested file winget lists without uninstall data is offered: $($offer.Kind) $($offer.Path)"
  Assert ($null -eq (Get-WingetContribution -Id 'Vendor.App' -Version '1.0.0' -Sha256 ('F' * 64) -Registered $registered -IndexPath $wingetIndex -GetManifest $bare)) 'A file winget does not list is never described as winget''s'
  $newer = Get-WingetContribution -Id 'Vendor.App' -Version '3.1' -Sha256 'AA' -Registered $registered -DownloadUrl 'https://vendor.example/app-3.1.exe' -IndexPath $wingetIndex -GetManifest $bare
  Assert ($newer.Kind -eq 'new-version' -and ((New-WingetSubmission -Contribution $newer -OutDir $root).Arguments -join ' ') -eq 'update Vendor.App --version 3.1 --urls https://vendor.example/app-3.1.exe --submit --no-open') 'A newer version with a public URL is offered as a wingetcreate update'
  $repoInstaller = "# Created with komac`nPackageIdentifier: Vendor.App`nPackageVersion: 1.0.0`nInstallers:`n- Architecture: x86`n  InstallerSha256: 0000`n- Architecture: x64`n  InstallerUrl: https://example.invalid/app.exe`n  InstallerSha256: $wingetSha`n  InstallModes:`n  - silent`nManifestType: installer`nManifestVersion: 1.6.0`n"
  $repo = @{
    'https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/v/Vendor/App/1.0.0' = '[{"type":"file","name":"Vendor.App.installer.yaml","download_url":"raw/installer"},{"type":"file","name":"Vendor.App.yaml","download_url":"raw/version"}]'
    'raw/installer' = $repoInstaller; 'raw/version' = "PackageIdentifier: Vendor.App`nManifestType: version`n" }
  $submission = New-WingetSubmission -Contribution $offer -OutDir $root -GetText { param($Url) $repo[$Url] }.GetNewClosure()
  $edited = ConvertFrom-SimpleYaml ([IO.File]::ReadAllText((Join-Path $submission.Folder 'Vendor.App.installer.yaml')))
  $x64 = $edited.Installers[1]
  Assert ($edited.Installers.Count -eq 2 -and -not $edited.Installers[0].AppsAndFeaturesEntries -and $x64.AppsAndFeaturesEntries[0].DisplayName -eq "Vendor App 'One' 1.0" -and
          $x64.AppsAndFeaturesEntries[0].ProductCode -eq 'VendorApp_is1' -and $x64.InstallModes[0] -eq 'silent' -and $edited.ManifestVersion -eq '1.6.0' -and
          (Test-Path (Join-Path $submission.Folder 'Vendor.App.yaml')) -and $submission.Arguments[0] -eq 'submit') 'The winget manifest gains uninstall data on the tested installer only, with the rest unchanged'
  Assert ($exact.Latest -eq '2.0.0' -and @($exact.Files).Count -eq 1 -and $exact.Files[0].File -eq 'vendor app-1.0.0.exe' -and $exact.Files[0].Sha256 -eq $wingetSha.ToUpperInvariant()) "winget results carry the catalogue's newest version and its file hashes: $($exact.Latest)"
  $newer = Find-WingetInstaller -InstallerPath $wingetFile -Name 'Vendor App' -Publisher 'Vendor' -Version '9.9' -IndexPath $wingetIndex -GetManifest $fetch
  Assert ($newer.Id -eq 'Vendor.App' -and $newer.Version -eq '2.0.0' -and $newer.Match -eq 'name' -and $newer.SilentArgs -eq '--silent' -and $newer.Scope -eq 'user') 'Channel variants fall back to the main package newest manifest'
  $wingetMsi = Join-Path $root 'other.msi'
  [IO.File]::WriteAllText($wingetMsi, 'msi fixture')
  $byCode = Find-WingetInstaller -InstallerPath $wingetMsi -ProductCode '{11111111-2222-3333-4444-555555555555}' -IndexPath $wingetIndex -GetManifest $fetch
  Assert ($byCode.Id -eq 'Other.App' -and $byCode.Match -eq 'productcode' -and $byCode.SilentArgs -eq '/qn /norestart') 'MSIs match by product code'
  Assert ($null -eq (Find-WingetInstaller -InstallerPath $wingetFile -Name 'Shared Name' -IndexPath $wingetIndex -GetManifest $fetch)) 'Unrelated packages sharing a name are not guessed between'
  Assert ($null -eq (Find-WingetInstaller -InstallerPath $wingetFile -Name 'Vendor App' -IndexPath (Join-Path $root 'absent.db') -GetManifest $fetch)) 'A missing catalogue means no winget data'
  Assert ((ConvertTo-WingetNormalName 'Python 3.12.6 (64-bit)') -eq 'python' -and (ConvertTo-WingetNormalName 'PowerToysSetup-0.83.0-x64') -eq 'powertoys' -and (ConvertTo-WingetNormalName 'Discord - https://discord.com/') -eq 'discord' -and
          (ConvertTo-WingetNormalName 'Slack Technologies, LLC' -Publisher) -eq 'slacktechnologies') 'Names normalise like the winget index'

  $captured = Get-BuildFunctionSource
  $done = [Collections.ArrayList]::Synchronized([Collections.ArrayList]::new())
  $variables = @{ _bq = [Collections.Queue]::Synchronized([Collections.Queue]::new()); _bd = $done
    _cfg = $config; _fd = $form.Clone(); _profile = @{}; _fnSrc = $captured
    OutputBase = $OutputBase; TempBase = $TempBase; XmlFile = $XmlFile
    IntuneWinUtilPath = $IntuneWinUtilPath; ArpMatchFnText = $global:ArpMatchFnText }
  Invoke-TestWorker 'Start-PackageBuildJob' $variables
  Assert ($done.Count -eq 1 -and $done[0].ok) "Real build runspace returns success: $($done[0].message)"
  $driver = Join-Path $root 'driver'
  [IO.Directory]::CreateDirectory($driver) | Out-Null
  [IO.File]::WriteAllText((Join-Path $driver 'driver.inf'), '[Version]')
  $printerForm = @{ AppID = 'PrinterExample'; DisplayName = "O'Brien printer"; PackageKind = 'Printer'; Mode = 'runtime'
    SimplePkgTarget = 'intunewin'; DriverSourcePath = $driver; DriverInfRelativePath = 'driver.inf'; DriverName = 'Test driver'
    PrinterName = 'Test printer'; PortHostAddress = '192.0.2.1' }
  $done.Clear(); $variables._fd = $printerForm
  foreach ($sourceName in @('InstallPrinterScriptSrc','DetectPrinterScriptSrc','UninstallPrinterScriptSrc')) {
    $variables[$sourceName] = Get-Variable -Name $sourceName -ValueOnly -Scope Script
  }
  Invoke-TestWorker 'Start-PackageBuildJob' $variables
  Assert ($done.Count -eq 1 -and $done[0].ok) "Printer runspace receives its engine scripts: $($done[0].message)"
  Assert (Test-Path (Join-Path $done[0].path 'driver/driver.inf')) 'Printer build retains driver payload'
  $printerForm.SimplePkgTarget = 'psadt'; $printerForm.PSADTVersion = 'v4'
  $variables.PSADTCacheDir = $PSADTCacheDir; $done.Clear()
  Invoke-TestWorker 'Start-PackageBuildJob' $variables
  Assert ($done.Count -eq 1 -and $done[0].ok) "Printer PSADT build succeeds: $($done[0].message)"
  Assert (Test-Path (Join-Path $done[0].path 'SupportFiles/driver/driver.inf')) 'Printer PSADT includes the driver payload'
  $variables._fd = $form.Clone()

  $testFolder = Join-Path $root 'local-test'
  [IO.Directory]::CreateDirectory($testFolder) | Out-Null
  foreach ($name in @('install.ps1','detect.ps1','uninstall.ps1','Deploy-Application.ps1')) {
    [IO.File]::WriteAllText((Join-Path $testFolder $name), '# fixture; execution replaced in test runspace')
  }
  $testDone = [Collections.ArrayList]::Synchronized([Collections.ArrayList]::new())
  $testCalls = [Collections.ArrayList]::Synchronized([Collections.ArrayList]::new())
  $testVariables = @{ _td = $testDone; _tq = [Collections.Queue]::Synchronized([Collections.Queue]::new())
    _out = $testFolder; _appId = 'Example'; _target = 'intunewin'; _alsoUninstall = $true; _simulateSystem = $false
    Calls = $testCalls; ExitCodes = [Collections.Queue]::new() }
  $processSetup = @'
function Start-Process {
  param($FilePath, $ArgumentList, [switch]$PassThru, [switch]$NoNewWindow)
  [void]$Calls.Add($ArgumentList)
  $process = [pscustomobject]@{ ExitCode = $ExitCodes.Dequeue(); HasExited = $true }
  $process | Add-Member ScriptMethod WaitForExit { param($Timeout) return $true }
  $process | Add-Member ScriptMethod Refresh {}
  $process | Add-Member ScriptMethod Dispose {}
  return $process
}
'@
  foreach ($code in @(1,0,0,0,1)) { $testVariables.ExitCodes.Enqueue($code) }
  Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
  Assert ($testDone.Count -eq 1 -and $testDone[0].ok -and $testCalls.Count -eq 5) 'Local test worker reports verified install/uninstall completion'
  $testDone.Clear(); $testCalls.Clear(); $testVariables.ExitCodes.Clear()
  foreach ($code in @(1,23)) { $testVariables.ExitCodes.Enqueue($code) }
  Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
  Assert ($testDone.Count -eq 1 -and -not $testDone[0].ok -and $testCalls.Count -eq 2) 'Local test stops and reports installer failure'
  $testDone.Clear(); $testCalls.Clear(); $testVariables.ExitCodes.Clear()
  $testVariables._target = 'psadt'
  foreach ($code in @(0,0,0,1)) { $testVariables.ExitCodes.Enqueue($code) }
  Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
  Assert ($testDone.Count -eq 1 -and $testDone[0].ok -and $testCalls.Count -eq 4) 'PSADT local test verifies detection after install and uninstall'
  $testDone.Clear(); $testCalls.Clear()
  [IO.File]::Move((Join-Path $testFolder 'detect.ps1'), (Join-Path $testFolder 'detect.saved'))
  Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
  Assert ($testDone.Count -eq 1 -and -not $testDone[0].ok -and $testCalls.Count -eq 0) 'Missing detection fails before installing anything'
  [IO.File]::Move((Join-Path $testFolder 'detect.saved'), (Join-Path $testFolder 'detect.ps1'))
  [IO.File]::WriteAllText((Join-Path $testFolder 'damaged.intunewin'), 'not a package')
  $testDone.Clear(); $testCalls.Clear()
  Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
  Assert ($testDone.Count -eq 1 -and -not $testDone[0].ok -and $testCalls.Count -eq 0) 'Damaged archive fails without running loose scripts'
  [IO.File]::Move((Join-Path $testFolder 'damaged.intunewin'), (Join-Path $root 'damaged.saved'))
  # AES-CBC encrypted ZIP fixture.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $inner = Join-Path $root 'inner'
  $outer = Join-Path $root 'outer'
  [IO.Directory]::CreateDirectory($inner) | Out-Null
  [IO.Directory]::CreateDirectory((Join-Path $outer 'IntuneWinPackage/Metadata')) | Out-Null
  [IO.Directory]::CreateDirectory((Join-Path $outer 'IntuneWinPackage/Contents')) | Out-Null
  [IO.File]::WriteAllText((Join-Path $inner 'Deploy-Example.ps1'), '# packaged fixture')
  $innerZip = Join-Path $root 'inner.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory($inner, $innerZip)
  $aes = [Security.Cryptography.Aes]::Create()
  $encryptor = $aes.CreateEncryptor()
  try {
    $bytes = [IO.File]::ReadAllBytes($innerZip)
    $cipher = $encryptor.TransformFinalBlock($bytes, 0, $bytes.Length)
    $header = New-Object byte[] 32
    [IO.File]::WriteAllBytes((Join-Path $outer 'IntuneWinPackage/Contents/contents'), [byte[]]($header + $aes.IV + $cipher))
    $metadata = '<ApplicationInfo><EncryptionInfo><EncryptionKey>' + [Convert]::ToBase64String($aes.Key) + '</EncryptionKey></EncryptionInfo></ApplicationInfo>'
    [IO.File]::WriteAllText((Join-Path $outer 'IntuneWinPackage/Metadata/Detection.xml'), $metadata)
  } finally { $encryptor.Dispose(); $aes.Dispose() }
  [IO.Compression.ZipFile]::CreateFromDirectory($outer, (Join-Path $testFolder 'fixture.intunewin'))
  $testVariables._target = 'intunewin'; $testVariables._alsoUninstall = $false
  $testDone.Clear(); $testCalls.Clear(); $testVariables.ExitCodes.Clear()
  foreach ($code in @(1,0,0)) { $testVariables.ExitCodes.Enqueue($code) }
  Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
  Assert ($testDone.Count -eq 1 -and $testDone[0].ok -and $testCalls.Count -eq 3) 'Encrypted runtime package uses sidecar detection and real extraction'
  $savedProgramData = $env:ProgramData
  try {
    $env:ProgramData = Join-Path $root 'programdata'
    [IO.Directory]::CreateDirectory((Join-Path $env:ProgramData 'AppUpdater\Example')) | Out-Null
    Set-Content -LiteralPath (Join-Path $env:ProgramData 'AppUpdater\Example\Example.ps1') -Value "`$RegistryName  = 'Not Installed App'"
    $testDone.Clear(); $testCalls.Clear(); $testVariables.ExitCodes.Clear()
    foreach ($code in @(1,0,0)) { $testVariables.ExitCodes.Enqueue($code) }
    Invoke-TestWorker 'Start-LocalTestJob' $testVariables $processSetup
    Assert ($testDone.Count -eq 1 -and -not $testDone[0].ok) 'A Runtime agent whose registry name matches nothing installed fails the local test'
  } finally { $env:ProgramData = $savedProgramData }
  Assert ($testCalls[1] -match 'iwt_extracted_' -and $testCalls[1] -match 'Deploy-Example.ps1') 'Local test runs the extracted deploy script'

  $originalPackage = [IO.File]::ReadAllText((Join-Path $result.OutputDir 'Example-Simple.intunewin'))
  function Start-Process { param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru, $WindowStyle) return New-FakeProcess 23 }
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{} } 'Packaging failure is reported'
  Assert ([IO.File]::ReadAllText((Join-Path $result.OutputDir 'Example-Simple.intunewin')) -eq $originalPackage) 'Failed rebuild preserves previous package'
  $done.Clear(); $variables._fnSrc = Get-BuildFunctionSource
  Invoke-TestWorker 'Start-PackageBuildJob' $variables
  Assert ($done.Count -eq 1 -and -not $done[0].ok) 'Real build runspace reports packaging failure'
  $form.AppID = '../escape'
  Assert-Throws { Invoke-HeadlessPackageBuild -Config $config -FormData $form -Profile @{} } 'Path traversal rejected before building'

  $captured = Get-BuildFunctionSource
  Assert ($captured -match 'function Invoke-SimpleBuildCore' -and $captured -match 'function ConvertTo-PSDQ' -and $captured -match 'function Test-PSSyntaxErrors') 'Runspace includes transitive build dependencies'
  Assert ($captured -notmatch 'function Show-WpfAppForm') 'Build runspace excludes legacy interactive forms'
  & {
    # Keys made by bin/make-licence.py with a throwaway key pair; only its public half is kept here.
    function Get-LicenceTerms { @{ FreeApps = 3; SalesEmail = 'sales@example.com'; PublicKeyX = 'kylp8S4p7ELDniY8aTw3bc3xmUgIC5s2eqHdpvlqL2w='; PublicKeyY = 'AiJbpolQ7z8UE8U9ZKmSlyfV5zllbPVaBDOFGGETc50=' } }
    $good = 'AU1.eyJjIjoiQ29udG9zbyBMdGQiLCJzIjoyLCJ4IjoiMjAyNy0wNi0wMSIsIm4iOiJBVS1URVNULTEifQ.6-Gs4Hg4v8loNgCVzCBX3LT3frFNnQ3U7NpP6089XJzT35knl-iSuNoEANeP6-WXNPxbBB3HiotQA-a1kbJHMw'
    $accented = 'AU1.eyJjIjoiw4VuZ3N0csO2bSBBQiIsInMiOjEsIngiOiIyMDI3LTA2LTAxIiwibiI6IkFVLVRFU1QtMiJ9.onkNOGmEptjpLPqyVnVjPjW1PckfRPZCKajgJWiIqgmjU5qcPUIB458EFQYQs6BwyM3sCcbdFa3sYDa4DNhaTg'
    $lic = Read-LicenceKey $good
    Assert ($lic.ok -and $lic.customer -eq 'Contoso Ltd' -and $lic.seats -eq 2 -and $lic.expires -eq '2027-06-01' -and $lic.id -eq 'AU-TEST-1') 'Key from the key maker is accepted with its customer, seats, end and id'
    Assert ((Read-LicenceKey $accented).customer -eq ([string][char]0xC5 + 'ngstr' + [char]0xF6 + 'm AB')) 'Customer names outside ASCII read back intact'
    Assert ((Read-LicenceKey (" $($good.Substring(0, 40))`n$($good.Substring(40)) ")).ok) 'Spaces and line breaks pasted with a key are ignored'
    Assert ((Get-LicenceState $good -Now ([datetime]'2027-06-01T23:30:00Z')) -eq 'active') 'Key works through its last day'
    Assert ((Get-LicenceState $good -Now ([datetime]'2027-06-02T00:30:00Z')) -eq 'expired') 'Key ends the day after its last day'
    Assert ((Get-LicenceState '') -eq 'none') 'No key reads as none'
    Assert ((Get-LicenceState 'not-a-key') -eq 'invalid') 'Junk reads as invalid'
    $parts = $good.Split('.')
    $forged = [Text.Encoding]::UTF8.GetString((ConvertFrom-Base64Url $parts[1])).Replace('"s":2', '"s":99')
    $forgedB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($forged)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    Assert (-not (Read-LicenceKey "AU1.$forgedB64.$($parts[2])").ok) 'A key with edited seats is refused'
    $sig = ConvertFrom-Base64Url $parts[2]; $sig[10] = $sig[10] -bxor 1
    $badSig = [Convert]::ToBase64String($sig).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    Assert (-not (Read-LicenceKey "AU1.$($parts[1]).$badSig").ok) 'A key with a damaged signature is refused'
    $other = [Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
    $own = $other.SignData((ConvertFrom-Base64Url $parts[1]), [Security.Cryptography.HashAlgorithmName]::SHA256)
    $ownB64 = [Convert]::ToBase64String($own).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    Assert (-not (Read-LicenceKey "AU1.$($parts[1]).$ownB64").ok) 'A key signed by any other key pair is refused'
    $other.Dispose()
    $cfg = @{ LicenceKey = $good }
    function Get-AppMemory { @{ a = @{} } }
    $payload = Get-LicencePayload -Config $cfg
    Assert ($payload.customer -eq 'Contoso Ltd' -and $payload.usedApps -eq 1 -and $payload.salesEmail -eq 'sales@example.com') 'Licence card data names the customer and the apps used'
    Assert (($payload.appIds -join ',') -eq 'a') 'Licence data lists the packaged apps, so the page can tell a rebuild from a new app'
    $store = @{ a = @{}; b = @{}; c = @{} }
    Assert (-not (Get-BuildLicenceBlock -Store @{ a = @{}; b = @{} } -AppId 'c' -State 'none')) 'Free edition builds a third app'
    Assert (-not (Get-BuildLicenceBlock -Store $store -AppId 'b' -State 'none')) 'Free edition rebuilds a remembered app'
    Assert ((Get-BuildLicenceBlock -Store $store -AppId 'd' -State 'none') -match 'up to 3 apps.*sales@example.com') 'Free edition stops at a fourth app and says where to buy'
    Assert ((Get-BuildLicenceBlock -Store $store -AppId 'd' -State 'expired') -match 'has ended') 'Expired licence stops a new app'
    Assert ((Get-BuildLicenceBlock -Store $store -AppId 'd' -State 'invalid') -match 'not valid') 'Invalid key stops a new app'
    Assert (-not (Get-BuildLicenceBlock -Store $store -AppId 'd' -State 'active')) 'Active licence builds any number of apps'
    Assert (-not (Get-BuildLicenceBlock -Store $store -AppId 'printer-1' -State 'none' -Kind 'Printer')) 'Printer packages are not held to the app limit'
  }
  Microsoft.PowerShell.Utility\Write-Host 'All reliability checks passed.'
  $passed = $true
} finally {
  if ($passed) { [IO.Directory]::Delete($root, $true) }
  else { Microsoft.PowerShell.Utility\Write-Host "Failure fixtures retained at $root" }
}
