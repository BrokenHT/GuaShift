using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Media;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;

[assembly: AssemblyVersion("1.1.1.0")]
[assembly: AssemblyFileVersion("1.1.1.0")]

sealed partial class Frog : Window
{
    const int IdleDelay = 12000, TurnDuration = 450, Hold = 2200, StrokeDuration = 144;
    const int LaughFrames=155, LaughFps=30;
    readonly Image laughImage=new Image();
    readonly SoundPlayer laughVoice;
    readonly System.Windows.Forms.NotifyIcon tray;
    readonly System.Drawing.Icon trayIcon;
    readonly byte[] clickMask;
    long laughStart=-1;
    int laughFrame=-1;
    bool pendingClick, pressedCharacter, trayHidden, laughAudio=true;
    System.Windows.Point pressPoint;
    const int RepeatMin = 20000, RepeatMax = 40000;
    readonly Stopwatch clock = Stopwatch.StartNew();
    readonly Dictionary<string, BitmapImage> poses = new Dictionary<string, BitmapImage>();
    readonly Canvas stage = new Canvas();
    readonly Canvas frog = new Canvas();
    readonly Image face = new Image(), leftArm = new Image(), rightArm = new Image();
    sealed class Hand {
        public long Start = -1000;
        public int Finger, Queued = -1;
    }
    readonly Hand leftHand = new Hand(), rightHand = new Hand();
    readonly DispatcherTimer timer = new DispatcherTimer();
    readonly List<Pop> pops = new List<Pop>();
    readonly Random random = new Random();
    readonly SoundPlayer click;
    readonly string settings;
    long nextGlance, lastSound = -1000, nextBlink, blinkStart = -1000;
    bool sound = true, letters = true, alternate;
    double petScale=1;
    System.Drawing.Point? savedPosition;
    enum Glance { Waiting, Turning, Holding, Returning, Interrupted }
    Glance glance;
    long glanceStart;
    double turn, returnFrom;
    IntPtr packet;
    const int Capacity = 256;

