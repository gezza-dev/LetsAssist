[CmdletBinding()]
param([ValidateSet('Plan','Enable','Status','Verify','Disable','RefreshCache')][string]$Mode='Plan')
$ErrorActionPreference='Stop'
$labDirectory=[IO.Path]::GetFullPath($PSScriptRoot)
$labExe=Join-Path $labDirectory 'LetsAssist-WPAD-Lab.exe'
$stateFile=Join-Path $labDirectory 'lab-state.json'
$namespace='wpad.fritz.box'
$sha=[Security.Cryptography.SHA256]::Create()
try{$key=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($labDirectory.ToLowerInvariant())))).Replace('-','').Substring(0,16)}finally{$sha.Dispose()}
$owner='LetsAssist-WPAD-Lab-'+$key
function Assert-Admin {
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Open PowerShell as administrator using the same Windows account, then repeat this command.'}
}
function Read-State {
 if(-not (Test-Path -LiteralPath $stateFile)){return $null}
 $s=Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
 if($s.owner -ne $owner -or $s.directory -ne $labDirectory){throw 'State belongs to another directory. Restore from the original folder.'}
 return $s
}
function Save-State($s){$s | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $stateFile -Encoding UTF8}
function Get-OwnedRules {@(Get-DnsClientNrptRule -ErrorAction Stop | Where-Object {$_.Comment -eq $owner})}
function Read-Health {
 $req=[Net.HttpWebRequest]::Create('http://127.0.0.1/__letsassist_health');$req.Proxy=$null;$req.Timeout=1500
 $response=$req.GetResponse();try{$reader=New-Object IO.StreamReader($response.GetResponseStream());try{return ($reader.ReadToEnd()|ConvertFrom-Json)}finally{$reader.Dispose()}}finally{$response.Dispose()}
}
function Stop-OwnedProcess($s) {
 if($null -eq $s){return}
 if(-not $s.processId){
  # Recover a shell interrupted between process creation and PID persistence.
  if($s.instance -notmatch '^[0-9a-f]{32}$'){throw 'Invalid activation identifier'}
  $pattern='--instance\s+"?'+[regex]::Escape($s.instance)+'"?(\s|$)'
  foreach($candidate in @(Get-CimInstance Win32_Process -Filter "Name='LetsAssist-WPAD-Lab.exe'")){
   if($candidate.ExecutablePath -eq $labExe -and $candidate.CommandLine -match $pattern){Stop-Process -Id $candidate.ProcessId -ErrorAction Stop}
  }
  return
 }
 $p=Get-Process -Id $s.processId -ErrorAction SilentlyContinue
 if($null -eq $p){return}
 if($p.Path -ne $labExe -or $p.StartTime.ToUniversalTime().Ticks.ToString() -ne $s.startedTicks){throw 'Process identity changed; no process was stopped.'}
 Stop-Process -Id $p.Id -ErrorAction Stop
}
function Remove-OwnedRules {
 foreach($r in (Get-OwnedRules)){
  if(@($r.Namespace).Count -ne 1 -or $r.Namespace[0] -ne $namespace -or (@($r.NameServers) -join ',') -ne '127.0.0.1'){throw 'Lab rule was edited externally; inspect it before removal.'}
  Remove-DnsClientNrptRule -Name $r.Name -Force -ErrorAction Stop
 }
}
function Load-Native {
 if('LetsAssistLocalWpadNative' -as [type]){return}
 Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LetsAssistLocalWpadNative {
 [StructLayout(LayoutKind.Sequential)] struct Options {public uint flags,detect;public IntPtr url,reserved;public uint reservedFlags;public int autoLogon;}
 [StructLayout(LayoutKind.Sequential)] struct Proxy {public uint access;public IntPtr name,bypass;}
 [StructLayout(LayoutKind.Sequential)] struct UserProxy {public int autoDetect;public IntPtr pac,proxy,bypass;}
 [DllImport("winhttp.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern IntPtr WinHttpOpen(string agent,uint access,IntPtr proxy,IntPtr bypass,uint flags);
 [DllImport("winhttp.dll",SetLastError=true)] static extern bool WinHttpDetectAutoProxyConfigUrl(uint flags,out IntPtr url);
 [DllImport("winhttp.dll",SetLastError=true)] static extern bool WinHttpGetIEProxyConfigForCurrentUser(out UserProxy c);
 [DllImport("winhttp.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool WinHttpGetProxyForUrl(IntPtr h,string url,ref Options o,out Proxy p);
 [DllImport("winhttp.dll")] static extern uint WinHttpResetAutoProxy(IntPtr h,uint flags);
 [DllImport("winhttp.dll")] static extern bool WinHttpCloseHandle(IntPtr h);
 [DllImport("winhttp.dll")] static extern bool WinHttpSetTimeouts(IntPtr h,int r,int c,int s,int v);
 [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr p);
 static void Free(IntPtr p){if(p!=IntPtr.Zero)GlobalFree(p);}
 public static bool AutomaticOnly(){UserProxy c;if(!WinHttpGetIEProxyConfigForCurrentUser(out c))throw new Exception("Cannot read Windows proxy settings");try{return c.autoDetect!=0 && c.pac==IntPtr.Zero && c.proxy==IntPtr.Zero;}finally{Free(c.pac);Free(c.proxy);Free(c.bypass);}}
 public static string Discover(){IntPtr u;bool ok=WinHttpDetectAutoProxyConfigUrl(2,out u);int e=Marshal.GetLastWin32Error();try{if(!ok)throw new Exception("DNS WPAD detection failed: "+e);return Marshal.PtrToStringUni(u);}finally{Free(u);}}
 public static string Resolve(){
  IntPtr h=WinHttpOpen("LetsAssist-Local-WPAD-Verify",1,IntPtr.Zero,IntPtr.Zero,0);if(h==IntPtr.Zero)throw new Exception("WinHTTP open failed");Proxy p=new Proxy();
  try{WinHttpSetTimeouts(h,5000,5000,5000,5000);Options o=new Options{flags=1,detect=3};if(!WinHttpGetProxyForUrl(h,"https://example.com/",ref o,out p))throw new Exception("WPAD resolution failed: "+Marshal.GetLastWin32Error());if(p.access!=3)throw new Exception("WPAD returned DIRECT instead of Squid");return Marshal.PtrToStringUni(p.name);}finally{Free(p.name);Free(p.bypass);WinHttpCloseHandle(h);}
 }
 public static uint Refresh(){IntPtr h=WinHttpOpen("LetsAssist-Local-WPAD-Refresh",1,IntPtr.Zero,IntPtr.Zero,0);if(h==IntPtr.Zero)throw new Exception("WinHTTP open failed");try{return WinHttpResetAutoProxy(h,0x0002000b);}finally{WinHttpCloseHandle(h);}}
}
'@
}
function Refresh-LocalCaches {
 Clear-DnsClientCache
 Load-Native
 $code=[LetsAssistLocalWpadNative]::Refresh()
 if($code -ne 0){Write-Warning ('WinHTTP cache reset returned '+$code)}
 Write-Host 'Local DNS/WinHTTP caches refreshed; restart LetsAssist. Windows may ignore WinHTTP resets repeated within 30 seconds.'
}
if($Mode -eq 'Plan'){
 [pscustomobject]@{Namespace=$namespace;DnsServer='127.0.0.1:53 (UDP/TCP)';PAC='http://wpad.fritz.box/wpad.dat (127.0.0.1:80)';Proxy='192.168.178.3:3128';RuleOwner=$owner;Helper=$labExe;State=$stateFile;Changes='One exact-name local NRPT rule, local helper process and cache refresh. No adapter/DHCP/router/firewall/proxy setting changes.'}
 return
}
if($Mode -eq 'Enable'){
 Assert-Admin
 if(-not (Test-Path -LiteralPath $labExe -PathType Leaf)){throw 'Missing helper executable. Extract the full laboratory ZIP first.'}
 if((Test-Path -LiteralPath $stateFile) -or @(Get-OwnedRules).Count){throw 'Lab state already exists. Run Status, or Disable before enabling again.'}
 # Refuse a pre-existing policy that could be overridden by this exact rule.
 foreach($r in @(Get-DnsClientNrptRule)){
  foreach($n in @($r.Namespace)){
   if($n -in @('.','.box','.fritz.box','.wpad.fritz.box',$namespace,'wpad')){throw ('Existing DNS policy overlaps the lab: '+$n)}
  }
 }
 $instance=[guid]::NewGuid().ToString('N')
 $s=[ordered]@{owner=$owner;directory=$labDirectory;instance=$instance;processId=0;startedTicks='';ruleName='';phase='starting'}
 Save-State $s
 try{
  $p=Start-Process -FilePath $labExe -ArgumentList @('--instance',$instance) -WorkingDirectory $labDirectory -RedirectStandardOutput (Join-Path $labDirectory 'server.stdout.log') -RedirectStandardError (Join-Path $labDirectory 'server.log') -WindowStyle Hidden -PassThru
  $s.processId=$p.Id;$s.startedTicks=$p.StartTime.ToUniversalTime().Ticks.ToString();Save-State $s
  $ready=$false
  for($i=0;$i -lt 20;$i++){
   if($p.HasExited){throw 'Helper exited, possibly because port 53 or 80 is occupied. See server.log.'}
   try{$h=Read-Health;if($h.application -eq 'LetsAssist WPAD lab' -and $h.instance -eq $instance){$ready=$true;break}}catch{}
   Start-Sleep -Milliseconds 250
  }
  if(-not $ready){throw 'Helper did not become ready. See server.log.'}
  $r=Add-DnsClientNrptRule -Namespace $namespace -NameServers '127.0.0.1' -Comment $owner -DisplayName 'LetsAssist local WPAD laboratory' -PassThru
  $s.ruleName=$r.Name;$s.phase='enabled';Save-State $s
  Refresh-LocalCaches
  Write-Host 'Lab enabled on this PC only. Run -Mode Verify. Keep this folder until Disable has completed.'
 }catch{
  $originalError=$_
  try{Remove-OwnedRules;Stop-OwnedProcess $s;Remove-Item -LiteralPath $stateFile -Force;Clear-DnsClientCache}catch{Write-Warning ('Rollback incomplete; run Disable from this folder. '+$_.Exception.Message)}
  throw $originalError
 }
 return
}
if($Mode -eq 'Disable'){
 Assert-Admin
 $s=Read-State
 Remove-OwnedRules
 Stop-OwnedProcess $s
 if(Test-Path -LiteralPath $stateFile){Remove-Item -LiteralPath $stateFile -Force}
 Refresh-LocalCaches
 Write-Host 'Lab disabled. Its NRPT rule and helper process are removed. Original DNS/proxy/adapter settings were never changed.'
 return
}
if($Mode -eq 'RefreshCache'){Assert-Admin;Refresh-LocalCaches;return}
$s=Read-State
$rules=@(Get-OwnedRules)
if($null -eq $s -or $s.phase -ne 'enabled' -or $rules.Count -ne 1){throw 'Lab is not fully enabled. Use Enable, or Disable to clean up interrupted activation.'}
if(@($rules[0].Namespace).Count -ne 1 -or $rules[0].Namespace[0] -ne $namespace -or (@($rules[0].NameServers) -join ',') -ne '127.0.0.1'){throw 'The owned DNS rule has unexpected settings.'}
$h=Read-Health
if($h.instance -ne $s.instance -or $h.application -ne 'LetsAssist WPAD lab'){throw 'A different HTTP service answered; lab verification failed.'}
Write-Host 'Owned NRPT rule and local helper: OK'
$listeners=@(Get-NetTCPConnection -State Listen -LocalPort 53,80 | Where-Object OwningProcess -eq $s.processId)
$udpListeners=@(Get-NetUDPEndpoint -LocalPort 53 | Where-Object OwningProcess -eq $s.processId)
if($listeners.Count -ne 2 -or $udpListeners.Count -ne 1 -or @($listeners+$udpListeners | Where-Object LocalAddress -ne '127.0.0.1').Count){throw 'Helper listeners do not match the required loopback-only bindings.'}
$listeners | Select-Object LocalAddress,LocalPort,OwningProcess
if($Mode -eq 'Status'){return}
$answers=@(Resolve-DnsName -Name $namespace -Type A -DnsOnly -ErrorAction Stop | Where-Object Type -eq 'A')
if($answers.Count -ne 1 -or $answers[0].IPAddress -ne '127.0.0.1'){throw 'System DNS did not use the lab rule; inspect effective NRPT policy.'}
Write-Host 'System DNS: wpad.fritz.box -> 127.0.0.1'
Load-Native
if(-not [LetsAssistLocalWpadNative]::AutomaticOnly()){throw 'In Windows enable Automatically detect settings; disable setup script and manual proxy. The lab does not change these settings.'}
$discovered=[LetsAssistLocalWpadNative]::Discover()
if($discovered -ne 'http://wpad.fritz.box/wpad.dat'){throw ('Unexpected discovered URL: '+$discovered)}
Write-Host ('WinHTTP DNS discovery: '+$discovered)
$proxy=[LetsAssistLocalWpadNative]::Resolve()
if($proxy -notin @('192.168.178.3:3128','http://192.168.178.3:3128')){throw ('Unexpected resolved proxy: '+$proxy)}
Write-Host ('PASS: native DHCP/DNS WPAD resolution selected '+$proxy)
Write-Host 'Now use LetsAssist Settings > Proxy > Use system proxy, save/restart, and perform the two-peer session test.'
