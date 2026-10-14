$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$vendors=@(
 @('vendor-amf-1.5.2','https://github.com/GPUOpen-LibrariesAndSDKs/AMF.git','v1.5.2','eadd00804d5f7e5cd8c85d540073198312870776'),
 @('vendor-nv-codec-12.0','https://github.com/FFmpeg/nv-codec-headers.git','n12.0.16.1','451da99614412a7f9526ef301a5ee0c7a6f9ad76'))
foreach($v in $vendors){
 $dir=Join-Path $root "artifacts/$($v[0])"
 if(-not(Test-Path "$dir/.git")){
  & git clone --depth 1 --branch $v[2] --filter=blob:none --sparse $v[1] $dir
  if($LASTEXITCODE -ne 0){throw 'Header dependency download failed'}
  $sub=if($v[0] -like '*amf*'){'amf/public/include'}else{'include'}
  & git -C $dir sparse-checkout set $sub
  if($LASTEXITCODE -ne 0){throw 'Header checkout failed'}
 }
 if((& git -C $dir rev-parse HEAD) -ne $v[3]){throw 'Header dependency revision mismatch'}
}
$out=Join-Path $root 'artifacts/vendor-encoder-headers'
New-Item -ItemType Directory -Force "$out/include/AMF","$out/include/ffnvcodec","$out/lib/pkgconfig"|Out-Null
Copy-Item "$root/artifacts/vendor-amf-1.5.2/amf/public/include/*" "$out/include/AMF" -Recurse -Force
Copy-Item "$root/artifacts/vendor-nv-codec-12.0/include/ffnvcodec/*" "$out/include/ffnvcodec" -Force
$pc=[IO.File]::ReadAllText("$root/artifacts/vendor-nv-codec-12.0/ffnvcodec.pc.in").Replace('@@PREFIX@@',$out.Replace('\','/'))
[IO.File]::WriteAllText("$out/lib/pkgconfig/ffnvcodec.pc",$pc)
