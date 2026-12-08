param([Parameter(Mandatory=$true)][string]$WixBin)
$ErrorActionPreference='Stop'
$pet=(Get-Item "$PSScriptRoot/../..").FullName
$root=(Get-Item "$pet/../..").FullName
$out=Join-Path $root 'outputs'
$build=Join-Path $pet 'distribution/build'
$null=New-Item -ItemType Directory -Force $out,$build
$app=Join-Path $out '奶蛙键盘桌宠.exe'
& "$pet/build.ps1" -Destination $app
if($LASTEXITCODE){exit $LASTEXITCODE}
& "$WixBin/candle.exe" -nologo -arch x64 "-dPetDir=$pet" "-dAppExe=$app" -out "$build/Naiwa.wixobj" "$PSScriptRoot/Naiwa.wxs"
if($LASTEXITCODE){exit $LASTEXITCODE}
& "$WixBin/light.exe" -nologo -ext WixUIExtension -cultures:zh-CN -sval -pdbout "$build/Naiwa.wixpdb" -out "$out/Naiwa-Desktop-Pet-Windows-x64.msi" "$build/Naiwa.wixobj"
exit $LASTEXITCODE
