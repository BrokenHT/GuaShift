param([string]$Destination = "$PSScriptRoot\..\..\outputs\奶蛙键盘桌宠.exe")
$ErrorActionPreference='Stop'
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Destination))) | Out-Null
$framework='C:\Windows\Microsoft.NET\Framework64\v4.0.30319'
$refs=@('WindowsBase','PresentationCore','PresentationFramework') | ForEach-Object { "/reference:$framework\WPF\$_.dll" }
$assets=Get-ChildItem "$PSScriptRoot\tiles/*.png" | Where-Object BaseName -Match '^(H([0-9]|10)_[0-5]|[LR]rest|[LR][0-3]_[1-9])$' | ForEach-Object { "/resource:$($_.FullName),$($_.Name)" }
if($assets.Count -ne 140){throw 'Missing animation frames'}
& python "$PSScriptRoot/pack_command_frames.py"
if($LASTEXITCODE){throw 'Could not pack command animation'}
$laugh=0..154 | ForEach-Object {
    $n='{0:D3}' -f $_
    $file=Get-Item -LiteralPath "$PSScriptRoot/command-packed/laugh$n.frame"
    "/resource:$($file.FullName),laugh$n.frame"
}
$musicRefs=@('System.Runtime','System.Runtime.InteropServices.WindowsRuntime','System.Threading.Tasks','System.Collections') | ForEach-Object {
    '/reference:'+(Get-ChildItem "$env:WINDIR/Microsoft.NET/assembly/GAC_MSIL/$_" -Recurse -Filter "$_.dll" | Select-Object -First 1).FullName
}
$musicRefs+=@("/reference:$framework\System.Runtime.WindowsRuntime.dll","/reference:$env:WINDIR\System32\WinMetadata\Windows.Foundation.winmd","/reference:$env:WINDIR\System32\WinMetadata\Windows.Media.winmd")
$musicFrames=@(
    foreach($i in 0..83){$n='wear{0:D2}' -f $i;"/resource:$PSScriptRoot\command-packed\$n.frame,$n.frame"}
    foreach($i in 0..154){$n='{0:D3}' -f $i;"/resource:$PSScriptRoot\command-packed\musicLaugh$n.frame,musicLaugh$n.frame"}
    foreach($g in 0..15){foreach($b in 0..5){$n="musicH${g}_$b";"/resource:$PSScriptRoot\upright-heads\$n.png,$n.png"}}
    "/resource:$PSScriptRoot\music-anchors.txt,music-anchors.txt"
)
$commandFrames=@(
    foreach($prefix in 'cmd','cmdMusic'){
        foreach($pose in 'think','ok','sad','release'){
            $last=if($pose -eq 'think'){11}elseif($pose -eq 'sad'){38}elseif($pose -eq 'release'){15}else{9}
            foreach($frame in 1..$last){
                $name="$prefix$pose$frame.frame"
                $file=Get-Item -LiteralPath "$PSScriptRoot/command-packed/$name"
                "/resource:$($file.FullName),$name"
            }
        }
    }
)
$options=@('/nologo','/target:winexe','/platform:x64','/optimize+',"/win32icon:$PSScriptRoot\frog.ico",'/reference:System.Drawing.dll','/reference:System.Windows.Forms.dll',"/out:$Destination") + $refs + "/reference:$framework\System.Xaml.dll" + $assets + $laugh + $musicRefs + $musicFrames + $commandFrames + @("/reference:Microsoft.CSharp.dll","$PSScriptRoot\DesktopCommands.cs","$PSScriptRoot\CommandShortcuts.cs","$PSScriptRoot\FrogCommands.cs","/resource:$PSScriptRoot\frog.png,frog.png","/resource:$PSScriptRoot\frog.ico,frog.ico","/resource:$PSScriptRoot\frog-hit.bin,frog-hit.bin","/resource:$PSScriptRoot\step-laugh.wav,step-laugh.wav","/resource:$PSScriptRoot\tap.wav,tap.wav","$PSScriptRoot\Frog.cs","$PSScriptRoot\FrogMusic.cs","$PSScriptRoot\MusicMonitor.cs")
$options+=@("$PSScriptRoot\FrogSize.cs","/resource:$PSScriptRoot\command-ears.txt,command-ears.txt")
$options+="$PSScriptRoot\FrogKeyboard.cs"
$options+="$PSScriptRoot\FrogOrganizer.cs"
$options+="$PSScriptRoot\CityWeather.cs"
$options+=@("$PSScriptRoot\WebResearch.cs","$PSScriptRoot\ChatHistory.cs","$PSScriptRoot\FrogHistory.cs")
$options+=@("$PSScriptRoot\PetAgent.cs","$PSScriptRoot\FrogAgent.cs","/resource:$PSScriptRoot\agent-catalog.json,agent-catalog.json","/reference:System.Net.Http.dll","/reference:System.Security.dll","/reference:System.Web.Extensions.dll")
$response=[IO.Path]::GetTempFileName()
try {
    $lines=@($options | ForEach-Object {'"'+$_+'"'})
    [IO.File]::WriteAllLines($response,[string[]]$lines,[Text.UTF8Encoding]::new($true))
    & "$framework\csc.exe" "@$response"
    $code=$LASTEXITCODE
} finally {Remove-Item -LiteralPath $response}
exit $code
