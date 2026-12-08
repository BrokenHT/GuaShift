using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using Windows.Foundation;
using Windows.Media;
using Windows.Media.Control;

enum MusicState { Absent, Playing, Paused }

sealed class MusicMonitor : IDisposable {
    static readonly string[] players={"kugou","kugou_1","kgmusic","cloudmusic","qqmusic","kuwo","kwmusic","spotify","foobar2000","musicbee","aimp","applemusic","tidal","dopamine","yesplaymusic","lx-music","listen1","wmplayer"};
    readonly Dictionary<int,Process> owners=new Dictionary<int,Process>();
    readonly HashSet<string> played=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    readonly Stopwatch clock=Stopwatch.StartNew();
    GlobalSystemMediaTransportControlsSessionManager manager;
    volatile bool closing;
    long retryManager,lastAudible=-10000;
    int emptySamples;
    static bool Player(string name){return Array.Exists(players,p=>string.Equals(p,name,StringComparison.OrdinalIgnoreCase));}
    static bool KnownSource(string source){return Array.Exists(players,p=>source.IndexOf(p,StringComparison.OrdinalIgnoreCase)>=0);}
    static T Result<T>(IAsyncOperation<T> task) {
        try {
            for(int i=0;i<35 && task.Status==AsyncStatus.Started;i++)Thread.Sleep(10);
            if(task.Status!=AsyncStatus.Completed)return default(T);
            return task.GetResults();
        } finally {if(task.Status!=AsyncStatus.Started)task.Close();else task.Cancel();}
    }
    // Remember only music sessions which have actually played since the pet started.
    public MusicState Sample(){
        var present=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        bool active=false, retained=false;
        long now=clock.ElapsedMilliseconds;
        try {
            if(manager==null && now>=retryManager){
                retryManager=now+5000;manager=Result(GlobalSystemMediaTransportControlsSessionManager.RequestAsync());
            }
            if(manager!=null)foreach(var session in manager.GetSessions()){
                var info=session.GetPlaybackInfo();
                if(info==null || info.PlaybackStatus==GlobalSystemMediaTransportControlsSessionPlaybackStatus.Closed)continue;
                string source=session.SourceAppUserModelId;
                bool running=info.PlaybackStatus==GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
                bool recognized=info.PlaybackType==MediaPlaybackType.Music || KnownSource(source);
                if(!recognized && info.PlaybackType!=MediaPlaybackType.Video && (running || played.Contains(source))){
                    var data=Result(session.TryGetMediaPropertiesAsync());
                    recognized=data!=null && (data.PlaybackType==MediaPlaybackType.Music || !String.IsNullOrWhiteSpace(data.Artist) || !String.IsNullOrWhiteSpace(data.AlbumTitle));
                }
                if(!recognized)continue;
                present.Add(source);
                if(running){played.Add(source);active=true;}
                if(played.Contains(source))retained=true;
            }
            played.IntersectWith(present);
        } catch(COMException){manager=null;retryManager=now+1500;}
        // Local players without media controls can still expose an output-session meter.
        var dead=new List<int>();
        foreach(var pair in owners)if(pair.Value.HasExited){pair.Value.Dispose();dead.Add(pair.Key);}
        foreach(int pid in dead)owners.Remove(pid);
        bool meter=false;
        try {
            AudioOutputs.Visit(delegate(int pid,IAudioMeterInformation level){
                Process process=null;
                try {
                    if(pid==0)return;
                    if(!owners.ContainsKey(pid)){
                        process=Process.GetProcessById(pid);
                        if(!Player(process.ProcessName))return;
                    }
                    float peak;level.GetPeakValue(out peak);
                    if(peak<=.00035f)return;
                    if(process!=null){owners.Add(pid,process);process=null;}
                    // An explicit pause has priority over a decaying hardware peak.
                    string name=owners[pid].ProcessName;
                    foreach(string id in present)if(id.IndexOf(name,StringComparison.OrdinalIgnoreCase)>=0)return;
                    meter=true;
                } catch(ArgumentException){}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}
                finally{if(process!=null)process.Dispose();}
            });
        } catch(COMException){}
        if(meter)lastAudible=now;
        if(owners.Count>0){
            retained=true;if(present.Count==0 && now-lastAudible<1400)active=true;
            if(meter)active=true;
        } else lastAudible=-10000;
        if(active || retained)emptySamples=0;else emptySamples++;
        if(active)return MusicState.Playing;
        if(retained)return MusicState.Paused;
        return emptySamples==1?lastState:MusicState.Absent;
    }
    MusicState lastState;
    public void Start(Action<MusicState> change) {
        var thread=new Thread(delegate(){
            try {
                while(!closing){
                    try {var state=Sample();if(state!=lastState){lastState=state;if(!closing)change(state);}}
                    catch(Exception){manager=null;}
                    for(int i=0;i<5 && !closing;i++)Thread.Sleep(80);
                }
            } finally {foreach(var p in owners.Values)p.Dispose();owners.Clear();}
        });thread.IsBackground=true;thread.Name="Music playback state";thread.SetApartmentState(ApartmentState.MTA);thread.Start();
    }
    public void Dispose(){closing=true;}
}