    sealed class Pop { public Border Label; public long Birth; public double X, Y, Drift; }
    [StructLayout(LayoutKind.Sequential)]
    struct Device { public ushort Page, Usage; public uint Flags; public IntPtr Target; }
    [DllImport("user32", SetLastError=true)] static extern bool RegisterRawInputDevices(Device[] devices, uint count, uint size);
    [DllImport("user32")] static extern uint GetRawInputData(IntPtr input,uint command,IntPtr data,ref uint size,uint header);
    [DllImport("user32")] static extern short GetKeyState(int key);
    [DllImport("user32")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32")] static extern int GetWindowLong(IntPtr hwnd,int index);
    [DllImport("user32")] static extern int SetWindowLong(IntPtr hwnd,int index,int value);
    static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }
    readonly Queue<string> recentTiles=new Queue<string>();
    BitmapImage Tile(string name) {
        BitmapImage tile;
        if(poses.TryGetValue(name,out tile))return tile;
        tile=ReadFrame(name);
        if(name!="Lrest"&&name!="Rrest"&&name!="H0_0"){
            if(recentTiles.Count>=12)poses.Remove(recentTiles.Dequeue());
            recentTiles.Enqueue(name);
        }
        poses.Add(name,tile);return tile;
    }
    public Frog() : this(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"NaiwaKeyboardPet","preferences.txt")) {}
    internal Frog(string preferences) {
        settings=preferences;
        Title="奶蛙 · 键盘桌宠"; Width=280; Height=308;
        WindowStyle=WindowStyle.None; AllowsTransparency=true; Background=Brushes.Transparent;
        using(var stream=Resource("frog.png")){
            Icon=BitmapFrame.Create(stream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
            Icon.Freeze();
        }
        ShowInTaskbar=false; Topmost=true; ShowActivated=false; ResizeMode=ResizeMode.NoResize;
        WindowStartupLocation=WindowStartupLocation.Manual;
        var area=SystemParameters.WorkArea; Left=area.Right-Width-12; Top=area.Bottom-Height-5;
        try {
            if(File.Exists(settings)) { string[] opts=File.ReadAllLines(settings); sound=Array.IndexOf(opts,"mute")<0; letters=Array.IndexOf(opts,"hide-letters")<0; laughAudio=Array.IndexOf(opts,"mute-laugh")<0;
                foreach(string opt in opts){
                    double value;
                    if(opt.StartsWith("scale=") && double.TryParse(opt.Substring(6),System.Globalization.NumberStyles.Float,System.Globalization.CultureInfo.InvariantCulture,out value) && value>=.5 && value<=2)petScale=value;
                    if(opt.StartsWith("position=")){
                        var xy=opt.Substring(9).Split(',');int x,y;
                        if(xy.Length==2 && int.TryParse(xy[0],out x) && int.TryParse(xy[1],out y))savedPosition=new System.Drawing.Point(x,y);
                    }
                }
            }
        } catch(IOException) {} catch(UnauthorizedAccessException) {}
        click=new SoundPlayer(Resource("tap.wav")); click.Load();
        laughVoice=new SoundPlayer(Resource("step-laugh.wav"));laughVoice.Load();
        using(var stream=Resource("frog-hit.bin"))
        using(var reader=new BinaryReader(stream)) clickMask=reader.ReadBytes(400*440/8);
        stage.Width=frog.Width=Width; stage.Height=frog.Height=Height; stage.Children.Add(frog);
        Content=new Viewbox{Child=stage,Stretch=Stretch.Uniform};
        face.Source=Tile("H0_0");leftArm.Source=Tile("Lrest");rightArm.Source=Tile("Rrest");
        keyboardImage.Width=stage.Width;keyboardImage.Height=stage.Height;frog.Children.Add(keyboardImage);
        laughImage.Width=Width;laughImage.Height=Height;laughImage.Visibility=Visibility.Hidden;
        frog.Children.Add(laughImage);ComposeKeyboard();InitializeMusic();
        if(petScale!=1){Width=stage.Width*petScale;Height=stage.Height*petScale;Left=area.Right-Width-12;Top=area.Bottom-Height-5;}
        nextBlink=random.Next(2800,5600);
        frog.MouseRightButtonUp+=delegate(object sender,MouseButtonEventArgs e) {
            e.Handled=true;
            if(commandWindow==null)OpenCommand();else commandWindow.Close();
        };
        frog.MouseLeftButtonDown+=delegate(object sender,MouseButtonEventArgs e) {
            pressPoint=e.GetPosition(frog);pressedCharacter=HitCharacter(pressPoint);
            pendingClick=frog.CaptureMouse();e.Handled=true;
        };
        frog.MouseMove+=delegate(object sender,MouseEventArgs e) {
            if(!pendingClick || e.LeftButton!=MouseButtonState.Pressed)return;
            Vector distance=e.GetPosition(frog)-pressPoint;
            if(Math.Abs(distance.X)<SystemParameters.MinimumHorizontalDragDistance && Math.Abs(distance.Y)<SystemParameters.MinimumVerticalDragDistance)return;
            pendingClick=false;frog.ReleaseMouseCapture();DragMove();RememberPosition();SaveSettings();
        };
        frog.MouseLeftButtonUp+=delegate(object sender,MouseButtonEventArgs e) {
            if(!pendingClick)return;
            bool play=pressedCharacter && HitCharacter(e.GetPosition(frog));
            pendingClick=false;frog.ReleaseMouseCapture();e.Handled=true;
            if(play)StartLaugh(clock.ElapsedMilliseconds);
        };
        frog.LostMouseCapture+=delegate {pendingClick=false;};
        using(var stream=Resource("frog.ico"))
        using(var original=new System.Drawing.Icon(stream,32,32)) trayIcon=(System.Drawing.Icon)original.Clone();
        tray=new System.Windows.Forms.NotifyIcon {Text="奶蛙键盘桌宠",Icon=trayIcon};
        var trayMenu=new System.Windows.Forms.ContextMenuStrip();
        trayMenu.Items.Add("显示奶蛙",null,delegate {RestorePet();});
        trayMenu.Items.Add("和奶蛙说话…",null,delegate {OpenCommand();});
        trayMenu.Items.Add("AI 设置…",null,delegate {OpenAgentSettings();});
        trayMenu.Items.Add("最小化",null,delegate {HidePet();});
        trayMenu.Items.Add("调节奶蛙大小…",null,delegate {ShowSizeSlider();});
        trayMenu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
        var taps=AddTrayToggle(trayMenu,"敲击音",sound);
        taps.CheckedChanged+=delegate {sound=taps.Checked;if(!sound)click.Stop();SaveSettings();};
        var glyphs=AddTrayToggle(trayMenu,"弹出字母和数字",letters);
        glyphs.CheckedChanged+=delegate {letters=glyphs.Checked;if(!letters)ClearPops();SaveSettings();};
        var laughter=AddTrayToggle(trayMenu,"大笑音效",laughAudio);
        laughter.CheckedChanged+=delegate {laughAudio=laughter.Checked;if(!laughAudio && laughStart>=0)laughVoice.Stop();SaveSettings();};
        trayMenu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
        trayMenu.Items.Add("退出奶蛙",null,delegate {Close();});
        tray.ContextMenuStrip=trayMenu;tray.DoubleClick+=delegate {RestorePet();};
        StateChanged+=delegate {
            long now=clock.ElapsedMilliseconds;
            if(WindowState==WindowState.Minimized){HidePet();}
            else {nextGlance=now+IdleDelay;nextBlink=now+random.Next(2900,6100);Paint(now);}
        };
        timer.Interval=TimeSpan.FromMilliseconds(16); timer.Tick+=delegate { Paint(clock.ElapsedMilliseconds); };
        Loaded+=delegate { RestorePosition();WatchMusic();tray.Visible=true;long now=clock.ElapsedMilliseconds; nextGlance=now+IdleDelay; Paint(now); };
        Loaded+=delegate {RefreshReminders();};
        Closed+=delegate { if(reminderTimer!=null)reminderTimer.Stop();closingMusic=true;monitor.Dispose();timer.Stop(); if(sizePopup!=null)sizePopup.Close();tray.Visible=false;tray.Dispose();trayMenu.Dispose();trayIcon.Dispose();laughVoice.Dispose();click.Dispose(); if(packet!=IntPtr.Zero)Marshal.FreeHGlobal(packet); };
    }
    static System.Windows.Forms.ToolStripMenuItem AddTrayToggle(System.Windows.Forms.ContextMenuStrip menu,string label,bool enabled) {
        var item=new System.Windows.Forms.ToolStripMenuItem(label){Checked=enabled,CheckOnClick=true};
        menu.Items.Add(item);return item;
    }
    void HidePet() {
        if(commandWindow!=null)commandWindow.Close();
        while(recentTiles.Count>0)poses.Remove(recentTiles.Dequeue());
        if(visibleGesture!=null)ResetCommandPose(clock.ElapsedMilliseconds);
        trayHidden=true;ClearNotes();queuedLaugh=false;EndLaugh(clock.ElapsedMilliseconds);
        wearPosition=musicState==MusicState.Absent?0:Worn;wearFrame=-1;laughImage.Source=null;KeyboardVisible(true);
        ClearPops();timer.Stop();Hide();
    }
    void RestorePet() {
        if(!trayHidden)return;
        trayHidden=false;WindowState=WindowState.Normal;Show();
        long now=clock.ElapsedMilliseconds;nextGlance=now+IdleDelay;
        nextBlink=now+random.Next(2900,6100);Paint(now);
    }
    bool HitCharacter(System.Windows.Point p) {
        int x=(int)Math.Floor(p.X*400/frog.Width),y=(int)Math.Floor(p.Y*440/frog.Height);
        if(x<0 || x>=400 || y<0 || y>=440)return false;
        if(y<140){ // The head tile also contains all of the gaze poses.
            var tile=(BitmapSource)face.Source;
            var rgba=new FormatConvertedBitmap(tile,PixelFormats.Bgra32,null,0);
            var pixel=new byte[4];rgba.CopyPixels(new Int32Rect(x,y,1,1),pixel,4,0);
            return pixel[3]>96;
        }
        int i=y*400+x;return (clickMask[i>>3]&(1<<(i&7)))!=0;
    }
    void StartLaugh(long now) {
        if(laughStart>=0 || requestedGesture!=null || visibleGesture!=null || trayHidden || WindowState==WindowState.Minimized)return;
        if(ChangingHeadset){queuedLaugh=true;return;}
        ClearPops();leftHand.Start=rightHand.Start=-1000;leftHand.Queued=rightHand.Queued=-1;
        laughStart=now;laughFrame=-1;
        KeyboardVisible(false);
        laughImage.Visibility=Visibility.Visible;
        Paint(now);
        if(laughAudio)laughVoice.Play();
    }
    void EndLaugh(long now) {
        if(laughStart<0)return;
        laughVoice.Stop();laughStart=-1;laughFrame=-1;wearClock=now;
        laughImage.Source=null;laughImage.Visibility=Visibility.Hidden;
        KeyboardVisible(true);
        turn=0;glance=Glance.Waiting;nextGlance=now+IdleDelay;
        blinkStart=-1000;nextBlink=now+random.Next(2900,6100);
    }
    bool ShowLaugh(long now) {
        if(laughStart<0)return false;
        wearClock=now;long elapsed=Math.Max(0,now-laughStart);
        int frame=(int)(elapsed*LaughFps/1000);
        if(frame>=LaughFrames){EndLaugh(now);return false;}
        if(frame!=laughFrame){
            DrawSequenceFrame((wearPosition==Worn?"musicLaugh":"laugh")+frame.ToString("D3"));
            laughFrame=frame;
        }
        UpdateNotes(now,earAnchors[frame]);
        long next=((frame+1)*1000+LaughFps-1)/LaughFps;
        timer.Interval=TimeSpan.FromMilliseconds(Math.Max(1,next-elapsed));timer.Start();return true;
    }
    void SaveSettings() {
        try {
            var lines=new List<string>{sound?"sound":"mute",letters?"letters":"hide-letters",laughAudio?"laugh":"mute-laugh","scale="+petScale.ToString("R",System.Globalization.CultureInfo.InvariantCulture)};
            if(savedPosition.HasValue)lines.Add("position="+savedPosition.Value.X+","+savedPosition.Value.Y);
            Directory.CreateDirectory(Path.GetDirectoryName(settings));
            string tmp=settings+".tmp";
            File.WriteAllLines(tmp,lines);
            if(File.Exists(settings))File.Replace(tmp,settings,null);else File.Move(tmp,settings);
        }
        catch(IOException) {} catch(UnauthorizedAccessException) {}
    }
    [DllImport("user32")] static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int w,int h,uint flags);
    void RememberPosition(){
        var source=PresentationSource.FromVisual(this);
        if(source==null || WindowState==WindowState.Minimized)return;
        Point point=PointToScreen(new Point(0,0));
        if(originalPetTop.HasValue)point.Y+=(originalPetTop.Value-Top)*source.CompositionTarget.TransformToDevice.M22;
        savedPosition=new System.Drawing.Point((int)Math.Round(point.X),(int)Math.Round(point.Y));
    }
    void RestorePosition(){
        if(!savedPosition.HasValue)return;
        var size=PresentationSource.FromVisual(this).CompositionTarget.TransformToDevice.Transform(new Vector(Width,Height));
        var bounds=new System.Drawing.Rectangle(savedPosition.Value,new System.Drawing.Size((int)Math.Ceiling(size.X),(int)Math.Ceiling(size.Y)));
        var area=System.Windows.Forms.Screen.FromRectangle(bounds).WorkingArea;
        SetWindowPos(new WindowInteropHelper(this).Handle,IntPtr.Zero,Math.Max(area.Left,Math.Min(bounds.Left,area.Right-bounds.Width)),
            Math.Max(area.Top,Math.Min(bounds.Top,area.Bottom-bounds.Height)),0,0,0x15);
    }
    const string LoginEntry="NaiwaKeyboardPetAgentTrial",LoginRunKey=@"Software\Microsoft\Windows\CurrentVersion\Run",LoginAppKey=@"Software\NaiwaKeyboardPetAgentTrial";
    static bool SyncLoginEntry(string runKey,string appKey,string command,bool uninstall){
        using(var run=Registry.CurrentUser.CreateSubKey(runKey))
        using(var app=Registry.CurrentUser.CreateSubKey(appKey)){
            string current=run.GetValue(LoginEntry) as string;
            bool same=String.Equals(current,command,StringComparison.OrdinalIgnoreCase);
            if(uninstall){
                if(same){run.DeleteValue(LoginEntry,false);app.DeleteValue("LoginStartupInitialized",false);}
                return false;
            }
            bool firstRun=app.GetValue("LoginStartupInitialized")==null;
            if(current!=null && !same)run.SetValue(LoginEntry,command);
            if(firstRun)app.SetValue("LoginStartupInitialized",1);
            return run.GetValue(LoginEntry)!=null;
        }
    }
    void InitializeLoginStartup(string runKey,string appKey,string executable){
        var menu=tray.ContextMenuStrip;
        var item=new System.Windows.Forms.ToolStripMenuItem("开机自启动");
        menu.Items.Insert(menu.Items.Count-2,item);
        string command="\""+executable+"\"";
        try {
            item.Checked=SyncLoginEntry(runKey,appKey,command,false);
        } catch(System.Security.SecurityException){item.Enabled=false;}
          catch(UnauthorizedAccessException){item.Enabled=false;}
          catch(IOException){item.Enabled=false;}
        if(!item.Enabled)item.ToolTipText="Windows 未允许修改当前用户的启动项";
        item.Click+=delegate {
            try {
                using(var run=Registry.CurrentUser.CreateSubKey(runKey)){
                    if(item.Checked)run.DeleteValue(LoginEntry,false);else run.SetValue(LoginEntry,command);
                    item.Checked=run.GetValue(LoginEntry)!=null;
                }
            } catch(Exception error){
                if(!(error is UnauthorizedAccessException || error is System.Security.SecurityException || error is IOException))throw;
                MessageBox.Show(error.Message,"未能修改开机自启动");
            }
        };
    }
    protected override void OnSourceInitialized(EventArgs e) {
        base.OnSourceInitialized(e); IntPtr hwnd=new WindowInteropHelper(this).Handle;
        SetWindowLong(hwnd,-20,(GetWindowLong(hwnd,-20)&~0x00040000)|0x80|0x08000000);
        SetWindowLong(hwnd,-16,GetWindowLong(hwnd,-16)|0x00020000);
        HwndSource.FromHwnd(hwnd).AddHook(Message);
        packet=Marshal.AllocHGlobal(Capacity);
        var dev=new Device{Page=1,Usage=6,Flags=0x100,Target=hwnd};
        if(!RegisterRawInputDevices(new[]{dev},1,(uint)Marshal.SizeOf(typeof(Device))))
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    }
    static int NormalizeKeypad(int vk,int scan,int flags,bool numeric) {
        // Some keyboard drivers send the non-extended navigation VK for a keypad digit.
        if(!numeric || (flags&6)!=0 || !(vk==12 || (vk>=33 && vk<=40) || vk==45))return vk;
        const string layout="789 456 1230";
        int index=scan-0x47;
        if(index<0 || index>=layout.Length || layout[index]==' ')return vk;
        return 96+layout[index]-'0';
    }
    IntPtr Message(IntPtr hwnd,int msg,IntPtr wp,IntPtr lp,ref bool handled) {
        if(msg==0x21) { handled=true; return (IntPtr)3; } // MA_NOACTIVATE
        if(msg==0xff) {
            uint header=(uint)(8+IntPtr.Size*2), size=Capacity;
            uint got=GetRawInputData(lp,0x10000003,packet,ref size,header);
            if(got!=uint.MaxValue && got>=header+16 && Marshal.ReadInt32(packet)==1) {
                int offset=(int)header, flags=Marshal.ReadInt16(packet,offset+2);
                int vk=(ushort)Marshal.ReadInt16(packet,offset+6);
                if((flags&1)==0 && vk>0 && vk<255) {
                    int scan=(ushort)Marshal.ReadInt16(packet,offset);
                    bool numeric=(GetKeyState(0x90)&1)!=0 && (GetAsyncKeyState(16)&0x8000)==0;
                    OnPress(NormalizeKeypad(vk,scan,flags,numeric),clock.ElapsedMilliseconds);
                }
            }
        }
        return IntPtr.Zero;
    }
    static int FingerFor(char key) {
        if("1QAZ0P".IndexOf(key)>=0) return 3;
        if("2WSX9OL".IndexOf(key)>=0) return 2;
        if("3EDC8IK".IndexOf(key)>=0) return 1;
        return 0;
    }
    void OnPress(int vk,long now) {
        if((agentWindow!=null&&agentWindow.IsActive) || ChangingHeadset || laughStart>=0 || requestedGesture!=null || visibleGesture!=null || (commandWindow!=null&&commandWindow.IsActive) || trayHidden || WindowState==WindowState.Minimized)return;
        nextGlance=now+IdleDelay;
        if(turn>0 && glance!=Glance.Interrupted) {
            glance=Glance.Interrupted;returnFrom=turn;glanceStart=now;
        } else if(turn==0) glance=Glance.Waiting;
        char key=(char)vk, label='\0';
        bool left;
        int finger;
        if(vk>=96 && vk<=105) {
            int digit=vk-96;
            label=(char)('0'+digit);left=false;finger=digit==0?0:(digit-1)%3;
        } else if((vk>=48 && vk<=57)||(vk>=65 && vk<=90)) {
            left="12345QWERTASDFGZXCVB".IndexOf(key)>=0;finger=FingerFor(key);
            if(vk<=57) label=key;
            else {
                bool caps=(GetKeyState(20)&1)!=0,shift=(GetAsyncKeyState(16)&0x8000)!=0;
                label=caps^shift?key:char.ToLowerInvariant(key);
            }
        } else {alternate=!alternate;left=alternate;finger=0;}
        Hand h=left?leftHand:rightHand;
        if(now-h.Start>=StrokeDuration){h.Start=now;h.Finger=finger;h.Queued=-1;}
        else h.Queued=finger;
        if(letters && label!='\0') AddPop(label,now,left);
        if(sound && now-lastSound>=36) {click.Play();lastSound=now;}
        timer.Interval=TimeSpan.FromMilliseconds(16);timer.Start();
        Paint(now);
    }
    void AddPop(char c,long now,bool leftHand) {
        if(pops.Count>=8) {stage.Children.Remove(pops[0].Label);pops.RemoveAt(0);}
        var label=new TextBlock {Text=c.ToString(),Foreground=Brushes.Black,
            FontFamily=new FontFamily("Segoe UI"),FontSize=17,FontWeight=FontWeights.SemiBold,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
        var key=new Border {Child=label,Width=26,Height=27,CornerRadius=new CornerRadius(7),
            Background=Brushes.White,BorderThickness=new Thickness(1,1,1,2),
            BorderBrush=Brushes.Black,IsHitTestVisible=false};
        var pop=new Pop {Label=key,Birth=now,X=(leftHand?108:63)+random.Next(-8,9),Y=143,Drift=random.Next(-20,21)};
        stage.Children.Add(key);pops.Add(pop);
    }
    void ClearPops() {foreach(Pop p in pops) stage.Children.Remove(p.Label);pops.Clear();}
    bool UpdateHand(Hand hand,Image image,string side,long now) {
        if(now-hand.Start>=StrokeDuration && hand.Queued>=0) {
            hand.Start=now;hand.Finger=hand.Queued;hand.Queued=-1;
        }
        long elapsed=now-hand.Start;
        bool moving=elapsed>=0 && elapsed<StrokeDuration;
        string key=moving?side+hand.Finger+"_"+(1+elapsed/16):side+"rest";
        image.Source=Tile(key);
        return moving;
    }
    long UpdateGlance(long now) {
        long untilIdle=nextGlance-now;
        if(glance==Glance.Waiting && untilIdle<=0) {
            glance=Glance.Turning;glanceStart=now;
        }
        switch(glance) {
            case Glance.Waiting: return untilIdle;
            case Glance.Turning:
                turn=Math.Min(1,(now-glanceStart)/(double)TurnDuration);
                if(turn<1)return 16;
                glance=Glance.Holding;glanceStart=now;
                return Hold;
            case Glance.Holding:
                long remaining=Hold-(now-glanceStart);
                if(remaining>0)return remaining;
                glance=Glance.Returning;returnFrom=turn;glanceStart=now;
                return 16;
            case Glance.Returning:
            case Glance.Interrupted:
                bool interrupted=glance==Glance.Interrupted;
                turn=Math.Max(0,returnFrom-(now-glanceStart)/(interrupted?150.0:TurnDuration));
                if(turn>0)return 16;
                glance=Glance.Waiting;
                if(!interrupted) nextGlance=now+random.Next(RepeatMin,RepeatMax+1);
                return Math.Max(1,nextGlance-now);
            default:return long.MaxValue;
        }
    }
    void Paint(long now) {
        if(trayHidden || WindowState==WindowState.Minimized || ShowLaugh(now) || ShowWear(now) || ShowCommand(now))return;
        long gazeDelay=UpdateGlance(now);
        if(now>=nextBlink) {blinkStart=now;nextBlink=now+random.Next(2900,6100);}
        long age=now-blinkStart;
        bool blinking=age>=0 && age<205;
        double closure=blinking?Math.Min(1,Math.Min(age/72.0,(205-age)/108.0)):0;
        int blink=(int)Math.Round(5*closure), gaze=(int)Math.Round(10*turn);
        DrawMusicHead(gaze,blink,now);
        bool movingLeft=UpdateHand(leftHand,leftArm,"L",now);
        bool movingRight=UpdateHand(rightHand,rightArm,"R",now);
        ComposeKeyboard();
        for(int i=pops.Count-1;i>=0;i--) {
            var p=pops[i];double t=(now-p.Birth)/650.0;
            if(t>=1){stage.Children.Remove(p.Label);pops.RemoveAt(i);continue;}
            Canvas.SetLeft(p.Label,p.X+p.Drift*t);Canvas.SetTop(p.Label,p.Y-48*t-10*Math.Sin(Math.PI*t));
            p.Label.Opacity=Math.Min(1,(1-t)*3);
        }
        long delay=Math.Min(nextBlink-now,gazeDelay);
        if(wearPosition==Worn && musicState==MusicState.Playing)delay=Math.Min(33,delay);
        if(blinking || movingLeft || movingRight || pops.Count>0) delay=Math.Min(16,delay);
        timer.Interval=TimeSpan.FromMilliseconds(Math.Max(1,delay));timer.Start();
    }
    [STAThread] public static void Main(string[] args) {
        string executable=Assembly.GetExecutingAssembly().Location;
        if(args.Length==1 && (args[0]=="--install-login" || args[0]=="--remove-login")){
            try {SyncLoginEntry(LoginRunKey,LoginAppKey,"\""+executable+"\"",args[0]=="--remove-login");}
            catch(System.Security.SecurityException){Environment.ExitCode=1;}
            catch(UnauthorizedAccessException){Environment.ExitCode=1;}
            catch(IOException){Environment.ExitCode=1;}
            return;
        }
        bool first; using(var mutex=new Mutex(true,"Local\\NaiwaKeyboardPet",out first)) {
            if(!first)return;
            try {
                var application=new Application();var pet=new Frog();
                pet.InitializeLoginStartup(LoginRunKey,LoginAppKey,executable);
                application.Run(pet);
            }
            catch(Exception e){MessageBox.Show(e.Message,"奶蛙启动失败");}
        }
    }
}

