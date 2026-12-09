using System;
using System.Collections.Generic;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

sealed class CommandShortcuts : DockPanel {
    readonly string path;
    readonly Action<string> execute;
    readonly Action<bool> editingChanged;
    readonly List<KeyValuePair<string,string>> items=new List<KeyValuePair<string,string>>();
    TextBox titleBox,commandBox;
    TextBlock saveError;
    public bool Managing { get; private set; }
    public bool Editing { get { return Managing || titleBox!=null; } }

    public CommandShortcuts(string path, Action<string> execute, Action<bool> editingChanged, Action<string> report) {
        this.path=path;this.execute=execute;this.editingChanged=editingChanged;
        try {
            foreach(string line in File.ReadAllLines(path)){
                string[] parts=line.Split('\t');
                if(parts.Length==2 && Valid(parts[0],24) && Valid(parts[1],128))
                    items.Add(new KeyValuePair<string,string>(parts[0],parts[1]));
            }
        } catch(FileNotFoundException){ AddDefaults(); }
          catch(DirectoryNotFoundException){ AddDefaults(); }
          catch(IOException){ IsEnabled=false;report("暂时读不到快捷指令。"); }
          catch(UnauthorizedAccessException){ IsEnabled=false;report("没有读取快捷指令的权限。"); }
        ShowList();
    }
    void AddDefaults(){
        items.Add(new KeyValuePair<string,string>("任务管理器","打开任务管理器"));
        items.Add(new KeyValuePair<string,string>("下载","打开下载目录"));
        items.Add(new KeyValuePair<string,string>("本机 IP","查看本机IP"));
    }
    static bool Valid(string value,int max){
        return !string.IsNullOrWhiteSpace(value) && value.Length<=max && value.IndexOfAny(new[]{'\r','\n','\t'})<0;
    }
    static ControlTemplate CreateButtonTemplate(){
        var edge=new FrameworkElementFactory(typeof(Border));
        edge.SetValue(Border.CornerRadiusProperty,new CornerRadius(8));
        edge.SetValue(Border.BackgroundProperty,Brushes.WhiteSmoke);
        edge.SetValue(Border.PaddingProperty,new Thickness(7,1,7,1));
        var content=new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(VerticalAlignmentProperty,VerticalAlignment.Center);
        content.SetValue(HorizontalAlignmentProperty,HorizontalAlignment.Center);
        edge.AppendChild(content);
        var template=new ControlTemplate(typeof(Button)){VisualTree=edge};
        edge.Name="edge";
        foreach(var property in new[]{UIElement.IsMouseOverProperty,UIElement.IsKeyboardFocusedProperty}){
            var trigger=new Trigger{Property=property,Value=true};
            trigger.Setters.Add(new Setter(Border.BackgroundProperty,Brushes.Gainsboro,"edge"));
            template.Triggers.Add(trigger);
        }
        var pressed=new Trigger{Property=Button.IsPressedProperty,Value=true};
        pressed.Setters.Add(new Setter(Border.BackgroundProperty,Brushes.Silver,"edge"));
        template.Triggers.Add(pressed);
        return template;
    }
    static readonly ControlTemplate chipTemplate=CreateButtonTemplate();
    internal static Button ButtonFor(object label){
        return new Button{Content=label,Template=chipTemplate,Height=24,FontSize=12,Margin=new Thickness(0,0,4,0),
            VerticalAlignment=VerticalAlignment.Top,Cursor=Cursors.Hand};
    }
    void ShowList(){
        Children.Clear();titleBox=commandBox=null;saveError=null;Managing=false;
        var edit=ButtonFor("编辑");
        edit.ToolTip="添加、修改或删除快捷指令";
        edit.Click+=delegate {ShowManager();};
        SetDock(edit,Dock.Right);Children.Add(edit);
        var chips=new StackPanel{Orientation=Orientation.Horizontal};
        foreach(var item in items){
            string text=item.Value;
            var chip=ButtonFor(item.Key);chip.ToolTip=text;
            chip.Click+=delegate {execute(text);};chips.Children.Add(chip);
        }
        var scroll=new ScrollViewer{Content=chips,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility=ScrollBarVisibility.Disabled,Focusable=false};
        scroll.PreviewMouseWheel+=delegate(object sender,MouseWheelEventArgs e){
            if(scroll.ScrollableWidth>0){scroll.ScrollToHorizontalOffset(scroll.HorizontalOffset-Math.Sign(e.Delta)*72);e.Handled=true;}
        };
        Children.Add(scroll);
    }
    void ShowManager(){
        Children.Clear();titleBox=commandBox=null;Managing=true;editingChanged(true);
        var header=new DockPanel{Margin=new Thickness(0,3,0,5)};
        SetDock(header,Dock.Top);Children.Add(header);
        var done=ButtonFor("完成");
        done.Click+=delegate {CancelEdit();};SetDock(done,Dock.Right);header.Children.Add(done);
        var add=ButtonFor("添加指令");
        add.Click+=delegate {Edit(-1);};SetDock(add,Dock.Right);header.Children.Add(add);
        header.Children.Add(new TextBlock{Text="快捷指令",VerticalAlignment=VerticalAlignment.Center});
        saveError=new TextBlock{FontSize=11,Visibility=Visibility.Collapsed};
        SetDock(saveError,Dock.Bottom);Children.Add(saveError);
        var rows=new StackPanel();
        for(int i=0;i<items.Count;i++){
            int index=i;
            var item=items[i];
            var row=new DockPanel{Margin=new Thickness(0,1,0,2)};
            var remove=ButtonFor("删除");
            AutomationProperties.SetName(remove,"删除 "+item.Key);
            remove.Click+=delegate {Commit(index,true);};SetDock(remove,Dock.Right);row.Children.Add(remove);
            var change=ButtonFor("修改");
            AutomationProperties.SetName(change,"修改 "+item.Key);
            change.Click+=delegate {Edit(index);};SetDock(change,Dock.Right);row.Children.Add(change);
            row.Children.Add(new TextBlock{Text=item.Key,ToolTip=item.Value,VerticalAlignment=VerticalAlignment.Center,
                TextTrimming=TextTrimming.CharacterEllipsis});
            rows.Children.Add(row);
        }
        if(items.Count==0)rows.Children.Add(new TextBlock{Text="暂无快捷指令",Foreground=Brushes.DimGray});
        Children.Add(new ScrollViewer{Content=rows,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
        done.Focus();
    }
    void Edit(int index){
        Children.Clear();Managing=false;editingChanged(true);
        var form=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
        Children.Add(form);
        titleBox=new TextBox{MaxLength=24,Text=index<0?"":items[index].Key};
        commandBox=new TextBox{MaxLength=128,Text=index<0?"":items[index].Value};
        var first=EditorRow(form,"名称",titleBox);
        var second=EditorRow(form,"指令",commandBox);
        saveError=new TextBlock{FontSize=11,Visibility=Visibility.Collapsed};form.Children.Add(saveError);
        var cancel=ButtonFor("取消");cancel.Click+=delegate {CancelEdit();};first.Children.Add(cancel);
        if(index>=0){
            var remove=ButtonFor("删除");remove.Click+=delegate {Commit(index,true);};first.Children.Add(remove);
        }
        var save=ButtonFor("保存");save.IsDefault=true;
        Action validate=delegate {save.IsEnabled=Valid(titleBox.Text.Trim(),24)&&Valid(commandBox.Text.Trim(),128);};
        titleBox.TextChanged+=delegate {validate();};commandBox.TextChanged+=delegate {validate();};
        validate();save.Click+=delegate {Commit(index,false);};second.Children.Add(save);
        titleBox.Focus();titleBox.SelectAll();
    }
    static StackPanel EditorRow(Panel form,string label,TextBox field){
        var row=new DockPanel{Margin=new Thickness(0,2,0,2)};form.Children.Add(row);
        var buttons=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(6,0,0,0)};
        SetDock(buttons,Dock.Right);row.Children.Add(buttons);
        row.Children.Add(new TextBlock{Text=label,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,6,0)});
        AutomationProperties.SetName(field,label);field.Height=25;field.VerticalContentAlignment=VerticalAlignment.Center;
        row.Children.Add(field);return buttons;
    }
    void Commit(int index,bool remove){
        var next=new List<KeyValuePair<string,string>>(items);
        if(remove)next.RemoveAt(index);
        else {
            var pair=new KeyValuePair<string,string>(titleBox.Text.Trim(),commandBox.Text.Trim());
            if(!Valid(pair.Key,24)||!Valid(pair.Value,128))return;
            if(index<0)next.Add(pair);else next[index]=pair;
        }
        string tmp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            try {
                File.WriteAllLines(tmp,next.ConvertAll(x=>x.Key+"\t"+x.Value));
                if(File.Exists(path))File.Replace(tmp,path,null);else File.Move(tmp,path);
            } finally {if(File.Exists(tmp))File.Delete(tmp);}
        } catch(IOException){saveError.Text="保存失败，请检查文件是否可写。";saveError.Visibility=Visibility.Visible;return;}
          catch(UnauthorizedAccessException){saveError.Text="没有保存快捷指令的权限。";saveError.Visibility=Visibility.Visible;return;}
        items.Clear();items.AddRange(next);
        if(Managing)ShowManager();else CancelEdit();
    }
    public void CancelEdit(){ShowList();editingChanged(false);}
}
