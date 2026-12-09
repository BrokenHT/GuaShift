using System;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.IO;
using System.IO.Compression;

sealed partial class Frog {
    // Redrawn from the app mark at button scale. WPF rasterizes these curves
    // directly at the monitor DPI, including the eye and hand silhouettes.
    static DrawingImage CreateSendIcon(){
        var black=Brushes.Black;
        var gold=new SolidColorBrush(Color.FromRgb(255,218,62));
        var pear=new SolidColorBrush(Color.FromRgb(167,212,99));
        var hand=new SolidColorBrush(Color.FromRgb(148,110,68));
        var art=new DrawingGroup();
        using(var dc=art.Open()){
            dc.DrawGeometry(black,null,Geometry.Parse("M 23,3 Q 31,-1 37,5 C 48,1 57,11 55,22 C 62,31 59,44 49,48 C 46,60 32,64 23,56 C 12,59 3,49 5,38 C -3,30 0,16 12,12 Q 15,5 23,3 Z"));
            dc.DrawGeometry(gold,null,Geometry.Parse("M 14,21 L 14,16 C 16,6 26,1 33,7 L 22,13 Q 17,16 14,21 Z M 33,10 C 44,2 53,11 52,20 L 42,14 Q 38,11 33,10 Z M 43,19 L 50,23 C 60,29 55,41 49,44 L 49,30 Q 45,26 43,19 Z M 46,31 L 46,44 C 46,54 35,61 27,55 L 39,48 Q 41,47 41,44 L 41,36 Q 41,34 39,35 L 30,41 L 29,33 Q 27,29 22,34 L 19,31 L 16,32 L 15,29 L 15,24 C 17,15 27,10 35,13 Q 40,15 42,22 Z M 11,16 L 11,29 Q 11,31 14,33 Q 20,36 17,40 L 9,35 C 1,30 4,20 11,16 Z M 9,39 L 17,45 Q 21,49 25,46 L 37,39 L 37,44 L 25,51 C 17,56 7,50 9,39 Z"));
            dc.DrawGeometry(hand,null,Geometry.Parse("M 18,42 Q 20,39 18,35 Q 18,32 20,34 L 22,36 L 27,33 Q 30,32 28,35 L 25,37 Q 30,35 29,38 L 26,40 Q 30,38 29,41 L 25,44 Q 21,47 18,43 Z"));
            dc.DrawGeometry(black,null,Geometry.Parse("M 24,30 Q 28,28 32,28 L 32,29.3 L 24,31 Z"));
            foreach(var eye in new[]{new Point(20,25),new Point(34.5,20.6)}){
                double r=eye.X<25?3.9:4.6;
                dc.DrawEllipse(black,null,eye,r,r+.25);
                dc.DrawEllipse(pear,null,eye,r-.78,r-.52);
                dc.DrawEllipse(black,null,eye,r*.53,r*.58);
            }
        }
        var image=new DrawingImage(art);image.Freeze();return image;
    }
    static readonly Lazy<DrawingImage> sendIcon=new Lazy<DrawingImage>(CreateSendIcon);
    Window commandWindow;
    TextBox instruction;
    TextBlock reply;
    Button send,confirmPower,cancelPower;
    CommandShortcuts shortcuts;
    string shortcutsPath=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"NaiwaKeyboardPet","shortcuts.tsv");
    double? originalPetTop;
    bool placingCommand;
    bool checking,awaitingPower,powerCommitted;
    Func<string,bool> openApp=DesktopCommands.OpenApplication;
    Func<bool> powerOff=DesktopCommands.Shutdown;
    string requestedGesture,visibleGesture,commandFrame;
    double gestureStep;
    long gestureClock,fullPoseSince=-1;
    bool finishedExhale;
    void DrawSequenceFrame(string name) {
        const int width=400,height=440,stride=width*4;
        using(var frame=new DeflateStream(Resource(name+".frame"),CompressionMode.Decompress)){
            keyboardBitmap.Lock();
            try {
                if(keyboardBitmap.BackBufferStride!=stride)throw new InvalidOperationException("Unexpected frame stride");
                for(int used=0;used<stride*height;){
                    int count=frame.Read(tilePixels,0,Math.Min(tilePixels.Length,stride*height-used));
                    if(count==0)throw new EndOfStreamException(name);
                    System.Runtime.InteropServices.Marshal.Copy(tilePixels,0,IntPtr.Add(keyboardBitmap.BackBuffer,used),count);
                    used+=count;
                }
                keyboardBitmap.AddDirtyRect(new Int32Rect(0,0,width,height));
            } finally {keyboardBitmap.Unlock();}
        }
        lastHead=lastLeft=lastRight=null;
        laughImage.Source=keyboardBitmap;
    }

    void Gesture(string name) {
        if(name=="think" && requestedGesture==name)return;
        requestedGesture=name;fullPoseSince=-1;
        long now=clock.ElapsedMilliseconds;
        if(visibleGesture==null)gestureClock=now;
        ClearPops();ClearNotes();
        Paint(now);
    }
    void ResetCommandPose(long now) {
        requestedGesture=visibleGesture=commandFrame=null;
        gestureStep=0;fullPoseSince=-1;
        laughImage.Source=null;KeyboardVisible(true);
        nextGlance=now+IdleDelay;nextBlink=now+2300;
        glance=Glance.Waiting;turn=0;lastBeat=now;
    }
    bool ShowCommand(long now) {
        if(visibleGesture==null&&requestedGesture==null)return false;
        double elapsed=Math.Max(0,Math.Min(100,now-gestureClock));gestureClock=now;
        if(visibleGesture=="think" && requestedGesture=="sad"){
            // A quick submission can arrive while the hand is still lifting.
            gestureStep=Math.Min(9,gestureStep+elapsed/30);
            if(gestureStep==9){visibleGesture="release";gestureStep=0;}
        }else if(visibleGesture=="sad" && requestedGesture=="think" && gestureStep==9){
            int sigh=commandFrame==null?0:commandFrame.EndsWith("12")?3:commandFrame.EndsWith("11")?2:commandFrame.EndsWith("10")?1:0;
            visibleGesture="release";gestureStep=16+sigh;
        }else if(visibleGesture=="release"){
            bool resumeThinking=requestedGesture=="think" || requestedGesture=="ok";
            gestureStep+=(resumeThinking?-1:1)*elapsed/38;
            if((resumeThinking && gestureStep<=0) || (!resumeThinking && gestureStep>=16)){
                visibleGesture=resumeThinking?"think":"sad";gestureStep=9;
                fullPoseSince=now;finishedExhale=false;
            }
        }else if(visibleGesture!=requestedGesture && visibleGesture!=null) {
            gestureStep=Math.Max(0,gestureStep-elapsed/(visibleGesture=="sad" && requestedGesture==null?76:32));
            if(gestureStep==0)visibleGesture=null;
        }
        if(visibleGesture==null){
            if(requestedGesture==null){ResetCommandPose(now);return false;}
            visibleGesture=requestedGesture;fullPoseSince=-1;finishedExhale=false;
        }
        if(visibleGesture==requestedGesture)gestureStep=Math.Min(9,gestureStep+elapsed/(visibleGesture=="sad"?72:45));
        int frame=Math.Max(1,(int)Math.Round(gestureStep));
        if(visibleGesture=="release")frame=Math.Min(15,frame);
        if(gestureStep==9 && visibleGesture==requestedGesture){
            if(fullPoseSince<0)fullPoseSince=now;
            long age=now-fullPoseSince;
            if(visibleGesture=="think"){
                long blink=age%3300;
                if(blink>=2840 && blink<3040)frame=blink<2890||blink>=2990?10:11;
            } else if(visibleGesture=="sad"){
                frame=age<250?9:age<400?10:age<580?11:12;
                finishedExhale=frame==12;
                if(age>=2150)requestedGesture=null;
            } else if(powerCommitted && age>=700){
                powerCommitted=false;ExecutePower();
            } else if(age>=1450)requestedGesture=null;
        }
        if(visibleGesture=="sad" && gestureStep<9){
            bool returning=requestedGesture!="sad" && finishedExhale;
            int half=Math.Max(1,(int)Math.Round(2*gestureStep));
            if(half>=18)frame=returning?12:9;
            else if((half&1)!=0)frame=(returning?30:21)+half/2;
            else frame=(returning?12:0)+half/2;
        }
        string pose=visibleGesture;
        if(pose=="release" && gestureStep>=16){
            pose="sad";frame=9+Math.Min(3,(int)Math.Round(gestureStep-16));
        }
        string key="cmd"+(wearPosition==Worn?"Music":"")+pose+frame;
        if(commandFrame!=key||laughImage.Source==null||laughImage.Visibility!=Visibility.Visible){
            KeyboardVisible(false);DrawSequenceFrame(key);commandFrame=key;
        }
        Point ear;
        if(wearPosition==Worn && musicState==MusicState.Playing && commandEars.TryGetValue(pose+frame,out ear))UpdateNotes(now,ear);
        long delay=32;
        if(gestureStep==9&&requestedGesture==visibleGesture&&fullPoseSince>=0){
            long age=now-fullPoseSince;
            if(visibleGesture=="think"){
                long phase=age%3300;
                delay=(phase<2840?2840:phase<2890?2890:phase<2990?2990:phase<3040?3040:6140)-phase;
            }else if(visibleGesture=="sad"){
                delay=(age<250?250:age<400?400:age<580?580:2150)-age;
            }else delay=(powerCommitted?700:1450)-age;
        }
        if(wearPosition==Worn && musicState==MusicState.Playing)delay=Math.Min(33,delay);
        timer.Interval=TimeSpan.FromMilliseconds(Math.Max(1,delay));timer.Start();return true;
    }
    void PlaceCommandWindow(Window w) {
        if(placingCommand)return;
        placingCommand=true;
        try {
            var hwnd=new WindowInteropHelper(this).Handle;
            var area=System.Windows.Forms.Screen.FromHandle(hwnd).WorkingArea;
            var transform=PresentationSource.FromVisual(this).CompositionTarget.TransformFromDevice;
            Point tl=transform.Transform(new Point(area.Left,area.Top)),br=transform.Transform(new Point(area.Right,area.Bottom));
            w.Left=Math.Max(tl.X,Math.Min(br.X-w.Width,Left+(Width-w.Width)/2));
            double maxPetTop=br.Y-Height-w.Height-6;
            double targetTop=Math.Min(originalPetTop??Top,maxPetTop);
            if(Math.Abs(Top-targetTop)>0.5){
                if(!originalPetTop.HasValue)originalPetTop=Top;
                Top=targetTop;
            }
            w.Top=Math.Max(tl.Y,Math.Min(br.Y-w.Height,Top+Height+6));
        } finally {placingCommand=false;}
        PlaceBubble();
    }
    void OpenCommand() {
        RestorePet();
        if(commandWindow!=null){commandWindow.Activate();if(!shortcuts.Editing)instruction.Focus();return;}
        EndLaugh(clock.ElapsedMilliseconds);queuedLaugh=false;
        var w=new Window{Title="和奶蛙说话",Width=352,Height=94,ResizeMode=ResizeMode.NoResize,
            WindowStyle=WindowStyle.None,AllowsTransparency=true,Background=Brushes.Transparent,
            ShowInTaskbar=false,Topmost=true,Owner=this,WindowStartupLocation=WindowStartupLocation.Manual};
        commandWindow=w;
        var shell=new Border{Background=Brushes.White,BorderBrush=Brushes.Black,BorderThickness=new Thickness(3),SnapsToDevicePixels=true,UseLayoutRounding=true,
            CornerRadius=new CornerRadius(23),Padding=new Thickness(14,2,6,2)};
        var surface=new DockPanel();w.Content=surface;
        var body=new DockPanel();shell.Child=body;surface.Children.Add(shell);
        var panel=new DockPanel{Height=40};DockPanel.SetDock(panel,Dock.Top);body.Children.Add(panel);
        var entry=new Grid{Margin=new Thickness(0,0,6,0)};
        reply=new TextBlock{Text="和奶蛙说句话…",VerticalAlignment=VerticalAlignment.Center,FontSize=15,
            Foreground=Brushes.DimGray,TextTrimming=TextTrimming.CharacterEllipsis};
        reply.SetBinding(ToolTipProperty,new System.Windows.Data.Binding("Text"){Source=reply});
        instruction=new TextBox{MaxLength=12000,FontSize=15,Padding=new Thickness(0),BorderThickness=new Thickness(0),
            Background=Brushes.Transparent,VerticalContentAlignment=VerticalAlignment.Center,FocusVisualStyle=null};
        instruction.SetBinding(ToolTipProperty,new System.Windows.Data.Binding("Text"){Source=reply});
        System.Windows.Automation.AutomationProperties.SetName(instruction,"给奶蛙的指令");
        var row=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        var badge=new Image{Source=sendIcon.Value,Width=36,Height=36,Stretch=Stretch.Uniform,UseLayoutRounding=true};
        send=new Button{Content=badge,Width=38,Height=38,IsDefault=true,ToolTip="发送（Enter）",Cursor=Cursors.Hand,
            Template=new ControlTemplate(typeof(Button)){VisualTree=new FrameworkElementFactory(typeof(ContentPresenter))}};
        System.Windows.Automation.AutomationProperties.SetName(send,"发送");
        confirmPower=new Button{Content="确认关机",Padding=new Thickness(6,3,6,3),Visibility=Visibility.Collapsed};
        cancelPower=new Button{Content="取消",Padding=new Thickness(5,3,5,3),Margin=new Thickness(4,0,5,0),Visibility=Visibility.Collapsed};
        row.Children.Add(send);row.Children.Add(confirmPower);row.Children.Add(cancelPower);
        DockPanel.SetDock(row,Dock.Right);panel.Children.Add(row);panel.Children.Add(entry);
        entry.Children.Add(reply);entry.Children.Add(instruction);
        SetupHistory(panel,surface,row);
        shortcuts=new CommandShortcuts(shortcutsPath,delegate(string text){
            instruction.Focus();
            instruction.Text=text;
            SubmitCommand();
        },delegate(bool editing){
            HideHistory();CloseBubble();
            panel.Visibility=editing?Visibility.Collapsed:Visibility.Visible;
            w.Height=shortcuts.Managing?160:94;PlaceCommandWindow(w);
            send.IsDefault=!editing;
            if(!editing)instruction.Focus();
        },delegate(string message){reply.Text=message;});
        shortcuts.Margin=new Thickness(0,2,4,0);body.Children.Add(shortcuts);
        send.Click+=delegate {SubmitCommand();};
        confirmPower.Click+=delegate {CommitPower();};
        cancelPower.Click+=delegate {CancelPower();};
        instruction.TextChanged+=delegate {
            reply.Visibility=instruction.Text.Length==0?Visibility.Visible:Visibility.Hidden;
            if(!checking&&!awaitingPower&&!powerCommitted&&instruction.Text.Length>0)Gesture("think");
        };
        w.Deactivated+=delegate {
            if(requestedGesture=="think"&&!checking&&!awaitingPower&&!powerCommitted)Gesture(null);
        };
        w.Activated+=delegate {
            if(requestedGesture==null&&instruction.Text.Length>0&&!checking)Gesture("think");
        };
        w.PreviewKeyDown+=delegate(object sender,KeyEventArgs e){
            if(e.Key==Key.Escape){e.Handled=true;if(shortcuts.Editing)shortcuts.CancelEdit();else w.Close();}
            else if(e.Key==Key.Enter && e.IsRepeat)e.Handled=true;
        };
        EventHandler follow=delegate {
            if(placingCommand)return;
            originalPetTop=null;PlaceCommandWindow(w);
        };
        LocationChanged+=follow;
        w.Closed+=delegate {
            if(agentRequest!=null)agentRequest.Cancel();
            CloseQuestions();pendingQuestion=null;drawerShell=null;chatDrawer=null;chatRows=null;chatToggle=null;contextRing=null;
            if(archive!=null){archive.Dispose();archive=null;}
            CloseBubble();LocationChanged-=follow;
            if(originalPetTop.HasValue){Top=originalPetTop.Value;originalPetTop=null;}
            bool cancelled=awaitingPower||powerCommitted;
            commandWindow=null;checking=awaitingPower=powerCommitted=false;
            instruction=null;reply=null;send=confirmPower=cancelPower=null;shortcuts=null;
            if(requestedGesture=="think"||cancelled)Gesture(null);
        };
        PlaceCommandWindow(w);w.Show();w.Activate();instruction.Focus();Gesture("think");
    }
    void PowerControls(bool visible) {
        shortcuts.IsEnabled=!visible;
        instruction.Visibility=visible?Visibility.Collapsed:Visibility.Visible;
        reply.Visibility=visible||instruction.Text.Length>0?Visibility.Collapsed:Visibility.Visible;
        send.Visibility=visible?Visibility.Collapsed:Visibility.Visible;
        send.IsDefault=!visible;
        confirmPower.Visibility=cancelPower.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
        confirmPower.IsEnabled=true;instruction.IsReadOnly=visible;
    }
    void CancelPower() {
        awaitingPower=powerCommitted=false;PowerControls(false);
        instruction.Clear();FinishAnswer("已取消关机。");instruction.Focus();Gesture(null);
    }
    void CommitPower() {
        if(!awaitingPower||powerCommitted)return;
        awaitingPower=false;powerCommitted=true;
        confirmPower.IsEnabled=false;SetAgentAnswer("好，准备关机。");Gesture("ok");
    }
    void ExecutePower() {
        bool ok=false;
        try {ok=powerOff();} catch(System.ComponentModel.Win32Exception){} catch(UnauthorizedAccessException){}
        if(commandWindow==null)return;
        PowerControls(false);instruction.Clear();
        FinishAnswer(ok?"已向 Windows 提交关机请求。":"Windows 没有接受关机请求。");
        if(!ok)Gesture("sad");
    }
    async void SubmitCommand() {
        try{await SubmitCommandCore();}
        catch(IOException){ShowLocalError("本地记录无法读写，请检查存储空间和文件状态。");}
        catch(UnauthorizedAccessException){ShowLocalError("奶蛙没有权限读写本地记录。");}
        catch(FormatException error){ShowLocalError(error.Message);}
    }
    void ShowLocalError(string text){
        if(commandWindow==null)return;
        pendingQuestion=null;SetAgentAnswer(text);Gesture("sad");
    }
    async Task SubmitCommandCore() {
        if(commandWindow==null||checking||awaitingPower||powerCommitted)return;
        if(string.IsNullOrWhiteSpace(instruction.Text)){instruction.Focus();return;}
        HideHistory();CloseBubble();commandWindow.Height=94;PlaceCommandWindow(commandWindow);
        string submitted=instruction.Text.Trim();pendingQuestion=submitted;
        string reminderIssue;
        var reminder=PetAgent.ClockReminder(submitted,DateTime.Now,out reminderIssue);
        if(reminder==null&&reminderIssue==null)reminder=PetAgent.LocalOrganizer(submitted,delegate{return Archive.LastReceipt();},out reminderIssue);
        if(reminder!=null||reminderIssue!=null){
            instruction.Clear();
            if(reminderIssue!=null){FinishAnswer(reminderIssue);Gesture("think");return;}
            try{string result=Organize(reminder);FinishAnswer(result,false,OperationReceipt(reminder,true,result));Gesture("ok");}
            catch(ArgumentException invalid){FinishAnswer(invalid.Message);Gesture("sad");}
            catch(IOException){FinishAnswer("提醒保存失败，请检查本地存储后重试。");Gesture("sad");}
            catch(UnauthorizedAccessException){FinishAnswer("无法写入提醒，请检查本地存储权限。");Gesture("sad");}
            return;
        }
        string clarification=PetAgent.TargetQuestion(submitted,delegate{return Archive.LastReply();});
        if(clarification!=null){
            instruction.Clear();FinishAnswer(clarification,true);Gesture("think");return;
        }
        int ordinal=PetAgent.RecallIndex(submitted);
        if(ordinal!=0){instruction.Clear();try{FinishAnswer(Archive.Recall(ordinal));Gesture("ok");}catch{FinishAnswer("无法读取当前聊天记录。");Gesture("sad");}return;}
        var browserSearch=PetAgent.ExplicitBrowserSearch(submitted);
        var repeat=PetAgent.RepeatBrowser(submitted);
        if(repeat!=null){
            browserSearch=Archive.LastSearch(repeat.Browser);
            if(browserSearch==null){instruction.Clear();FinishAnswer("这段聊天最近没有浏览器搜索。你想搜什么？");Gesture("think");return;}
        }
        if(browserSearch!=null){
            instruction.Clear();
            try{FinishAnswer(RunPersonalTool(browserSearch),false,ActionReceipt(browserSearch,true),browserSearch);Gesture("ok");}
            catch{FinishAnswer("无法用"+(browserSearch.Browser??"默认浏览器")+"打开搜索结果，请确认浏览器已安装。",false,ActionReceipt(browserSearch,false),browserSearch);Gesture("sad");}
            return;
        }
        if(submitted=="待办列表"||submitted=="提醒列表"||submitted=="最近便签"){
            instruction.Clear();
            try{
                var action=new DesktopAction{Id=submitted=="待办列表"?"todo_list":submitted=="提醒列表"?"remind_list":"recent_notes"};
                FinishAnswer(action.Id=="recent_notes"?RunPersonalTool(action):Organize(action),false,ActionReceipt(action,true));Gesture("ok");
            }catch{FinishAnswer("无法读取本机记录。");Gesture("sad");}
            return;
        }
        string app;
        var intent=DesktopCommands.Parse(instruction.Text,out app);
        if(intent==DesktopCommands.Intent.Shutdown){
            awaitingPower=true;SetAgentAnswer("保存好了吗？现在关机？");
            PowerControls(true);cancelPower.Focus();Gesture("think");return;
        }
        AgentSettings config=null;
        if(intent!=DesktopCommands.Intent.Query){
            try{config=AgentSettings.Read(AgentFile);}catch{if(intent==DesktopCommands.Intent.Unknown){
                instruction.Clear();FinishAnswer("AI 配置读取失败，请在 AI 设置中重新保存。");Gesture("sad");return;
            }}
        }
        if(intent==DesktopCommands.Intent.Unknown){
            if(config!=null && config.Enabled){await AgentSubmit(config,submitted);return;}
            instruction.Clear();FinishAnswer("这条我还做不到。");Gesture("sad");instruction.Focus();return;
        }
        if(intent==DesktopCommands.Intent.Query){
            instruction.Clear();
            try {FinishAnswer(DesktopCommands.Query(app));Gesture("ok");}
            catch(System.Net.NetworkInformation.NetworkInformationException){FinishAnswer("当前读不到网络信息。");Gesture("sad");}
            return;
        }
        Window owner=commandWindow;checking=true;shortcuts.IsEnabled=false;send.IsEnabled=false;instruction.IsReadOnly=true;Gesture("think");
        bool opened=false;string error="没能打开「"+app+"」，可以试试开始菜单里的应用全名。";
        try {opened=await Task.Run(()=>openApp(app));}
        catch(Exception ex){error="打开失败："+ex.GetBaseException().Message;}
        if(commandWindow!=owner)return;
        checking=false;shortcuts.IsEnabled=true;send.IsEnabled=true;instruction.IsReadOnly=false;
        if(!opened && config!=null && config.Enabled){await AgentSubmit(config,submitted);return;}
        FinishAnswer(opened?"已打开「"+app+"」。":error,false,ActionReceipt(new DesktopAction{Id="launch_app",Value=app},opened));
        instruction.Clear();
        Gesture(opened?"ok":"sad");
    }
}
