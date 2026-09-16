$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Join-Path $root 'tools/proxy/wpad-lab/WPAD-Lab.ps1'
$plan=& $source -Mode Plan
if($plan.Namespace -ne 'wpad.fritz.box' -or $plan.DnsServer -notlike '127.0.0.1:53*'){throw 'Unexpected scope'}
$text=Get-Content -LiteralPath $source -Raw
$tokens=$null;$parseErrors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count){throw 'Script parse failed'}
$forbidden=@('Set-DnsClientServerAddress','Set-NetIPInterface','New-NetFirewallRule','Set-ItemProperty','Set-NetIPConfiguration')
$commands=$ast.FindAll({param($n)$n -is [Management.Automation.Language.CommandAst]},$true)
foreach($c in $commands){if($c.GetCommandName() -in $forbidden){throw 'Unexpected network mutation command'}}
# Extract the exact production cleanup functions; mock only OS operations.
foreach($name in @('Get-OwnedRules','Remove-OwnedRules','Stop-OwnedProcess','Load-Native')){
 $fn=$ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst]},$true)|Where-Object Name -eq $name
 Invoke-Expression $fn.Extent.Text
}
Load-Native
$owner='fixture-owner';$namespace='wpad.fritz.box';$labExe='C:\fixture\LetsAssist-WPAD-Lab.exe'
$script:rules=@(
 [pscustomobject]@{Name='unrelated';Namespace=@('example.com');NameServers=@('192.168.178.1');Comment='another-owner'},
 [pscustomobject]@{Name='owned';Namespace=@($namespace);NameServers=@('127.0.0.1');Comment=$owner})
$script:removed=@();$script:stopped=@()
function Get-DnsClientNrptRule {param($ErrorAction) $script:rules}
function Remove-DnsClientNrptRule {param($Name,[switch]$Force,$ErrorAction) $script:removed+= $Name}
function Get-Process {param($Id,$ErrorAction) $script:fakeProcess}
function Stop-Process {param($Id,$ErrorAction) $script:stopped+=$Id}
function Get-CimInstance {param($ClassName,$Filter) $script:fakeCandidates}
Remove-OwnedRules
if(($script:removed -join ',') -ne 'owned'){throw 'Cleanup touched unrelated rule'}
$script:rules[1].NameServers=@('192.168.178.3');$script:removed=@();$failed=$false
try{Remove-OwnedRules}catch{$failed=$true}
if(-not $failed -or $script:removed.Count){throw 'Externally edited rule was removed'}
$started=[datetime]::UtcNow
$s=[pscustomobject]@{processId=43210;startedTicks=$started.ToUniversalTime().Ticks.ToString()}
$script:fakeProcess=[pscustomobject]@{Id=43210;Path=$labExe;StartTime=$started}
Stop-OwnedProcess $s
if(($script:stopped -join ',') -ne '43210'){throw 'Owned process was not selected'}
$script:stopped=@();$script:fakeProcess.Path='C:\other.exe';$failed=$false
try{Stop-OwnedProcess $s}catch{$failed=$true}
if(-not $failed -or $script:stopped.Count){throw 'PID reuse was not rejected'}
$script:fakeProcess.Path=$labExe;$script:fakeProcess.StartTime=$started.AddSeconds(1);$failed=$false
try{Stop-OwnedProcess $s}catch{$failed=$true}
if(-not $failed -or $script:stopped.Count){throw 'New process with same path was stopped'}
$script:fakeProcess=$null;Stop-OwnedProcess $s
$savedRules=$script:rules
$cim=[Microsoft.Management.Infrastructure.CimInstance]::new('LabRuleFixture')
$cim.CimInstanceProperties.Add([Microsoft.Management.Infrastructure.CimProperty]::Create('Comment',$owner,[Microsoft.Management.Infrastructure.CimFlags]::None))
$script:rules=@($cim)
$assignment=$ast.FindAll({param($n)$n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$rules'},$true)
if(@($assignment).Count -ne 1){throw 'Cannot locate production rule capture'}
Invoke-Expression $assignment.Extent.Text
if($rules -isnot [array] -or $rules.Count -ne 1){throw 'Single CIM rule was not retained as an array'}
$script:rules=$savedRules
$cim.Dispose()
$script:stopped=@();$s=[pscustomobject]@{processId=0;instance=('a'*32)}
$script:fakeCandidates=@(
 [pscustomobject]@{ProcessId=1;ExecutablePath=$labExe;CommandLine=('--instance '+('b'*32))},
 [pscustomobject]@{ProcessId=2;ExecutablePath=$labExe;CommandLine=('--instance '+('a'*32))})
Stop-OwnedProcess $s
if(($script:stopped -join ',') -ne '2'){throw 'Interrupted startup recovery selected wrong helper'}
Write-Output 'PASS plan/syntax, exact NRPT ownership, edited-rule refusal, process path/start-time validation and missing-process cleanup; no OS mutation.'
