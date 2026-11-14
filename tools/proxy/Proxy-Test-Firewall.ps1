[CmdletBinding()]
param(
 [ValidateSet('Plan','Enable','Disable','Status')][string]$Mode='Plan',
 [string]$ProgramPath=''
)
$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProgramPath)){
 $ProgramPath=Join-Path $PSScriptRoot 'LetsAssist.exe'
}
$program=[IO.Path]::GetFullPath($ProgramPath)
if([IO.Path]::GetExtension($program) -ne '.exe'){throw 'Specify an executable path'}
$sha=[Security.Cryptography.SHA256]::Create()
try{$id=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($program.ToLowerInvariant())))).Replace('-','').Substring(0,16)}finally{$sha.Dispose()}
$group='LetsAssist proxy test '+$id
# Explicit block rules override allows. Exclude the proxy and loopback from
# the broad blocks rather than attempting to override a block-all rule.
$specs=@(
 @{Suffix='outside-v4';Action='Block';Protocol='Any';RemoteAddress=@('0.0.0.0-126.255.255.255','128.0.0.0-192.168.178.2','192.168.178.4-255.255.255.255')},
 @{Suffix='outside-v6';Action='Block';Protocol='Any';RemoteAddress=@('::2-feff:ffff:ffff:ffff:ffff:ffff:ffff:ffff','ff00::/8')},
 @{Suffix='proxy-other-tcp';Action='Block';Protocol='TCP';RemoteAddress='192.168.178.3';RemotePort=@('1-3127','3129-8079','8081-65535')},
 @{Suffix='proxy-udp';Action='Block';Protocol='UDP';RemoteAddress='192.168.178.3'},
 @{Suffix='proxy-icmp';Action='Block';Protocol='ICMPv4';RemoteAddress='192.168.178.3'},
 @{Suffix='proxy-connect';Action='Allow';Protocol='TCP';RemoteAddress='192.168.178.3';RemotePort=@('3128','8080')},
 # Windows rejects explicit IPv6 loopback firewall filters. The IPv6 block
 # already excludes ::1; MsQuic's local bridge uses IPv4 loopback.
 @{Suffix='loopback';Action='Allow';Protocol='Any';RemoteAddress='127.0.0.0/8'}
)
$names=@($specs | ForEach-Object {'LAProxyTest-'+$id+'-'+$_.Suffix})
if($Mode -eq 'Plan'){
 [pscustomobject]@{Program=$program;Group=$group;Rules=$specs}
 return
}
function Get-OwnedRules([string]$Store='PersistentStore') {
 @(Get-NetFirewallRule -PolicyStore $Store -ErrorAction Stop | Where-Object {$_.Name -in $names -and $_.Group -eq $group})
}
function Assert-RuleEnabled($Rule) {
 $detail='Name='+$Rule.Name+'; Enabled='+$Rule.Enabled+'; PrimaryStatus='+$Rule.PrimaryStatus+'; EnforcementStatus='+($Rule.EnforcementStatus -join ',')+'; Status='+$Rule.Status
 if($Rule.Enabled -ne 'True' -or $Rule.PrimaryStatus -eq 'Error'){
  throw ('Test rule disabled or in error: '+$detail)
 }
 # ActiveStore can report Inactive/OptimizedOut for an enabled rule. This
 # is not a creation failure and must not cause removal of the whole set.
 if($Rule.PrimaryStatus -ne 'OK'){
  Write-Warning ('Rule installed and enabled; effective enforcement still needs verification: '+$detail)
 }
}
if($Mode -eq 'Status'){
 $rules=@(Get-OwnedRules 'ActiveStore')
 Write-Host ('Program: '+$program)
 Write-Host ('Rules found: '+$rules.Count+' / '+$specs.Count)
 $rules | Select-Object Name,Enabled,Direction,Action,PrimaryStatus,EnforcementStatus | Format-Table -AutoSize
 if($rules.Count -ne $specs.Count){throw 'The complete test rule set is not active. Run Enable first; for a partial set, run Disable and then Enable.'}
 $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore)
 if($profiles.Count -eq 0 -or @($profiles | Where-Object {$_.Enabled -ne 'True' -or $_.AllowLocalFirewallRules -eq 'False'}).Count -gt 0){throw 'Firewall disabled or local rules disallowed by policy'}
 foreach($spec in $specs){
  $name='LAProxyTest-'+$id+'-'+$spec.Suffix
  $matching=@($rules | Where-Object Name -eq $name)
  if($matching.Count -ne 1){throw ('Missing or duplicate rule: '+$name)}
  $rule=$matching[0]
  Assert-RuleEnabled $rule
  if($rule.Direction -ne 'Outbound' -or $rule.Action -ne $spec.Action -or $rule.Profile -ne 'Any'){throw ('Unexpected test rule state: '+$name)}
  if((($rule | Get-NetFirewallApplicationFilter).Program) -ne $program){throw ('Unexpected program filter: '+$name)}
  $port=$rule | Get-NetFirewallPortFilter
  if($port.Protocol -ne $spec.Protocol -or ($port.LocalPort -join ',') -ne 'Any'){throw ('Unexpected protocol or local port: '+$name)}
  $expectedPorts='Any'
  if($spec.ContainsKey('RemotePort')){$expectedPorts=($spec.RemotePort | Sort-Object) -join ','}
  if((($port.RemotePort | Sort-Object) -join ',') -ne $expectedPorts){throw ('Unexpected remote port: '+$name)}
  $address=$rule | Get-NetFirewallAddressFilter
  if(($address.LocalAddress -join ',') -ne 'Any'){throw ('Unexpected local address: '+$name)}
  # Normalize CIDR/netmask and compressed IPv6 notation through Windows.
  $probe=New-Object -ComObject HNetCfg.FWRule
  try{
   $probe.RemoteAddresses=$spec.RemoteAddress -join ','
   $expected=($probe.RemoteAddresses.Split(',') | Sort-Object) -join ','
   $probe.RemoteAddresses=$address.RemoteAddress -join ','
   $actual=($probe.RemoteAddresses.Split(',') | Sort-Object) -join ','
   if($actual -ne $expected){throw ('Unexpected remote address: '+$name)}
  }finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($probe)}
 }
 Write-Host 'Configuration verified: all 7 test rules are present and enabled in ActiveStore with the expected program, actions, addresses and ports.'
 if(@($rules | Where-Object PrimaryStatus -ne 'OK').Count -gt 0){Write-Warning 'Enforcement is not confirmed for every rule. Start the target app, check Status again and perform the negative proxy test before validating the restrictions.'}
 Write-Host 'The positive/negative proxy connection test is still required to verify actual traffic.'
 return
}
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
 throw 'Open PowerShell as administrator to enable or remove these firewall rules.'
}
if($Mode -eq 'Disable'){
 Get-OwnedRules | Remove-NetFirewallRule
 if((Get-OwnedRules).Count -ne 0){throw 'Some test rules could not be removed'}
 Write-Host ('Removed only this test rule group: '+$group)
 return
}
if(-not (Test-Path -LiteralPath $program -PathType Leaf)){throw 'Executable not found'}
if(@(Get-Process | Where-Object {$_.Path -eq $program}).Count -gt 0){throw 'Close the target application before enabling the test rules'}
$profiles=Get-NetFirewallProfile -PolicyStore ActiveStore
if(@($profiles | Where-Object {$_.Enabled -ne 'True' -or $_.AllowLocalFirewallRules -eq 'False'}).Count -gt 0){
 throw 'Firewall disabled or local rules disallowed by policy; test cannot be certified'
}
if((Get-OwnedRules).Count -gt 0){throw 'Test rules already exist. Use Status, or Disable before enabling again.'}
$created=@()
try{
 foreach($spec in $specs){
  $ruleArgs=@{Name=('LAProxyTest-'+$id+'-'+$spec.Suffix);DisplayName=($group+' '+$spec.Suffix);Group=$group;Direction='Outbound';Program=$program;Profile='Any';Enabled='True';PolicyStore='PersistentStore';Action=$spec.Action;Protocol=$spec.Protocol;RemoteAddress=$spec.RemoteAddress}
  if($spec.ContainsKey('RemotePort')){$ruleArgs.RemotePort=$spec.RemotePort}
  $rule=New-NetFirewallRule @ruleArgs
  $created+=$rule.Name
 }
 $active=Get-OwnedRules 'ActiveStore'
 if($active.Count -ne $specs.Count){throw 'Not all test rules appear in the effective policy'}
 foreach($rule in $active){
  Assert-RuleEnabled $rule
 }
 Write-Host ('Enabled test restrictions only for: '+$program)
 Write-Host 'Start this executable using Start-LetsAssist-Proxy.cmd.'
 Write-Host 'Restore: run this script with -Mode Disable from this same folder.'
}catch{
 foreach($name in $created){Get-NetFirewallRule -PolicyStore PersistentStore -Name $name -ErrorAction SilentlyContinue | Where-Object {$_.Group -eq $group} | Remove-NetFirewallRule -ErrorAction Continue}
 throw
}