[ComImport,Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class DeviceEnumerator {}
[ComImport,Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator {void EnumAudioEndpoints(int flow,uint mask,out IMMDeviceCollection devices);}
[ComImport,Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceCollection {void GetCount(out uint count);void Item(uint index,out IMMDevice device);}
[ComImport,Guid("D666063F-1587-4E43-81F1-B948E807363F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice {void Activate(ref Guid id,uint context,IntPtr parameters,[MarshalAs(UnmanagedType.IUnknown)]out object result);}
[ComImport,Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionManager2 {void GetAudioSessionControl();void GetSimpleAudioVolume();void GetSessionEnumerator(out IAudioSessionEnumerator sessions);}
[ComImport,Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionEnumerator {void GetCount(out int n);void GetSession(int i,[MarshalAs(UnmanagedType.IUnknown)]out object session);}
[ComImport,Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionControl2 {void GetState(out int state);void GetDisplayName();void SetDisplayName();void GetIconPath();void SetIconPath();void GetGroupingParam();void SetGroupingParam();void RegisterAudioSessionNotification();void UnregisterAudioSessionNotification();void GetSessionIdentifier();void GetSessionInstanceIdentifier();void GetProcessId(out int pid);}
[ComImport,Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioMeterInformation {void GetPeakValue(out float peak);}
static class AudioOutputs {
    static void Release(object o){if(o!=null)Marshal.ReleaseComObject(o);}
    public static void Visit(Action<int,IAudioMeterInformation> visit){
        var enumerator=(IMMDeviceEnumerator)new DeviceEnumerator();IMMDeviceCollection devices=null;
        try{
            enumerator.EnumAudioEndpoints(0,1,out devices);
            uint n;devices.GetCount(out n);
            for(uint i=0;i<n;i++){
                IMMDevice device=null;object manager=null;IAudioSessionEnumerator sessions=null;
                try {
                    devices.Item(i,out device);Guid id=typeof(IAudioSessionManager2).GUID;
                    device.Activate(ref id,23,IntPtr.Zero,out manager);
                    ((IAudioSessionManager2)manager).GetSessionEnumerator(out sessions);
                    int count;sessions.GetCount(out count);
                    for(int j=0;j<count;j++){
                        object raw=null;
                        try{sessions.GetSession(j,out raw);var session=(IAudioSessionControl2)raw;int state;session.GetState(out state);
                            if(state==1){int pid;session.GetProcessId(out pid);visit(pid,(IAudioMeterInformation)session);}
                        }catch(COMException){}finally{Release(raw);}
                    }
                }catch(COMException){}finally{Release(sessions);Release(manager);Release(device);}
            }
        }finally{Release(devices);Release(enumerator);}
    }
}
