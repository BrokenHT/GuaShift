param([Parameter(Mandatory=$true)][string]$Exe)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,System.Windows.Forms
$asm=[Reflection.Assembly]::LoadFile((Resolve-Path -LiteralPath $Exe).Path)
$type=$asm.GetType('Frog')
$instance=[Reflection.BindingFlags]'Instance,NonPublic,Public'
$static=[Reflection.BindingFlags]'Static,NonPublic,Public'
$dir=Join-Path ([IO.Path]::GetTempPath()) ('naiwa-workflows-'+[guid]::NewGuid())
$file=Join-Path $dir 'preferences.txt'
function NewPet {$type.GetConstructor($instance,$null,[type[]]@([string]),$null).Invoke(@($file.psobject.BaseObject))}
function Field($name){$type.GetField($name,$instance).GetValue($pet)}
function InvokePet($name,[object[]]$values){$type.GetMethod($name,$instance).Invoke($pet,$values)}
function Query($q){(Field instruction).Text=$q;InvokePet SubmitCommand @();(Field answerText).Text}
function Expect($condition,$msg){if(!$condition){throw $msg}}
$pet=NewPet
try {
    $pet.Show();InvokePet OpenAgentSettings @()
    $settingsWindow=Field agentWindow
    $null=$settingsWindow.Activate()
    [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::Background)
    Expect $settingsWindow.IsActive 'Could not focus settings for keyboard test'
    InvokePet OnPress @([int]65,[long]1000)
    Expect ((Field pops).Count -eq 0) 'Settings keystroke appeared on desktop'
    $settingsWindow.Close()
    InvokePet OpenCommand @()
    Expect ((Query '半小时后提醒我下载计划书') -match '已添加提醒 #1') 'Offline relative reminder'
    $row=(Get-Content (Join-Path $dir 'organizer.json') -Raw -Encoding UTF8|ConvertFrom-Json).Items[0]
    $minutes=([datetime]::new($row.DueUtc,[DateTimeKind]::Utc)-[datetime]::UtcNow).TotalMinutes
    Expect ($minutes -gt 29 -and $minutes -le 30 -and $row.Text -ceq '下载计划书') 'Wrong due time or task'
    Expect ((Query '取消刚才的提醒') -match '已取消提醒 #1') 'Follow-up could not use receipt'
    Expect ((Query '取消刚才的提醒') -match '哪条提醒') 'Cancellation reused a stale receipt'
    Expect ((Query '请查看提醒列表') -match '没有未完成的提醒') 'Reminder was not cancelled'
    Expect ((Query '每天十点提醒我喝水') -match '一次性提醒') 'Recurring reminder silently downgraded'
    Expect ((Query '添加待办：交稿') -match '已添加待办 #2') 'Offline add'
    Expect ((Query '看看我的待办列表') -match '#2 交稿') 'Offline list'
    Expect ((Query '完成待办 #2') -match '已完成待办 #2') 'Offline completion'
    Expect ((Query '完成待办 #2') -match '找不到待办 #2') 'Duplicate completion'
    $agent=$asm.GetType('PetAgent')
    $fixed=[datetime]::SpecifyKind([datetime]'2026-12-31 17:00',[DateTimeKind]::Local)
    $argv=[object[]]@('今晚十二点提醒我交稿',$fixed,$null)
    $action=$agent.GetMethod('ClockReminder',$static).Invoke($null,$argv)
    Expect ($action.DueLocal.ToString('yyyy-MM-dd HH:mm') -eq '2027-01-01 00:00') 'Midnight rollover'
    Expect ($null -eq $agent.GetMethod('DirectResearch',$static).Invoke($null,@('联网搜索这款车的续航'))) 'Search discarded contextual reference'
    $check=$asm.GetType('WebResearch').GetMethod('ValidSummary',$static)
    Expect (!$check.Invoke($null,@('请查看以下链接：https://example.org',1))) 'Link filler accepted'
    Expect (!$check.Invoke($null,@('续航为 500 km [9]。',1))) 'Invalid source accepted'
    Expect ($check.Invoke($null,@('续航为 500 km [1]。',1))) 'Valid source rejected'
    $store=Join-Path $dir 'organizer.json'
    $broken='{"NextId":2,"Items":null}'
    [IO.File]::WriteAllText($store,$broken)
    Expect ((Query '半小时后提醒我喝水') -match '格式异常') 'Corrupt records reported success'
    Expect ([IO.File]::ReadAllText($store) -ceq $broken) 'Corrupt records overwritten'
    (Field commandWindow).Close()
    InvokePet SetPetScale @([double]1.25)
    InvokePet SaveSettings @()
    $pet.Close();$pet=NewPet
    Expect ((Field petScale) -eq 1.25) 'Scale not persisted'
    $pet.Show();InvokePet HidePet @()
    Expect (!(Field timer).IsEnabled -and (Field trayHidden)) 'Hidden animation timer running'
    InvokePet RestorePet @();Expect ($pet.IsVisible -and !(Field trayHidden)) 'Tray restore'
    'PASS local organizer lifecycle, midnight, receipts, evidence validation, scale persistence, hide/restore'
} finally {
    if(Field commandWindow){(Field commandWindow).Close()}
    $pet.Close()
    if([IO.Directory]::Exists($dir)){foreach($f in [IO.Directory]::GetFiles($dir)){[IO.File]::Delete($f)};[IO.Directory]::Delete($dir)}
}
