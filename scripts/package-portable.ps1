param([string]$RuntimeDirectory='',[string]$OutputName='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$version=[regex]::Match([IO.File]::ReadAllText("$root/src/common/LetsAssistVersion.pas"),"LETSASSIST_VERSION\s*=\s*'([^']+)'").Groups[1].Value
if(-not $version){throw 'Application version not found'}
if(-not $OutputName){$OutputName="LetsAssist-$version"}
if($RuntimeDirectory -eq ''){$RuntimeDirectory=Join-Path $root "artifacts/LetsAssist-$version"}
$runtime=(Resolve-Path -LiteralPath $RuntimeDirectory).Path
if($OutputName -notmatch '^[A-Za-z0-9.-]+$'){throw 'Invalid output name'}
$work=Join-Path $root "artifacts/$OutputName-build"
New-Item -ItemType Directory -Force $work|Out-Null
if(-not('PortableCompression' -as [type])){
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PortableCompression {
 [DllImport("cabinet.dll",SetLastError=true)] static extern bool CreateCompressor(uint algorithm,IntPtr alloc,out IntPtr handle);
 [DllImport("cabinet.dll",SetLastError=true)] static extern bool Compress(IntPtr handle,byte[] input,UIntPtr length,byte[] output,UIntPtr capacity,out UIntPtr written);
 [DllImport("cabinet.dll")] static extern bool CloseCompressor(IntPtr handle);
 public static byte[] Pack(byte[] data) {
  IntPtr h;if(!CreateCompressor(4,IntPtr.Zero,out h))throw new Exception("Compressor unavailable");
  try {UIntPtr size;Compress(h,data,(UIntPtr)data.Length,nullptr(),UIntPtr.Zero,out size);
   if(size.ToUInt64()==0)throw new Exception("Compression sizing failed");
   byte[] result=new byte[checked((int)size.ToUInt64())];
   if(!Compress(h,data,(UIntPtr)data.Length,result,(UIntPtr)result.Length,out size))throw new Exception("Compression failed");
   Array.Resize(ref result,checked((int)size.ToUInt64()));return result;
  }finally{CloseCompressor(h);}
 }
 static byte[] nullptr(){return null;}
}
'@
}
$names=@('LetsAssist.exe','letsassist_crypto.dll','LetsAssistNetBird.dll','msquic.dll','msquic-openssl.dll','ffmpeg/letsassist_ffmpeg.dll','ffmpeg/avcodec-62.dll','ffmpeg/avutil-60.dll','ffmpeg/libvpl.dll')
$manifest=Get-Content "$runtime/package-manifest.json" -Raw|ConvertFrom-Json
$appIcon=Join-Path $root 'src/gui/LetsAssist.ico'
if(-not(Test-Path -LiteralPath $appIcon -PathType Leaf)){throw 'Approved application icon is missing'}
$entries=@();$index=100;$rc=@("1 ICON `"$($appIcon.Replace('\','/'))`"");$header=@('static const Entry Entries[] = {')
foreach($name in $names){
 $path=Join-Path $runtime $name;$hash=(Get-FileHash $path).Hash
 if($hash -ne ($manifest|Where-Object name -eq $name).sha256){throw "Runtime manifest mismatch: $name"}
 $bytes=[IO.File]::ReadAllBytes($path);$compressed=[PortableCompression]::Pack($bytes)
 $blob=Join-Path $work "$index.bin";[IO.File]::WriteAllBytes($blob,$compressed)
 $rc+= "$index RCDATA `"$($blob.Replace('\','/'))`""
 $cppName=$name.Replace('/','\\');$header+="{L`"$cppName`",$($bytes.Length),L`"$hash`",$index},"
 $entries+=[ordered]@{name=$name;bytes=$bytes.Length;compressedBytes=$compressed.Length;sha256=$hash};$index++
}
$text=($entries|ConvertTo-Json -Compress);$algorithm=[Security.Cryptography.SHA256]::Create()
try{$fingerprint=[BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','')}finally{$algorithm.Dispose()}
$buildName=$version+'-'+$fingerprint.Substring(0,16)
$header+='};';$header+="static const wchar_t* BuildName=L`"$buildName`";"
[IO.File]::WriteAllLines("$work/portable_manifest.h",$header)
[IO.File]::WriteAllLines("$work/payload.rc",$rc)
& windres "$work/payload.rc" -O coff -o "$work/payload.o"
if($LASTEXITCODE -ne 0){throw 'Resource compilation failed'}
& g++ -std=c++17 -O2 -static -municode -mwindows "-I$work" "$root/tools/portable/Launcher.cpp" "$work/payload.o" -lbcrypt -lcabinet -lshell32 -lole32 -luuid -o "$root/artifacts/$OutputName.exe"
if($LASTEXITCODE -ne 0){throw 'Portable launcher compilation failed'}
[ordered]@{cacheDirectory=$buildName;files=$entries;exeSha256=(Get-FileHash "$root/artifacts/$OutputName.exe").Hash}|ConvertTo-Json -Depth 5|Set-Content "$work/manifest.json"
Write-Host "Portable executable: $root/artifacts/$OutputName.exe"
