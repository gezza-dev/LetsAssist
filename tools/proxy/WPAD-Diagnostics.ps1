[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
# Read-only: no DNS, DHCP, proxy, firewall or registry changes.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LetsAssistWpadDiagnostics {
 [DllImport("winhttp.dll",SetLastError=true)] static extern bool WinHttpDetectAutoProxyConfigUrl(uint flags,out IntPtr url);
 [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr p);
 public static string Detect(uint flags) {
  IntPtr p;bool ok=WinHttpDetectAutoProxyConfigUrl(flags,out p);int error=Marshal.GetLastWin32Error();
  try{return ok?Marshal.PtrToStringUni(p):"WinHTTP error "+error;}
  finally{if(p!=IntPtr.Zero)GlobalFree(p);}
 }
}
'@
Write-Output 'LetsAssist WPAD diagnostics (read-only)'
Get-Date -Format o
Write-Output ('Windows: '+[Environment]::OSVersion.VersionString)
Get-DnsClient | Where-Object ConnectionSpecificSuffix | Select-Object InterfaceAlias,ConnectionSpecificSuffix
$wpadURL=[LetsAssistWpadDiagnostics]::Detect(3)
Write-Output ('DHCP/DNS result: '+$wpadURL)
if($wpadURL -match '^https?://'){
 Write-Output 'The discovered address alone does not prove a valid PAC exists.'
 Write-Output 'Fetching response headers without proxy or credentials (no redirects):'
 & curl.exe --noproxy '*' --connect-timeout 5 --max-time 15 --silent --show-error --dump-header - --output NUL $wpadURL
 if($LASTEXITCODE -ne 0){Write-Output ('Download failed, curl exit '+$LASTEXITCODE)}
}else{
 Write-Output '12180 means no WPAD URL discovered. Other errors need investigation.'
}
