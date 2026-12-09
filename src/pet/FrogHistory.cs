using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;

// The canvas defines the native scroll range; only rows touching the viewport need controls.
sealed class HistoryScroll : ScrollViewer {
    readonly Canvas canvas=new Canvas();
    readonly int count,height;
    readonly Func<int,List<string[]>> read;
    readonly Func<string[],FrameworkElement> make;
    readonly Dictionary<int,FrameworkElement> shown=new Dictionary<int,FrameworkElement>();
    int previous=-1;
    internal HistoryScroll(int count,int height,Func<int,List<string[]>> read,Func<string[],FrameworkElement> make){
        this.count=count;this.height=height;this.read=read;this.make=make;
        Height=Math.Min(3,count)*height;Content=canvas;canvas.Height=(double)count*height;
        CanContentScroll=false;VerticalScrollBarVisibility=ScrollBarVisibility.Auto;HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled;
        ScrollChanged+=delegate{Refresh();};Loaded+=delegate{Refresh();};
    }
    void Refresh(){
        int first=Math.Max(0,Math.Min(count-1,(int)(VerticalOffset/height)));
        if(count==0)return;
        if(first!=previous){
            var rows=read(first);
            foreach(int key in shown.Keys.Where(i=>i<first||i>=first+rows.Count).ToArray()){canvas.Children.Remove(shown[key]);shown.Remove(key);}
            for(int n=0;n<rows.Count;n++){
                int i=first+n;if(shown.ContainsKey(i))continue;
                var row=make(rows[n]);row.Height=height;Canvas.SetTop(row,(double)i*height);shown.Add(i,row);canvas.Children.Add(row);
            }
            previous=first;
        }
        foreach(var row in shown.Values)row.Width=Math.Max(1,ViewportWidth);
    }
}
sealed class ContextRing : FrameworkElement {
    public double Remaining=1;
    protected override void OnRender(DrawingContext dc){
        dc.DrawRectangle(Brushes.Transparent,null,new Rect(RenderSize));
        var center=new Point(Width/2,Height/2);double radius=7;
        dc.DrawEllipse(null,new Pen(Brushes.Gainsboro,1),center,radius,radius);
        var pen=new Pen(Brushes.Gray,2.4);
        if(Remaining>=1){dc.DrawEllipse(null,pen,center,radius,radius);return;}
        if(Remaining<=0)return;
        double angle=(1-Remaining)*2*Math.PI;
        var start=new Point(center.X+radius*Math.Sin(angle),center.Y-radius*Math.Cos(angle));
        var arc=new StreamGeometry();
        using(var path=arc.Open()){
            path.BeginFigure(start,false,false);
            path.ArcTo(new Point(center.X,center.Y-radius),new Size(radius,radius),0,Remaining>.5,SweepDirection.Clockwise,true,false);
        }
        dc.DrawGeometry(null,pen,arc);
    }
}
sealed partial class Frog {
    ContextRing contextRing;
    StackPanel chatDrawer,chatRows;
    Border drawerShell;
    Popup questionPopup;
    Button chatToggle;
    FrameworkElement hoveredRow;
    System.Windows.Threading.DispatcherTimer previewTimer;
    string previewChat,pendingQuestion;
    ChatHistory archive;
    ChatHistory Archive {get{return archive??(archive=new ChatHistory(Path.GetDirectoryName(settings)));}}
    static Button HistoryButton(object label,string hint){
        return new Button{Content=label,ToolTip=hint,Cursor=Cursors.Hand,BorderThickness=new Thickness(0),Background=Brushes.White,
            Padding=new Thickness(5,1,5,1),Height=25,HorizontalContentAlignment=HorizontalAlignment.Left};
    }
    void UpdateRing(){
        if(contextRing==null)return;
        int characters;int count=Archive.Window(out characters).Count;
        contextRing.Remaining=1-Math.Max(count/10.0,characters/20000.0);
        contextRing.ToolTip=string.Format("上下文（已使用 / 总共）\n字符：{0:N0} / 20,000\n对话：{1} / 10 轮",characters,count);
        contextRing.InvalidateVisual();
    }
    List<string[]> CurrentContext(){return Archive.Context();}
    void RefreshRing(){try{UpdateRing();}catch{contextRing.ToolTip="无法读取聊天记录";}}
    void FinishAnswer(string message,bool context=false,string receipt=null,DesktopAction search=null){
        SetAgentAnswer(message);
        if(pendingQuestion==null)return;
        try{if(receipt==null)Archive.Append(pendingQuestion,message,context);else Archive.AppendOperation(pendingQuestion,message,receipt,search);UpdateRing();}
        catch{SetAgentAnswer(message+"\n（本次回复未能保存到聊天记录。）");}
        pendingQuestion=null;
    }
    void HideHistory(){
        CloseQuestions();
        if(drawerShell!=null)drawerShell.Visibility=Visibility.Collapsed;
        if(chatToggle!=null)SetArrow(false);
        if(commandWindow!=null&&shortcuts!=null&&!shortcuts.Managing){commandWindow.Height=94;PlaceCommandWindow(commandWindow);}
    }
    void CloseQuestions(){
        if(previewTimer!=null){previewTimer.Stop();previewTimer=null;}
        if(questionPopup!=null){questionPopup.IsOpen=false;questionPopup=null;}
        hoveredRow=null;previewChat=null;
    }
    void ScheduleQuestionClose(){
        if(questionPopup==null)return;
        if(previewTimer!=null)previewTimer.Stop();
        previewTimer=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromMilliseconds(300)};
        previewTimer.Tick+=delegate{
            previewTimer.Stop();previewTimer=null;
            if((hoveredRow==null||!hoveredRow.IsMouseOver)&&questionPopup!=null&&!questionPopup.Child.IsMouseOver)CloseQuestions();
        };
        previewTimer.Start();
    }
    bool HistoryBusy(){return checking||awaitingPower||powerCommitted;}
    void SetArrow(bool open){
        var canvas=new Canvas{Width=24,Height=24,IsHitTestVisible=false};
        var triangle=new System.Windows.Shapes.Polygon{Fill=Brushes.White,Points=open
            ?new PointCollection{new Point(6.5,14.5),new Point(17.5,14.5),new Point(12,7)}
            :new PointCollection{new Point(6.5,9.5),new Point(17.5,9.5),new Point(12,17)}};
        canvas.Children.Add(triangle);chatToggle.Content=canvas;
        System.Windows.Automation.AutomationProperties.SetName(chatToggle,open?"收起聊天记录":"展开聊天记录");
    }
    void SetupHistory(DockPanel panel,DockPanel surface,StackPanel actions){
        chatToggle=HistoryButton("▼","展开或收起聊天记录");chatToggle.Width=24;chatToggle.Height=24;chatToggle.Foreground=Brushes.White;chatToggle.Margin=new Thickness(0,0,5,0);
        var disc=new FrameworkElementFactory(typeof(Border));disc.SetValue(Border.BackgroundProperty,Brushes.Black);disc.SetValue(Border.CornerRadiusProperty,new CornerRadius(12));
        var glyph=new FrameworkElementFactory(typeof(ContentPresenter));glyph.SetValue(FrameworkElement.HorizontalAlignmentProperty,HorizontalAlignment.Center);glyph.SetValue(FrameworkElement.VerticalAlignmentProperty,VerticalAlignment.Center);disc.AppendChild(glyph);chatToggle.Template=new ControlTemplate(typeof(Button)){VisualTree=disc};
        SetArrow(false);DockPanel.SetDock(chatToggle,Dock.Left);panel.Children.Insert(0,chatToggle);
        contextRing=new ContextRing{Width=20,Height=30,VerticalAlignment=VerticalAlignment.Center};
        ToolTipService.SetInitialShowDelay(contextRing,300);
        actions.Children.Insert(0,contextRing);
        chatDrawer=new StackPanel();
        chatRows=new StackPanel();chatDrawer.Children.Add(chatRows);
        var pencil=new System.Windows.Shapes.Path{Width=13,Height=13,Stretch=Stretch.Uniform,Stroke=Brushes.Black,StrokeThickness=1.4,
            Data=Geometry.Parse("M 2,10 L 10,2 L 13,5 L 5,13 L 1,14 Z M 8,4 L 11,7")};
        var label=new StackPanel{Orientation=Orientation.Horizontal};label.Children.Add(pencil);
        label.Children.Add(new TextBlock{Text="新聊天",Margin=new Thickness(5,0,0,0)});
        var fresh=CommandShortcuts.ButtonFor(label);fresh.ToolTip="新聊天";System.Windows.Automation.AutomationProperties.SetName(fresh,"新聊天");fresh.HorizontalAlignment=HorizontalAlignment.Left;chatDrawer.Children.Add(fresh);
        drawerShell=new Border{Visibility=Visibility.Collapsed,Child=chatDrawer,Margin=new Thickness(0,3,0,0),Padding=new Thickness(10,5,10,4),Background=Brushes.White,BorderBrush=Brushes.Silver,BorderThickness=new Thickness(2),CornerRadius=new CornerRadius(18)};
        DockPanel.SetDock(drawerShell,Dock.Bottom);surface.Children.Insert(0,drawerShell);
        fresh.Click+=delegate{ChooseChat(null,null);};
        chatToggle.Click+=delegate{
            if(HistoryBusy())return;
            if(drawerShell.Visibility==Visibility.Visible){HideHistory();return;}
            CloseBubble();drawerShell.Visibility=Visibility.Visible;SetArrow(true);RenderChats();
        };
        RefreshRing();
    }
    void RenderChats(){
        CloseQuestions();
        chatRows.Children.Clear();
        try{{var h=Archive;
            int count=h.RowCount(null);
            if(count>0)chatRows.Children.Add(new HistoryScroll(count,28,h.Chats,pair=>ChatRow(pair[0],pair[1],pair[0]==h.Current)));
            if(count==0)chatRows.Children.Add(new TextBlock{Text="还没有聊天记录",Foreground=Brushes.Gray,Height=25});
        }}catch{chatRows.Children.Add(new TextBlock{Text="无法读取聊天记录",Height=25});}
        drawerShell.Measure(new Size(352,double.PositiveInfinity));
        commandWindow.Height=94+drawerShell.DesiredSize.Height;PlaceCommandWindow(commandWindow);
    }
    static void FlatButton(Button button){
        var presenter=new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(FrameworkElement.VerticalAlignmentProperty,VerticalAlignment.Center);
        var hit=new FrameworkElementFactory(typeof(Border));hit.SetValue(Border.BackgroundProperty,Brushes.Transparent);hit.AppendChild(presenter);
        button.Template=new ControlTemplate(typeof(Button)){VisualTree=hit};
    }
    FrameworkElement ChatRow(string id,string title,bool current){
        var row=new Grid{Height=28,Background=Brushes.Transparent};
        var shade=new Border{CornerRadius=new CornerRadius(7),Margin=new Thickness(0,1,0,1)};
        row.Children.Add(shade);
        var motion=new TranslateTransform();
        var caption=new TextBlock{Text=title,TextTrimming=TextTrimming.CharacterEllipsis,Margin=new Thickness(7,0,0,0),RenderTransform=motion};
        var button=HistoryButton(caption,title);FlatButton(button);button.Margin=new Thickness(0,0,32,0);
        if(current)caption.FontWeight=FontWeights.SemiBold;
        var trash=new System.Windows.Shapes.Path{Width=13,Height=14,Stretch=Stretch.Uniform,Stroke=Brushes.DimGray,StrokeThickness=1.5,Data=Geometry.Parse("M 2,4 L 14,4 M 6,4 L 6,2 L 10,2 L 10,4 M 4,5 L 5,14 L 11,14 L 12,5 M 7,6 L 7,11 M 9,6 L 9,11")};
        var remove=HistoryButton(trash,"删除聊天");FlatButton(remove);remove.Width=29;remove.HorizontalAlignment=HorizontalAlignment.Right;
        remove.HorizontalContentAlignment=HorizontalAlignment.Center;remove.Visibility=Visibility.Hidden;
        System.Windows.Automation.AutomationProperties.SetName(remove,"删除聊天");
        row.Children.Add(button);row.Children.Add(remove);
        Action<bool> paint=delegate(bool hot){
            shade.Background=hot?Brushes.Gainsboro:Brushes.Transparent;
            remove.Visibility=hot?Visibility.Visible:Visibility.Hidden;
            motion.BeginAnimation(TranslateTransform.XProperty,new DoubleAnimation(hot?4:0,TimeSpan.FromMilliseconds(110)));
            motion.BeginAnimation(TranslateTransform.YProperty,new DoubleAnimation(hot?-2:0,TimeSpan.FromMilliseconds(110)));
        };
        row.MouseEnter+=delegate{paint(true);hoveredRow=row;ShowQuestions(id);};row.MouseLeave+=delegate{paint(row.IsKeyboardFocusWithin);ScheduleQuestionClose();};
        row.Unloaded+=delegate{if(hoveredRow==row)ScheduleQuestionClose();};
        row.IsKeyboardFocusWithinChanged+=delegate{paint(row.IsMouseOver||row.IsKeyboardFocusWithin);if(row.IsKeyboardFocusWithin){hoveredRow=row;ShowQuestions(id);}};
        button.Click+=delegate{ChooseChat(id,null);};
        remove.Click+=delegate{
            if(HistoryBusy())return;
            if(MessageBox.Show(commandWindow,"删除「"+title+"」及其中的所有消息？","删除聊天",MessageBoxButton.OKCancel,MessageBoxImage.Question,MessageBoxResult.Cancel)==MessageBoxResult.OK)DeleteChat(id);
        };
        return row;
    }
    void DeleteChat(string id){
        if(HistoryBusy())return;
        try{Archive.Delete(id);CloseBubble();UpdateRing();RenderChats();}
        catch{SetAgentAnswer("未能删除这段聊天。");}
    }
    void ShowQuestions(string id){
        if(previewChat==id&&questionPopup!=null&&questionPopup.IsOpen)return;
        previewChat=id;
        int count;try{count=Archive.RowCount(id);}catch{CloseQuestions();return;}
        if(count==0){CloseQuestions();return;}
        var list=new HistoryScroll(count,25,offset=>Archive.Questions(id,offset),row=>{
            var b=HistoryButton(row[1],row[1]);b.Click+=delegate{ChooseChat(id,row[0]);};return b;
        });
        if(questionPopup==null)questionPopup=new Popup{PlacementTarget=drawerShell,Placement=PlacementMode.Left,AllowsTransparency=true,StaysOpen=true};
        var card=new Border{Child=list,Width=192,Padding=new Thickness(5),CornerRadius=new CornerRadius(9),Background=Brushes.White,BorderBrush=Brushes.DarkGray,BorderThickness=new Thickness(1.5)};
        card.MouseEnter+=delegate{if(previewTimer!=null){previewTimer.Stop();previewTimer=null;}};
        card.MouseLeave+=delegate{ScheduleQuestionClose();};
        questionPopup.Child=card;questionPopup.IsOpen=true;
    }
    void ChooseChat(string id,string turn){
        if(HistoryBusy())return;
        try{{var h=Archive;
            string answer=null;
            if(turn!=null){var rows=h.Rows("SELECT a FROM turns WHERE chat=? AND id=?",id,turn);if(rows.Count==0)return;answer=rows[0][0];}
            h.Select(id??Guid.NewGuid().ToString("N"));UpdateRing();
            HideHistory();CloseBubble();instruction.Clear();reply.Text="和奶蛙说句话…";
            if(answer!=null){sourceLinks.UnionWith(PetAgent.ArchivedLinks(answer));SetAgentAnswer(answer);answerPane.ScrollToTop();}
            instruction.Focus();
        }}catch{SetAgentAnswer("无法读取聊天记录。");}
    }
}
