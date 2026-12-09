using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

static class DesktopCommands {
    internal enum Intent { Unknown, Open, Shutdown, Query }
    static readonly Regex open = new Regex(@"^(?:(?:打开|启动|运行)(?:一下)?\s*|(?:start|start-process)\s+)(?<app>.+)$", RegexOptions.CultureInvariant|RegexOptions.IgnoreCase);
    static readonly Dictionary<string,string> builtins = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase) {
        {"记事本","notepad.exe"},{"notepad","notepad.exe"},{"计算器","calc.exe"},{"calc","calc.exe"},
        {"画图","mspaint.exe"},{"资源管理器","explorer.exe"},{"文件资源管理器","explorer.exe"},
        {"任务管理器","taskmgr.exe"},{"电脑计算器","calc.exe"},{"字符映射表","charmap.exe"},
        {"控制面板","control.exe"},{"系统信息","msinfo32.exe"},{"系统版本","winver.exe"},{"远程桌面","mstsc.exe"}
    };
    static readonly Dictionary<string,string> aliases = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase) {
        {"谷歌浏览器","chrome"},{"谷歌","chrome"},{"Google Chrome","chrome"},{"微软浏览器","msedge"},
        {"Edge","msedge"},{"火狐","firefox"},{"微信","Weixin"},{"VSCode","Code"},{"Visual Studio Code","Code"},
        {"网易云音乐","cloudmusic"},{"Word","winword"},{"Excel","excel"},{"PowerPoint","powerpnt"}
    };
    static readonly Dictionary<string,string> places=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase){
        {"设置","ms-settings:"},{"系统设置","ms-settings:"},{"显示设置","ms-settings:display"},
        {"声音设置","ms-settings:sound"},{"蓝牙设置","ms-settings:bluetooth"},{"网络设置","ms-settings:network-status"},
        {"下载","shell:Downloads"},{"下载目录","shell:Downloads"},{"下载文件夹","shell:Downloads"},
        {"桌面","shell:Desktop"},{"桌面文件夹","shell:Desktop"},{"文档","shell:Personal"},{"文档文件夹","shell:Personal"},
        {"图片文件夹","shell:My Pictures"},{"回收站","shell:RecycleBinFolder"},{"此电脑","shell:MyComputerFolder"}
    };
    static readonly Dictionary<string,string> queries=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase){
        {"ipconfig","ip"},{"本机IP","ip"},{"查看IP","ip"},{"查看本机IP","ip"},{"查询本机IP","ip"},
        {"hostname","host"},{"查看计算机名","host"},{"电脑名","host"},{"whoami","user"},{"当前用户","user"},
        {"现在几点","time"},{"time /t","time"},{"今天几号","date"},{"date /t","date"},{"帮助","help"},{"help","help"}
    };
    internal static string Query(string kind){
        switch(kind){
            case "ip":
                var ips=NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up && n.NetworkInterfaceType!=NetworkInterfaceType.Loopback)
                    .SelectMany(n=>n.GetIPProperties().UnicastAddresses).Where(a=>a.Address.AddressFamily==AddressFamily.InterNetwork)
                    .Select(a=>a.Address.ToString()).Distinct().ToArray();
                return ips.Length==0?"当前没有活动的 IPv4 地址。":string.Join(" · ",ips);
            case "host":return Environment.MachineName;
            case "user":return Environment.UserDomainName+"\\"+Environment.UserName;
            case "time":return DateTime.Now.ToString("HH:mm:ss");
            case "date":return DateTime.Today.ToString("yyyy-MM-dd dddd");
            default:return PetAgent.Help;
        }
    }
    internal static Intent Parse(string input,out string app) {
        app=null;
        if(string.IsNullOrWhiteSpace(input)||input.Length>128)return Intent.Unknown;
        string s=input.Normalize(NormalizationForm.FormKC).Trim().TrimEnd('。','!','！').TrimEnd();
        s=Regex.Replace(s,@"^(?:奶蛙(?:[，,、 ]+)?\s*)?(?:麻烦|请)?\s*(?:帮我|给我)?\s*","");
        if(Regex.IsMatch(s,@"^(?:关机|关一下机|关闭(?:这台|我的)?(?:电脑|计算机)|把(?:这台|我的)?电脑关(?:掉|机)|shutdown(?:\.exe)?\s+/s(?:\s+/t\s+0)?)$",RegexOptions.IgnoreCase))return Intent.Shutdown;
        if(queries.TryGetValue(s,out app))return Intent.Query;
        Match m=open.Match(s);
        app=m.Success?m.Groups["app"].Value.Trim():s;
        string candidate=app.EndsWith(".exe",StringComparison.OrdinalIgnoreCase)?app:app+".exe";
        foreach(var item in builtins)if(string.Equals(item.Value,candidate,StringComparison.OrdinalIgnoreCase)){app=item.Key;return Intent.Open;}
        if(places.ContainsKey(app)||places.ContainsValue(app))return Intent.Open;
        if(!m.Success&&!builtins.ContainsKey(app)&&!aliases.ContainsKey(app))return Intent.Unknown;
        return app.Length>0 && app.Length<=96 && !Regex.IsMatch(app,@"[\x00-\x1f\\/:*?""<>|;&]") ? Intent.Open : Intent.Unknown;
    }
    static bool StartFile(string path) {
        using(var p=Process.Start(new ProcessStartInfo(path){UseShellExecute=true}))return true;
    }
    [DllImport("shlwapi.dll",CharSet=CharSet.Unicode)]
    static extern int AssocQueryString(uint flags,uint query,string association,string verb,StringBuilder result,ref uint length);
    static string RegisteredPath(string exe){
        string key=@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\"+exe;
        foreach(RegistryHive hive in new[]{RegistryHive.CurrentUser,RegistryHive.LocalMachine})
            foreach(RegistryView view in new[]{RegistryView.Registry64,RegistryView.Registry32})
                using(var baseKey=RegistryKey.OpenBaseKey(hive,view))
                using(var sub=baseKey.OpenSubKey(key)){
                    string path=sub==null?null:sub.GetValue(null) as string;
                    if(path!=null){
                        path=Environment.ExpandEnvironmentVariables(path.Trim().Trim('"'));
                        if(Path.IsPathRooted(path)&&File.Exists(path)&&string.Equals(Path.GetExtension(path),".exe",StringComparison.OrdinalIgnoreCase))
                            return path;
                    }
                }
        return null;
    }
    internal static bool OpenInBrowser(string browser,Uri url){
        string exe,relative;
        switch(browser){
            case "Safari":exe="Safari.exe";relative=@"Safari\Safari.exe";break;
            case "Chrome":exe="chrome.exe";relative=@"Google\Chrome\Application\chrome.exe";break;
            case "Edge":exe="msedge.exe";relative=@"Microsoft\Edge\Application\msedge.exe";break;
            case "Firefox":exe="firefox.exe";relative=@"Mozilla Firefox\firefox.exe";break;
            case "Brave":exe="brave.exe";relative=@"BraveSoftware\Brave-Browser\Application\brave.exe";break;
            default:return false;
        }
        string path=RegisteredPath(exe);
        if(path==null)foreach(var root in new[]{Environment.SpecialFolder.ProgramFiles,Environment.SpecialFolder.ProgramFilesX86,Environment.SpecialFolder.LocalApplicationData}){
            string folder=Environment.GetFolderPath(root);if(!Path.IsPathRooted(folder))continue;
            string candidate=Path.Combine(folder,relative);if(File.Exists(candidate)){path=candidate;break;}
        }
        if(path==null)return false;
        using(Process.Start(new ProcessStartInfo(path,"\""+url.AbsoluteUri+"\""){UseShellExecute=false}))return true;
    }
    internal static bool OpenApplication(string app) {
        string name;
        if(places.TryGetValue(app,out name))return StartFile(name);
        if(places.ContainsValue(app))return StartFile(app);
        if(app=="浏览器"||app=="默认浏览器"){
            var result=new StringBuilder(2048);uint length=(uint)result.Capacity;
            if(AssocQueryString(0x1000,2,"https","open",result,ref length)==0 && File.Exists(result.ToString()))
                return StartFile(result.ToString());
            return false;
        }
        if(builtins.TryGetValue(app,out name)) {
            string folder=name=="explorer.exe"?Environment.GetFolderPath(Environment.SpecialFolder.Windows):Environment.SystemDirectory;
            return StartFile(Path.Combine(folder,name));
        }
        if(!aliases.TryGetValue(app,out name)) name=app;
        if(Regex.IsMatch(name,@"^[\p{L}\p{N} ._+-]+$")) {
            string exe=name.EndsWith(".exe",StringComparison.OrdinalIgnoreCase)?name:name+".exe";
            string installed=RegisteredPath(exe);if(installed!=null)return StartFile(installed);
        }
        // Resolve display names against the same application catalogue as Start.
        // Invoke the registered item itself. User text is never a command line.
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application",true));
        dynamic folderApps=null,items=null;
        try {
            folderApps=shell.NameSpace("shell:AppsFolder");
            if(folderApps==null)return false;
            items=folderApps.Items();
            for(int i=0;i<(int)items.Count;i++){
                dynamic item=items.Item(i);
                if(item==null)continue;
                try {
                    string title=item.Name as string;
                    if(string.Equals(title,app,StringComparison.OrdinalIgnoreCase)||string.Equals(title,name,StringComparison.OrdinalIgnoreCase)){
                        item.InvokeVerb();return true;
                    }
                } finally {Marshal.ReleaseComObject(item);}
            }
            return false;
        } finally {
            if(items!=null)Marshal.ReleaseComObject(items);
            if(folderApps!=null)Marshal.ReleaseComObject(folderApps);
            Marshal.ReleaseComObject(shell);
        }
    }
    internal static bool Shutdown() {
        var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"shutdown.exe"),"/s /t 0"){
            UseShellExecute=false,CreateNoWindow=true
        };
        using(var process=Process.Start(start)){process.WaitForExit();return process.ExitCode==0;}
    }
}
