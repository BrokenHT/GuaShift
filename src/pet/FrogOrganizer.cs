using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Threading;

sealed partial class Frog {
    sealed class OrganizerItem {
        public int Id {get;set;}
        public string Text {get;set;}
        public long DueUtc {get;set;} // Zero identifies a to-do.
    }
    sealed class OrganizerData {
        public int NextId {get;set;}
        public List<OrganizerItem> Items {get;set;}
        public OrganizerData(){NextId=1;Items=new List<OrganizerItem>();}
    }
    DispatcherTimer reminderTimer;
    string OrganizerFile {get{return Path.Combine(Path.GetDirectoryName(settings),"organizer.json");}}
    OrganizerData LoadOrganizer(){
        if(!File.Exists(OrganizerFile))return new OrganizerData();
        string json=File.ReadAllText(OrganizerFile);
        OrganizerData data;
        const string invalid="提醒和待办记录格式异常，无法读写。原记录已保留。";
        try{data=new JavaScriptSerializer().Deserialize<OrganizerData>(json);}
        catch(ArgumentException){throw new FormatException(invalid);}
        catch(InvalidOperationException){throw new FormatException(invalid);}
        if(data==null||data.Items==null||data.NextId<1||data.Items.Any(i=>i==null||i.Id<1||i.Id>=data.NextId||i.Text==null||i.DueUtc<0||i.DueUtc>DateTime.MaxValue.Ticks))
            throw new FormatException(invalid);
        return data;
    }
    void SaveOrganizer(OrganizerData data){
        string file=OrganizerFile;
        Directory.CreateDirectory(Path.GetDirectoryName(file));
        string tmp=file+"."+Guid.NewGuid().ToString("N");
        try{
            File.WriteAllText(tmp,new JavaScriptSerializer().Serialize(data));
            if(File.Exists(file))File.Replace(tmp,file,null);else File.Move(tmp,file);
        }finally{if(File.Exists(tmp))File.Delete(tmp);}
    }
    void ArmReminder(double seconds){
        if(reminderTimer==null){
            reminderTimer=new DispatcherTimer();
            reminderTimer.Tick+=delegate{RefreshReminders();};
        }
        reminderTimer.Interval=TimeSpan.FromSeconds(Math.Max(.25,Math.Min(60,seconds)));
        reminderTimer.Start();
    }
    void RefreshReminders(){
        if(reminderTimer!=null)reminderTimer.Stop();
        try{
            var data=LoadOrganizer();long now=DateTime.UtcNow.Ticks;
            var due=data.Items.Where(item=>item.DueUtc>0&&item.DueUtc<=now).ToArray();
            if(due.Length>0){
                string message=string.Join("\n",due.Select(item=>item.Text));
                tray.ShowBalloonTip(10000,"奶蛙提醒你",message.Length>240?message.Substring(0,239)+"…":message,System.Windows.Forms.ToolTipIcon.Info);
                if(commandWindow!=null&&!checking&&!awaitingPower&&!powerCommitted)SetAgentAnswer("奶蛙提醒你："+message);
                data.Items.RemoveAll(item=>item.DueUtc>0&&item.DueUtc<=now);SaveOrganizer(data);
            }
            var next=data.Items.Where(item=>item.DueUtc>0).Select(item=>item.DueUtc).DefaultIfEmpty(0).Min();
            if(next>0)ArmReminder(TimeSpan.FromTicks(next-now).TotalSeconds);
        }catch(IOException){ArmReminder(60);}catch(UnauthorizedAccessException){}catch(ArgumentException){}catch(InvalidOperationException){}catch(FormatException){}
    }
    string Organize(DesktopAction action){
        var data=LoadOrganizer();bool reminder=action.Id.StartsWith("remind_",StringComparison.Ordinal);
        string kind=reminder?"提醒":"待办";
        if(action.Id.EndsWith("_list",StringComparison.Ordinal)){
            var entries=data.Items.Where(item=>(item.DueUtc>0)==reminder).OrderBy(item=>item.DueUtc).ThenBy(item=>item.Id);
            var lines=entries.Take(30).Select(item=>"#"+item.Id+" "+(reminder?new DateTime(item.DueUtc,DateTimeKind.Utc).ToLocalTime().ToString("MM-dd HH:mm")+" ":"")+item.Text).ToList();
            if(entries.Skip(30).Any())lines.Add("当前显示前 30 项。");
            return lines.Count==0?"没有未完成的"+kind+"。":string.Join("\n",lines);
        }
        if(action.Id.EndsWith("_add",StringComparison.Ordinal)){
            long due=reminder?(action.DueLocal.HasValue?action.DueLocal.Value.ToUniversalTime():DateTime.UtcNow.AddMinutes(action.Minutes)).Ticks:0;
            var item=new OrganizerItem{Id=data.NextId++,Text=action.Value,DueUtc=due};
            data.Items.Add(item);SaveOrganizer(data);if(reminder)RefreshReminders();
            return "已添加"+kind+" #"+item.Id+"："+item.Text+(reminder?"（"+(action.DueLocal.HasValue?action.DueLocal.Value.ToString("yyyy-MM-dd HH:mm"):action.Minutes+" 分钟后")+"）":"");
        }
        int id=int.Parse(action.Value,CultureInfo.InvariantCulture);
        if(data.Items.RemoveAll(item=>item.Id==id&&(item.DueUtc>0)==reminder)==0)throw new ArgumentException("找不到"+kind+" #"+id+"。");
        SaveOrganizer(data);if(reminder)RefreshReminders();return (reminder?"已取消提醒":"已完成待办")+" #"+id+"。";
    }
    string DesktopUtility(DesktopAction action){
        switch(action.Id){
            case "clipboard_copy": Clipboard.SetText(action.Value);return "已复制到剪贴板。";
            case "clipboard_show":
                if(!Clipboard.ContainsText())return "剪贴板里没有文字。";
                var clip=Clipboard.GetText();return clip.Length<=2048?clip:clip.Substring(0,2048)+"\n（仅显示前 2048 字）";
            case "system_info":return "Windows "+(Environment.Is64BitOperatingSystem?"64":"32")+" 位 · "+Environment.ProcessorCount+" 个逻辑处理器";
            case "disk":
                var drives=DriveInfo.GetDrives().Where(d=>d.DriveType==DriveType.Fixed&&d.IsReady);
                return string.Join("\n",drives.Select(d=>string.Format("{0} 剩余 {1:F1} / {2:F1} GiB",d.Name,d.AvailableFreeSpace/1073741824d,d.TotalSize/1073741824d)));
            default:return Organize(action);
        }
    }
}
