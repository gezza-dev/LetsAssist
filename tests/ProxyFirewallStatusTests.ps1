$ErrorActionPreference='Stop'
$target=Join-Path (Split-Path -Parent $PSScriptRoot) 'tools/proxy/Proxy-Test-Firewall.ps1'
$fixture=& $target -Mode Plan
$scenario='valid'
function Get-NetFirewallRule {
 param($PolicyStore)
 if($scenario -eq 'missing'){return}
 foreach($spec in $fixture.Rules){
  [pscustomobject]@{Name=($fixture.Group.Replace('LetsAssist proxy test ','LAProxyTest-')+'-'+$spec.Suffix);Group=$fixture.Group;Enabled=$(if($scenario -eq 'disabled'){'False'}else{'True'});Direction='Outbound';Action=$(if($scenario -eq 'action'){'Allow'}else{$spec.Action});Profile='Any';PrimaryStatus=$(if($scenario -eq 'inactive'){'Inactive'}elseif($scenario -eq 'error'){'Error'}else{'OK'});EnforcementStatus='OptimizedOut';Spec=$spec}
 }
}
function Get-NetFirewallProfile {param($PolicyStore) [pscustomobject]@{Enabled=$(if($scenario -eq 'profile'){'False'}else{'True'});AllowLocalFirewallRules='True'}}
function Get-NetFirewallApplicationFilter {
 param([Parameter(ValueFromPipeline)]$Rule)
 process{[pscustomobject]@{Program=$(if($scenario -eq 'program'){'C:\wrong.exe'}else{$fixture.Program})}}
}
function Get-NetFirewallPortFilter {
 param([Parameter(ValueFromPipeline)]$Rule)
 process{[pscustomobject]@{Protocol=$Rule.Spec.Protocol;LocalPort='Any';RemotePort=$(if($scenario -eq 'port'){'99'}elseif($Rule.Spec.ContainsKey('RemotePort')){$Rule.Spec.RemotePort}else{'Any'})}}
}
function Get-NetFirewallAddressFilter {
 param([Parameter(ValueFromPipeline)]$Rule)
 process{[pscustomobject]@{LocalAddress='Any';RemoteAddress=$(if($scenario -eq 'address'){'1.1.1.1'}else{$Rule.Spec.RemoteAddress})}}
}
foreach($scenario in @('valid','inactive','error','missing','disabled','profile','action','program','port','address')){
 $failed=$false
 try{& $target -Mode Status *> $null}catch{$failed=$true}
 if($failed -eq ($scenario -in @('valid','inactive'))){throw "Unexpected Status result: $scenario"}
}
Write-Output 'PASS Status: valid fixture accepted; missing, disabled, firewall disabled, wrong action/program/port/address rejected. No firewall rules installed.'
