param([Parameter(Mandatory=$true)][string]$Exe)
$ErrorActionPreference='Stop'
$assembly=[Reflection.Assembly]::LoadFile((Resolve-Path -LiteralPath $Exe).Path)
$instance=[Reflection.BindingFlags]'Instance,NonPublic,Public'
$static=[Reflection.BindingFlags]'Static,NonPublic,Public'
$historyType=$assembly.GetType('ChatHistory',$true)
$agent=$assembly.GetType('PetAgent',$true)
$root=Join-Path ([IO.Path]::GetTempPath()) ('guashift-turns-'+[guid]::NewGuid())
function OpenHistory { $historyType.GetConstructor($instance,$null,[type[]]@([string]),$null).Invoke(@($root.psobject.BaseObject)) }
function ReadStore($method,[object[]]$arguments) {
    for($i=0;$i -lt $arguments.Length;$i++){if($null -ne $arguments[$i]){$arguments[$i]=$arguments[$i].psobject.BaseObject}}
    $historyType.GetMethod($method,$instance).Invoke($db,$arguments)
}
function Check($condition,$message) { if(!$condition){throw $message} }
$db=OpenHistory
try{
    $search=$agent.GetMethod('ExplicitBrowserSearch',$static).Invoke($null,@('用 Safari 搜一下 C++ & 测试'))
    ReadStore AppendOperation @('用 Safari 搜一下 C++ & 测试','本机显示的结果','Safari 搜索未完成。',$search)
    $db.Dispose();$db=OpenHistory
    $again=ReadStore LastSearch @('Firefox')
    Check ($again.Browser -ceq 'Firefox' -and $again.Value -ceq 'C++ & 测试') '搜索纠正丢失了目标或关键词'
    $window=$historyType.GetMethod('Context',$instance).Invoke($db,@())
    Check ($window.Count -eq 1 -and $window[0][0] -ceq '本机操作' -and $window[0][1] -ceq 'Safari 搜索未完成。') '操作摘要包含了本机正文或丢失了失败状态'
    ReadStore Select @('new-chat')
    Check ($null -eq (ReadStore LastSearch @('Edge'))) '跨聊天重用了搜索'
    Check ($null -eq (ReadStore LastReply @())) '新聊天读取到了旧回复'
    $long='开头'+('超长内容😀'*5000)+'结尾'
    ReadStore Append @('保留上下文',$long,$true)
    $window=$historyType.GetMethod('Context',$instance).Invoke($db,@())
    $turn=$window[0]
    Check ($turn[0].Length+$turn[1].Length -le 20000 -and $turn[1].StartsWith('开头') -and $turn[1].EndsWith('结尾') -and $turn[1].Contains('中间内容已省略')) '超长回复导致上下文断档或超限'
    Check ((ReadStore LastReply @()) -ceq $long) '历史原文被截断'
    $command=$agent.GetMethod('ExplicitBrowserSearch',$static).Invoke($null,@('用 Edge 搜一下绘图，然后打开计算器'))
    Check ($null -eq $command) '第二个操作被吞进搜索词'
    ReadStore Delete @('new-chat')
    $db.Dispose();$db=OpenHistory
    Check ((ReadStore RowCount @('new-chat')) -eq 0) '删除聊天后重启仍能查到原文'
    $linkText="主要结论`n`n来源（点击网址查看）`n[1] 参考资料`nhttps://example.org/a`n[2] 无效协议`nfile:///bad"
    $links=$agent.GetMethod('ArchivedLinks',$static).Invoke($null,@($linkText))
    Check ((@($links|ForEach-Object {$_}) -join ' ') -ceq 'https://example.org/a') '历史搜索结果未恢复有效来源'
    'PASS chat isolation, persisted corrections, operation receipts, bounded long replies and compound requests'
}finally{
    if($db){$db.Dispose()}
    $file=Join-Path $root 'chats.sqlite3'
    if([IO.File]::Exists($file)){[IO.File]::Delete($file)}
    [IO.Directory]::Delete($root)
}
