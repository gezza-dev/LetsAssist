$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$script=Join-Path $root 'tools/proxy/Proxy-Test-Firewall.ps1'
$defaultPlan=& $script -Mode Plan
if($defaultPlan.Program -ne (Join-Path $root 'tools/proxy/LetsAssist.exe')){throw 'Default program path does not use the script directory'}
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script -Mode Plan | Out-Null
if($LASTEXITCODE -ne 0){throw 'Windows PowerShell -File with the default path failed'}
$tokens=$null;$parseErrors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($script,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count){throw 'Firewall script syntax error'}
$splats=@($ast.FindAll({param($node) $node -is [Management.Automation.Language.VariableExpressionAst] -and $node.Splatted},$true))
if($splats.Count -ne 1 -or $splats[0].VariablePath.UserPath -ne 'ruleArgs'){throw 'Firewall arguments are not passed from the rule specification'}
$plan=& $script -Mode Plan -ProgramPath (Join-Path $root 'artifacts/firewall-fixture/LetsAssist.exe')
if($plan.Rules.Count -ne 7){throw 'Unexpected rule count'}
function V4Number([string]$ip){$b=[Net.IPAddress]::Parse($ip).GetAddressBytes();[Array]::Reverse($b);[BitConverter]::ToUInt32($b,0)}
function BlockedV4([string]$ip){
 $n=V4Number $ip
 foreach($range in ($plan.Rules | Where-Object Suffix -eq 'outside-v4').RemoteAddress){
  $ends=$range.Split('-');if($n -ge (V4Number $ends[0]) -and $n -le (V4Number $ends[1])){return $true}
 };return $false
}
foreach($ip in @('127.0.0.1','127.255.255.255','192.168.178.3')){if(BlockedV4 $ip){throw "Required exception blocked: $ip"}}
foreach($ip in @('0.0.0.0','126.255.255.255','128.0.0.0','192.168.178.2','192.168.178.4','255.255.255.255','1.1.1.1','172.20.10.3')){if(-not (BlockedV4 $ip)){throw "Unintended direct exception: $ip"}}
$v6=($plan.Rules|Where-Object Suffix -eq 'outside-v6').RemoteAddress
if($v6.Count -ne 2 -or $v6[0] -ne '::2-feff:ffff:ffff:ffff:ffff:ffff:ffff:ffff' -or $v6[1] -ne 'ff00::/8'){throw 'IPv6 destination coverage changed'}
# Validate filters with the real Windows Firewall API without installing rules.
# In particular, ::1 is rejected even though IPAddress.Parse accepts it.
foreach($spec in $plan.Rules){
 $probe=New-Object -ComObject HNetCfg.FWRule
 try{
  $probe.Protocol=switch($spec.Protocol){'Any'{256};'TCP'{6};'UDP'{17};'ICMPv4'{1}}
  $probe.RemoteAddresses=$spec.RemoteAddress -join ','
  if($spec.ContainsKey('RemotePort')){$probe.RemotePorts=$spec.RemotePort -join ','}
 }finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($probe)}
}
$tcp=($plan.Rules|Where-Object Suffix -eq 'proxy-other-tcp').RemotePort
if(($tcp -join ',') -ne '1-3127,3129-8079,8081-65535'){throw 'Unexpected proxy TCP exclusions'}
$again=& $script -Mode Plan -ProgramPath $plan.Program
if($again.Group -ne $plan.Group){throw 'Rollback group is not deterministic'}
$other=& $script -Mode Plan -ProgramPath (Join-Path $root 'artifacts/other-firewall-fixture/LetsAssist.exe')
if($other.Group -eq $plan.Group){throw 'Different executable paths share a rule group'}
Write-Output 'PASS firewall plan: IPv4/IPv6 complements, proxy port exceptions, path-scoped deterministic rollback; no firewall mutation performed.'
