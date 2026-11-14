param([switch]$Synthetic, [string]$PythonPath='', [int]$DelaySeconds=10)
$ErrorActionPreference='Stop'
if(-not $PythonPath){$PythonPath=Join-Path $PSScriptRoot 'python/python.exe'}
if(-not (Test-Path -LiteralPath $PythonPath)){throw 'Python runtime missing'}
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class ChromaDpi {
 [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr context);
 [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action,uint param,out uint value,uint flags);
}
'@
[void][ChromaDpi]::SetProcessDpiAwarenessContext([IntPtr](-4))
$taskFolder=Join-Path $PSScriptRoot ('Reports/'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Path $taskFolder -Force | Out-Null
$smooth=0;$smoothType=0
[void][ChromaDpi]::SystemParametersInfo(0x004A,0,[ref]$smooth,0)
[void][ChromaDpi]::SystemParametersInfo(0x200A,0,[ref]$smoothType,0)
if($Synthetic){$w=1280;$h=720}else{
 $screen=[Windows.Forms.Screen]::PrimaryScreen.Bounds
 $w=$screen.Width-($screen.Width%2);$h=$screen.Height-($screen.Height%2)
 Write-Host "Capture in $DelaySeconds seconds. Show Notepad and desktop icon labels on the primary screen."
 Write-Host "ClearType: smoothing=$smooth type=$smoothType (type 2 means ClearType)."
 if($smooth -eq 0 -or $smoothType -ne 2){Write-Warning 'Enable ClearType before the real experiment, otherwise its fringes cannot be compared.'}
 Start-Sleep -Seconds $DelaySeconds
}
$bmp=New-Object Drawing.Bitmap($w,$h,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
$graphics=[Drawing.Graphics]::FromImage($bmp)
try {
 if($Synthetic){
  $graphics.Clear([Drawing.Color]::FromArgb(35,35,35))
  foreach($row in 0..5){
   $graphics.TextRenderingHint=if($row -lt 3){[Drawing.Text.TextRenderingHint]::ClearTypeGridFit}else{[Drawing.Text.TextRenderingHint]::AntiAliasGridFit}
   $font=New-Object Drawing.Font('Segoe UI',(12+($row%3)*5),[Drawing.FontStyle]::Regular,[Drawing.GraphicsUnit]::Pixel)
   try{$graphics.DrawString('ClearType / grayscale: The quick brown fox 0123456789 ABC abc', $font,[Drawing.Brushes]::White,24,(28+$row*85))}finally{$font.Dispose()}
  }
  $colors=@([Drawing.Brushes]::Red,[Drawing.Brushes]::Green,[Drawing.Brushes]::Blue,[Drawing.Brushes]::Gray,[Drawing.Brushes]::White)
  foreach($i in 0..4){$graphics.FillRectangle($colors[$i],(24+$i*150),575,130,100)}
 }else{$graphics.CopyFromScreen($screen.Left,$screen.Top,0,0,(New-Object Drawing.Size($w,$h)),[Drawing.CopyPixelOperation]::SourceCopy)}
 $bmp.Save((Join-Path $taskFolder 'original.bmp'),[Drawing.Imaging.ImageFormat]::Bmp)
}finally{$graphics.Dispose();$bmp.Dispose()}
@{synthetic=[bool]$Synthetic;width=$w;height=$h;fontSmoothing=$smooth;fontSmoothingType=$smoothType;capturedAt=(Get-Date).ToString('o');os=[Environment]::OSVersion.VersionString;note='GDI primary-screen BGRA snapshot; no production capture backend or ICC/HDR validation'} | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $taskFolder 'capture.json')
& $PythonPath (Join-Path $PSScriptRoot 'lab.py') encode $taskFolder
if($LASTEXITCODE -ne 0){throw "Experiment failed; inspect $taskFolder"}
Write-Host "Ready. Transfer this complete folder to the Mac: $taskFolder"
