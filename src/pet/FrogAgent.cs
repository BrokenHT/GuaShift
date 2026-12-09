using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

sealed partial class Frog {
    Window agentWindow;
    CancellationTokenSource agentRequest;
    ScrollViewer answerPane;
    TextBox answerText;
    readonly HashSet<string> sourceLinks=new HashSet<string>(StringComparer.Ordinal);
    string BubbleLink(Point point){
        if(sourceLinks.Count==0)return null;
        int at=answerText.GetCharacterIndexFromPoint(point,false);
        string value=answerText.Text;
        if(at<0||at>=value.Length)return null;
        int start=value.LastIndexOf('\n',at)+1,end=value.IndexOf('\n',at);
        string line=value.Substring(start,(end<0?value.Length:end)-start).Trim();
        return sourceLinks.Contains(line)?line:null;
    }
    string AgentFile { get {return Path.Combine(Path.GetDirectoryName(settings),"agent-trial.dat");} }
    static Button AgentButton(string title){
        return new Button{Content=title,Padding=new Thickness(12,5,12,5),Margin=new Thickness(0,0,8,0),Cursor=Cursors.Hand};
    }
    void OpenAgentSettings(){
        if(agentWindow!=null){agentWindow.Activate();return;}
        AgentSettings old;string hint="密钥由当前 Windows 账户加密保存。";
        try{old=AgentSettings.Read(AgentFile);}catch{old=new AgentSettings();hint="无法读取已有配置，请重新填写。";}
        var w=new Window{Title="奶蛙 · AI 设置",Width=390,SizeToContent=SizeToContent.Height,WindowStyle=WindowStyle.None,
            AllowsTransparency=true,Background=Brushes.Transparent,ResizeMode=ResizeMode.NoResize,Topmost=true,
            ShowInTaskbar=false,WindowStartupLocation=WindowStartupLocation.CenterScreen};
        agentWindow=w;
        var p=new StackPanel();
        w.Content=new Border{CornerRadius=new CornerRadius(20),BorderBrush=Brushes.Black,BorderThickness=new Thickness(2),Background=Brushes.White,Padding=new Thickness(20),Child=p};
        var heading=new DockPanel();
        var close=AgentButton("关闭");DockPanel.SetDock(close,Dock.Right);heading.Children.Add(close);
        heading.Children.Add(new TextBlock{Text="奶蛙 · AI 设置",FontSize=19,FontWeight=FontWeights.SemiBold});p.Children.Add(heading);
        heading.MouseLeftButtonDown+=delegate(object sender,MouseButtonEventArgs e){if(e.LeftButton==MouseButtonState.Pressed)w.DragMove();};
        var enabled=new CheckBox{Content="启用 AI 对话和桌面操作",IsChecked=old.Enabled||!File.Exists(AgentFile),Margin=new Thickness(0,12,0,2)};p.Children.Add(enabled);
        var address=new TextBox{Text=old.Address??"",MaxLength=2048};var model=new TextBox{Text=old.Model??"",MaxLength=256};var key=new PasswordBox{Password=old.Key??"",MaxLength=4096};
        Action<string,Control> field=delegate(string name,Control control){
            p.Children.Add(new TextBlock{Text=name,Margin=new Thickness(0,9,0,4)});control.Padding=new Thickness(6,4,6,4);p.Children.Add(control);
        };
        field("API 地址（如 https://api.openai.com/v1）",address);field("模型名称",model);field("API 密钥",key);
        var status=new TextBlock{Text=hint,TextWrapping=TextWrapping.Wrap,Foreground=Brushes.DimGray,Margin=new Thickness(0,10,0,10)};p.Children.Add(status);
        var buttons=new StackPanel{Orientation=Orientation.Horizontal};p.Children.Add(buttons);
        var test=AgentButton("测试连接");var save=AgentButton("保存");save.Background=new SolidColorBrush(Color.FromRgb(255,222,106));
        buttons.Children.Add(test);buttons.Children.Add(save);
        Func<AgentSettings> read=()=>new AgentSettings{Enabled=enabled.IsChecked==true,Address=address.Text.Trim(),Model=model.Text.Trim(),Key=key.Password.Trim()};
        var cancel=new CancellationTokenSource();
        test.Click+=async delegate{
            test.IsEnabled=save.IsEnabled=false;status.Text="正在验证模型和工具调用…";
            try{await PetAgent.Ask(read(),"调用 desktop 查询时间，只返回 time。",cancel.Token,true);status.Text="连接成功，模型支持桌面工具。";}
            catch(Exception ex){status.Text=AgentError(ex);}
            finally{test.IsEnabled=save.IsEnabled=true;}
        };
        save.Click+=delegate{try{read().Save(AgentFile);w.Close();}catch(Exception ex){status.Text=AgentError(ex);}};
        close.Click+=delegate{w.Close();};w.PreviewKeyDown+=delegate(object s,KeyEventArgs e){if(e.Key==Key.Escape)w.Close();};
        w.Closed+=delegate{cancel.Cancel();agentWindow=null;};w.Show();w.Activate();
    }
    static string AgentError(Exception e){
        if(e is OperationCanceledException)return "请求已取消或超时。";
        if(e is System.Net.Http.HttpRequestException)return "连接失败，请检查 API 地址和网络。";
        return e.Message;
    }
    Window bubble;
    Border bubbleShell;
    System.Windows.Threading.DispatcherTimer dotsTimer;
    void CloseBubble(){
        sourceLinks.Clear();
        if(dotsTimer!=null){dotsTimer.Stop();dotsTimer=null;}
        if(bubble!=null){bubble.Close();bubble=null;}
        answerPane=null;answerText=null;bubbleShell=null;
    }
    void PlaceBubble(){
        if(bubble==null||PresentationSource.FromVisual(this)==null)return;
        var area=System.Windows.Forms.Screen.FromHandle(new System.Windows.Interop.WindowInteropHelper(this).Handle).WorkingArea;
        var from=PresentationSource.FromVisual(this).CompositionTarget.TransformFromDevice;
        var min=from.Transform(new Point(area.Left,area.Top));var max=from.Transform(new Point(area.Right,area.Bottom));
        double x=Left+Width*.51,y=Top+Height*.28;
        bool left=x-min.X>=max.X-x,above=y-min.Y>=bubble.Height+10;
        double edge=x+(left?-1:1)*Width*.12;
        bubble.Left=Math.Max(min.X,Math.Min(max.X-bubble.Width,left?edge-bubble.Width:edge));
        bubble.Top=Math.Max(min.Y,Math.Min(max.Y-bubble.Height,above?y-bubble.Height:y));
        bubbleShell.CornerRadius=new CornerRadius(!above&&!left?0:15,!above&&left?0:15,above&&left?0:15,above&&!left?0:15);
    }
    void PaintBubble(string message,bool follow=false){
        if(commandWindow==null)return;
        bool create=bubble==null;
        if(create){
            answerText=new TextBox{IsReadOnly=true,TextWrapping=TextWrapping.Wrap,BorderThickness=new Thickness(0),Background=Brushes.Transparent,
                Foreground=Brushes.Black,FontSize=14,Padding=new Thickness(0),FocusVisualStyle=null};
            answerPane=new ScrollViewer{Content=answerText,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
            answerText.MouseMove+=delegate(object sender,MouseEventArgs e){
                answerText.Cursor=BubbleLink(e.GetPosition(answerText))==null?Cursors.IBeam:Cursors.Hand;
            };
            answerText.PreviewMouseLeftButtonUp+=delegate(object sender,MouseButtonEventArgs e){
                string link=BubbleLink(e.GetPosition(answerText));
                if(link==null||answerText.SelectionLength!=0)return;
                try{openWeb(new Uri(link));}catch{}
                e.Handled=true;
            };
            bubbleShell=new Border{Background=Brushes.White,BorderBrush=Brushes.Black,BorderThickness=new Thickness(3),SnapsToDevicePixels=true,UseLayoutRounding=true,Padding=new Thickness(12,8,12,8),Child=answerPane};
            bubble=new Window{Title="奶蛙的回复",Owner=commandWindow,WindowStyle=WindowStyle.None,AllowsTransparency=true,
                Background=Brushes.Transparent,ShowInTaskbar=false,ShowActivated=false,Topmost=true,ResizeMode=ResizeMode.NoResize,Content=bubbleShell};
        }
        answerText.Text=message;
        var measured=new FormattedText(message,System.Globalization.CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,
            new Typeface(answerText.FontFamily,FontStyles.Normal,FontWeights.Normal,FontStretches.Normal),14,Brushes.Black,VisualTreeHelper.GetDpi(this).PixelsPerDip);
        measured.MaxTextWidth=264;
        bubble.Width=Math.Max(104,Math.Min(310,Math.Ceiling(measured.WidthIncludingTrailingWhitespace)+45));
        bubble.Height=Math.Max(42,Math.Min(162,Math.Ceiling(measured.Height)+26));
        PlaceBubble();if(create)bubble.Show();if(follow)answerPane.ScrollToEnd();else answerPane.ScrollToTop();
    }
    void SetAgentAnswer(string message,bool follow=false){
        if(dotsTimer!=null){dotsTimer.Stop();dotsTimer=null;}
        PaintBubble(message,follow);
    }
    void StartThinkingBubble(){
        SetAgentAnswer("思考中.");int dots=1;
        dotsTimer=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromMilliseconds(360)};
        dotsTimer.Tick+=delegate{dots=dots%3+1;PaintBubble("思考中"+new string('.',dots));};dotsTimer.Start();
    }
    Func<string,CancellationToken,Task<WebResearch.Source[]>> searchWeb=WebResearch.Search;
    Func<Uri,bool> openWeb=delegate(Uri address){
        using(Process.Start(new ProcessStartInfo(address.AbsoluteUri){UseShellExecute=true}))return true;
    };
    Func<string,Uri,bool> openInBrowser=DesktopCommands.OpenInBrowser;
    string RunPersonalTool(DesktopAction action){
        if(action.Id=="browser_search"||action.Id=="open_url"){
            bool search=action.Id=="browser_search";
            var url=new Uri(search?"https://www.bing.com/search?q="+Uri.EscapeDataString(action.Value):action.Value);
            if(!(action.Browser==null?openWeb(url):openInBrowser(action.Browser,url)))throw new IOException();
            string target=action.Browser??"浏览器";return search?"已在"+target+"搜索「"+action.Value+"」。":"已在"+target+"打开 "+url.Host+"。";
        }
        var folder=Path.Combine(Path.GetDirectoryName(settings),"notes");
        if(action.Id=="save_note"){
            Directory.CreateDirectory(folder);
            string stem=DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fffffff",System.Globalization.CultureInfo.InvariantCulture)+"-"+Guid.NewGuid().ToString("N");
            string pending=Path.Combine(folder,stem+".tmp");
            try{
                File.WriteAllText(pending,action.Value);
                File.Move(pending,Path.Combine(folder,stem+".txt"));
            }finally{if(File.Exists(pending))File.Delete(pending);}
            return "便签已保存："+action.Value;
        }
        var recent=Directory.Exists(folder)?Directory.EnumerateFiles(folder,"*.txt").OrderByDescending(p=>p,StringComparer.Ordinal).Take(5).ToArray():new string[0];
        return recent.Length==0?"还没有便签。":string.Join("\n",recent.Select(path=>"• "+File.ReadAllText(path)));
    }
    static string OperationReceipt(DesktopAction action,bool ok,string result){
        if(ok&&(action.Id=="remind_add"||action.Id=="todo_add")){
            var m=System.Text.RegularExpressions.Regex.Match(result??"",@"^已添加(?:提醒|待办) #[1-9][0-9]*(?=：)");
            if(m.Success)return m.Value;
        }
        return ActionReceipt(action,ok);
    }
    static string ActionReceipt(DesktopAction action,bool ok){
        string name=action.Id=="launch_app"?"打开应用「"+action.Value+"」":PetAgent.Name(action.Id);
        if(action.Browser!=null)name+="（"+action.Browser+"）";
        return name+(ok?"：已完成。":action.Id=="launch_app"?"：未找到或未能启动。":"：未完成。");
    }
    async Task AgentSubmit(AgentSettings config,string text){
        var owner=commandWindow;
        using(var cancel=new CancellationTokenSource()){
            sourceLinks.Clear();
            agentRequest=cancel;checking=true;shortcuts.IsEnabled=send.IsEnabled=false;instruction.IsReadOnly=true;Gesture("think");
            bool remember=false,ok=true,confirm=false,lookupUsed=false;string result;
            var receipts=new List<string>();DesktopAction lastSearch=null;
            try{
                StartThinkingBubble();
                var progress=new Progress<string>(part=>{
                    if(commandWindow==owner && agentRequest==cancel && !cancel.IsCancellationRequested)SetAgentAnswer(part,true);
                });
                var history=CurrentContext();
                var direct=PetAgent.DirectResearch(text);
                var parsed=direct!=null?new AgentReply{Actions=new[]{direct}}:await PetAgent.AskWithHistory(config,text,cancel.Token,false,progress,history);
                remember=parsed.Actions==null||parsed.Actions.All(a=>a.Id=="search_web"||a.Id=="search_news");
                if(cancel.IsCancellationRequested||commandWindow!=owner)return;
                result=parsed.Text;
                if(parsed.Actions!=null){
                    var lines=new List<string>();
                    bool conditional=PetAgent.Conditional(text),lastStepOK=false;
                    foreach(var planned in parsed.Actions){
                        var action=planned;
                        string id=action.Id;
                        if(commandWindow!=owner||cancel.IsCancellationRequested)return;
                        string name=PetAgent.Name(id);
                        if(!ok&&(conditional||action.AfterSuccess)){
                            string skipped="跳过「"+name+"」，前面的步骤没有成功。";lines.Add(skipped);receipts.Add(skipped);lastStepOK=false;continue;
                        }
                        if(id=="repeat_browser_search"){
                            action=Archive.LastSearch(action.Browser);
                            if(action==null){ok=false;lastStepOK=false;lines.Add("这段聊天最近没有浏览器搜索。你想搜什么？");receipts.Add(ActionReceipt(planned,false));continue;}
                            id=action.Id;
                        }
                        if(id=="browser_search")lastSearch=action;
                        bool previousOK=ok;ok=true;
                        switch(id){
                            case "search_web":case "search_news":
                                SetAgentAnswer("正在查找网页…");
                                try{
                                    var sources=await (id=="search_news"?WebResearch.News(action.Value,cancel.Token):searchWeb(action.Value,cancel.Token));
                                    if(commandWindow!=owner||cancel.IsCancellationRequested)return;
                                    if(sources.Length==0){ok=false;lines.Add("没有找到可用的搜索资料，可以换个关键词再试。");break;}
                                    SetAgentAnswer("正在整理 "+sources.Length+" 条搜索结果…");
                                    string summary;
                                    try{
                                        var review=await PetAgent.ReviewSources(config,text,action.Value,sources,!lookupUsed,cancel.Token,progress,history);
                                        if(review.EvidenceAspect!=null){
                                            lookupUsed=true;
                                            string query=PetAgent.EvidenceQuery(action.Value,text,review);
                                            if(commandWindow!=owner||cancel.IsCancellationRequested)return;
                                            if(query!=action.Value){
                                                SetAgentAnswer("正在补查："+query);
                                                try{
                                                    var extra=await (id=="search_news"?WebResearch.News(query,cancel.Token):searchWeb(query,cancel.Token));
                                                    sources=WebResearch.MergeEvidence(sources,extra);
                                                }catch(OperationCanceledException){throw;}catch(System.Net.Http.HttpRequestException){}catch(IOException){}
                                            }
                                            if(commandWindow!=owner||cancel.IsCancellationRequested)return;
                                            review=await PetAgent.ReviewSources(config,text,action.Value,sources,false,cancel.Token,progress,history);
                                        }
                                        summary=review.Actions==null?review.Text:null;
                                        if(!WebResearch.ValidSummary(summary,sources.Length))throw new InvalidDataException();
                                    }
                                    catch(OperationCanceledException){throw;}
                                    catch{ok=false;summary=WebResearch.EvidenceSummary(sources,action.Value);}
                                    if(commandWindow!=owner||cancel.IsCancellationRequested)return;
                                    foreach(var source in sources)sourceLinks.Add(source.url);
                                    lines.Add(summary+"\n\n来源（点击网址查看）\n"+string.Join("\n",sources.Select(s=>"["+s.id+"] "+s.title+(string.IsNullOrEmpty(s.published)?"":" · "+s.published)+"\n"+s.url)));
                                }catch(OperationCanceledException){throw;}
                                catch{ok=false;lines.Add("暂时无法获取网页搜索资料，请稍后再试。");}
                                break;
                            case "copy_result":case "save_result":
                                string resultText=action.Value=="last_reply"?Archive.LastReply():lastStepOK?lines.LastOrDefault():null;
                                if(string.IsNullOrEmpty(resultText)){ok=false;lines.Add(action.Value=="last_reply"?"这段聊天还没有上一条回复。":"上一步没有成功，未写入结果。");break;}
                                var write=new DesktopAction{Id=id=="copy_result"?"clipboard_copy":"save_note",Value=resultText};
                                try{lines.Add(id=="copy_result"?DesktopUtility(write):await Task.Run(()=>RunPersonalTool(write)));}
                                catch{ok=false;lines.Add("未能"+name+"。");}break;
                            case "recall_message":case "recall_reply":lines.Add(Archive.RecallTurn(int.Parse(action.Value),id=="recall_reply"));break;
                            case "weather":
                                try{lines.Add(await CityWeather.Read(action.Value,cancel.Token));}
                                catch{ok=false;lines.Add("未能读取「"+action.Value+"」的天气，请检查网络或换一个城市名。");}break;
                            case "todo_add":case "todo_list":case "todo_done":case "remind_add":case "remind_list":case "remind_cancel":
                            case "clipboard_copy":case "clipboard_show":case "system_info":case "disk":
                                try{lines.Add(DesktopUtility(action));}
                                catch(ArgumentException e){ok=false;lines.Add(e.Message);}
                                catch{ok=false;lines.Add("未能完成「"+name+"」。");}break;
                            case "launch_app":
                                bool launched=false;try{launched=await Task.Run(()=>openApp(action.Value));}catch{}
                                ok &= launched;lines.Add((launched?"已打开":"未找到或无法启动")+"「"+action.Value+"」。");break;
                            case "home_folder":case "music_folder":case "video_folder":
                                var special=id=="home_folder"?Environment.SpecialFolder.UserProfile:id=="music_folder"?Environment.SpecialFolder.MyMusic:Environment.SpecialFolder.MyVideos;
                                var folder=Environment.GetFolderPath(special);
                                try{
                                    if(!Directory.Exists(folder))throw new DirectoryNotFoundException();
                                    using(Process.Start(new ProcessStartInfo(folder){UseShellExecute=true})){}
                                    lines.Add("已打开"+name+"。");
                                }catch{ok=false;lines.Add("无法打开"+name+"。");}break;
                            case "browser_search":case "open_url":case "save_note":case "recent_notes":
                                try{lines.Add(await Task.Run(()=>RunPersonalTool(action)));}
                                catch{ok=false;lines.Add(action.Browser==null?"未能完成「"+name+"」。":"无法用"+action.Browser+"打开网页，请确认浏览器已安装。");}
                                break;
                            case "power":confirm=true;break;
                            case "unsupported":ok=false;lines.Add("这项操作我还做不到。");break;
                            case "time":case "date":case "ip":case "hostname":case "user":
                                try{lines.Add(DesktopCommands.Query(name));}catch{ok=false;lines.Add("未能读取系统信息。");}break;
                            default:
                                bool started=false;try{started=await Task.Run(()=>openApp(name));}catch{}
                                lines.Add((started?"已打开":"未能打开")+"「"+name+"」。");ok &= started;break;
                        }
                        receipts.Add(OperationReceipt(action,ok,lines.LastOrDefault()));lastStepOK=ok;ok &= previousOK;
                    }
                    result=string.Join("\n",lines);
                }
            }catch(Exception ex){ok=false;result=AgentError(ex);}
            finally{if(commandWindow==owner){checking=false;shortcuts.IsEnabled=send.IsEnabled=true;instruction.IsReadOnly=false;}if(agentRequest==cancel)agentRequest=null;}
            if(commandWindow!=owner||cancel.IsCancellationRequested)return;
            instruction.Clear();
            if(confirm){awaitingPower=true;SetAgentAnswer("保存好了吗？现在关机？");PowerControls(true);cancelPower.Focus();return;}
            reply.Text="和奶蛙说句话…";FinishAnswer(result,remember&&ok,receipts.Count==0||remember&&ok?null:string.Join("\n",receipts),lastSearch);answerPane.ScrollToTop();Gesture(ok?"ok":"sad");
        }
    }
}
