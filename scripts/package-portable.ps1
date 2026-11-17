param(
 [string]$RuntimeDirectory='',
 [string]$OutputName='',
 [ValidateSet('x64','arm64')] [string]$Architecture='x64'
)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$version=[regex]::Match([IO.File]::ReadAllText("$root/internal/version/version.go"),'Version\s*=\s*"([^"]+)"').Groups[1].Value
if(-not $version){throw 'Application version not found'}
if(-not $OutputName){$OutputName="LetsAssist-$version-windows-$Architecture"}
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
$names=@('LetsAssist.exe','letsassist_capture.dll','letsassist_mf.dll','ffmpeg/letsassist_ffmpeg.dll','ffmpeg/avcodec-63.dll','ffmpeg/avutil-61.dll')
$resourceCompiler='x86_64-w64-mingw32-windres';$cppCompiler='x86_64-w64-mingw32-clang++';$machine=0x8664
if(-not(Get-Command $resourceCompiler -ErrorAction SilentlyContinue)){$resourceCompiler='windres'}
if(-not(Get-Command $cppCompiler -ErrorAction SilentlyContinue)){$cppCompiler='g++'}
if($Architecture -eq 'arm64'){
 $resourceCompiler='aarch64-w64-mingw32-windres'
 $cppCompiler='aarch64-w64-mingw32-clang++'
 $machine=0xaa64
}elseif(Test-Path -LiteralPath (Join-Path $runtime 'ffmpeg/libvpl.dll')){
 $names+=@('ffmpeg/libvpl.dll','ffmpeg/Intel-oneVPL-LICENSE.txt')
}
function Assert-PeMachine([string]$Path) {
 $reader=[IO.BinaryReader]::new([IO.File]::OpenRead($Path))
 try {
  if($reader.ReadUInt16() -ne 0x5a4d){throw "Not a PE file: $Path"}
  $reader.BaseStream.Position=0x3c
  $reader.BaseStream.Position=$reader.ReadUInt32()
  if($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $machine){
   throw "Expected a $Architecture PE file: $Path"
  }
 }finally{$reader.Dispose()}
}
$manifest=Get-Content "$runtime/package-manifest.json" -Raw|ConvertFrom-Json
$appIcon=Join-Path $root 'assets/app-icon/LetsAssist.ico'
if(-not(Test-Path -LiteralPath $appIcon -PathType Leaf)){throw 'Approved application icon is missing'}
$entries=@();$index=100;$rc=@("1 ICON `"$($appIcon.Replace('\','/'))`"");$header=@('static const Entry Entries[] = {')
foreach($name in $names){
 $path=Join-Path $runtime $name;$hash=(Get-FileHash $path).Hash
 if($hash -ne ($manifest|Where-Object name -eq $name).sha256){throw "Runtime manifest mismatch: $name"}
 if([IO.Path]::GetExtension($path) -in '.exe','.dll'){Assert-PeMachine $path}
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
& $resourceCompiler "$work/payload.rc" -O coff -o "$work/payload.o"
if($LASTEXITCODE -ne 0){throw 'Resource compilation failed'}
& $cppCompiler -std=c++17 -O2 -static -municode -mwindows "-I$work" "$root/tools/portable/Launcher.cpp" "$work/payload.o" -lbcrypt -lcabinet -lshell32 -lole32 -luuid -o "$root/artifacts/$OutputName.exe"
if($LASTEXITCODE -ne 0){throw 'Portable launcher compilation failed'}
Assert-PeMachine "$root/artifacts/$OutputName.exe"
[ordered]@{cacheDirectory=$buildName;files=$entries;exeSha256=(Get-FileHash "$root/artifacts/$OutputName.exe").Hash}|ConvertTo-Json -Depth 5|Set-Content "$work/manifest.json"
Write-Host "Portable executable: $root/artifacts/$OutputName.exe"
