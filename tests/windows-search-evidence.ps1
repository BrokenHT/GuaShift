param([Parameter(Mandatory=$true)][string]$Exe)
$ErrorActionPreference='Stop'
$asm=[Reflection.Assembly]::LoadFile((Resolve-Path -LiteralPath $Exe).Path)
$web=$asm.GetType('WebResearch',$true)
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$lite=$web.GetMethod('LiteResults',$flags)
$html=@'
<a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2Fspec" class='result-link'>Atlas Q7 标准版</a>
<td class='result-snippet'>标准版续航 510 km，售价 18.8 万元。</td>
<a class='result-link' href="https://example.net/home">品牌商城</a>
<td class='result-snippet'>Atlas 提供多种商品。</td>
'@
$sources=$lite.Invoke($null,@($html))
if($sources.Count -ne 2 -or $sources[0].url -cne 'https://example.org/spec'){throw 'Secondary search parsing failed'}
$argsForRank=New-Object 'object[]' 3
$argsForRank[0]=$sources;$argsForRank[1]='Atlas Q7 2026款标准版';$argsForRank[2]=5
$ranked=$web.GetMethod('Ranked',$flags).Invoke($null,$argsForRank)
if($ranked.Length -ne 1 -or $ranked[0].id -ne 1 -or $ranked[0].title -notmatch 'Q7'){throw 'Unrelated generic brand result retained'}
$hasAnswer=$web.GetMethod('HasAnswer',$flags)
if($hasAnswer.Invoke($null,@("来源：`n[参数页](https://example.org/spec)"))){throw 'Link-only output accepted as an answer'}
if(!$hasAnswer.Invoke($null,@('标准版续航 510 km。[1]'))){throw 'Useful short answer rejected'}
'PASS result-page parsing, exact-model relevance and link-only answer detection'
