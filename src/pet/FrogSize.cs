using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;

sealed partial class Frog {
    Window sizePopup;
    void SetPetScale(double value){
        value=Math.Max(.5,Math.Min(2,value));
        if(value==petScale)return;
        var source=PresentationSource.FromVisual(this);
        if(source==null)return;
        var bounds=System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(this).Handle).WorkingArea;
        var dpi=source.CompositionTarget.TransformFromDevice;
        Point min=dpi.Transform(new Point(bounds.Left,bounds.Top)),max=dpi.Transform(new Point(bounds.Right,bounds.Bottom));
        double bottom=(originalPetTop??Top)+Height,center=Left+Width/2;
        placingCommand=true;
        try {
            petScale=value;Width=stage.Width*value;Height=stage.Height*value;
            Left=Math.Max(min.X,Math.Min(max.X-Width,center-Width/2));
            Top=Math.Max(min.Y,Math.Min(max.Y-Height,bottom-Height));
            originalPetTop=null;
        } finally {placingCommand=false;}
        if(commandWindow!=null)PlaceCommandWindow(commandWindow);
    }
    void ShowSizeSlider(){
        if(sizePopup!=null){sizePopup.Activate();return;}
        var w=new Window{Title="奶蛙大小",Width=246,Height=80,WindowStyle=WindowStyle.None,ResizeMode=ResizeMode.NoResize,
            AllowsTransparency=true,Background=Brushes.Transparent,ShowInTaskbar=false,Topmost=true,WindowStartupLocation=WindowStartupLocation.Manual};
        var stack=new StackPanel();
        var label=new TextBlock{FontSize=13,Margin=new Thickness(2,0,0,4)};
        var slider=new Slider{Minimum=.5,Maximum=2,Value=petScale,SmallChange=.01,LargeChange=.1,Height=30,IsMoveToPointEnabled=true,Tag=Icon};
        System.Windows.Automation.AutomationProperties.SetName(slider,"奶蛙大小");
        slider.Template=(ControlTemplate)XamlReader.Parse(@"<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='Slider'>
          <Grid Background='Transparent'>
            <Border Background='#B8A781' CornerRadius='2' Height='4' Margin='12,0'/>
            <Track x:Name='PART_Track' Orientation='Horizontal' Focusable='False'>
              <Track.DecreaseRepeatButton><RepeatButton Opacity='0' Focusable='False' Command='Slider.DecreaseLarge'/></Track.DecreaseRepeatButton>
              <Track.Thumb><Thumb Width='27' Height='27'><Thumb.Template><ControlTemplate TargetType='Thumb'><Image Source='{Binding Tag, RelativeSource={RelativeSource AncestorType=Slider}}' Stretch='Uniform'/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
              <Track.IncreaseRepeatButton><RepeatButton Opacity='0' Focusable='False' Command='Slider.IncreaseLarge'/></Track.IncreaseRepeatButton>
            </Track>
          </Grid></ControlTemplate>");
        Action refresh=delegate{label.Text="奶蛙大小   "+Math.Round(slider.Value*100)+"%";};
        refresh();slider.ValueChanged+=delegate{SetPetScale(slider.Value);refresh();};
        stack.Children.Add(label);stack.Children.Add(slider);
        w.Content=new Border{CornerRadius=new CornerRadius(14),BorderThickness=new Thickness(1),BorderBrush=Brushes.Black,Background=Brushes.White,Padding=new Thickness(15,8,15,6),Child=stack};
        var cursor=System.Windows.Forms.Cursor.Position;
        var screen=System.Windows.Forms.Screen.FromPoint(cursor).WorkingArea;
        var hwnd=new WindowInteropHelper(w).EnsureHandle();
        var transform=HwndSource.FromHwnd(hwnd).CompositionTarget.TransformFromDevice;
        var mouse=transform.Transform(new Point(cursor.X,cursor.Y));
        var min=transform.Transform(new Point(screen.Left,screen.Top));var max=transform.Transform(new Point(screen.Right,screen.Bottom));
        w.Left=Math.Max(min.X,Math.Min(max.X-w.Width,mouse.X-w.Width/2));
        w.Top=Math.Max(min.Y,Math.Min(max.Y-w.Height,mouse.Y-w.Height-6));
        sizePopup=w;double initial=petScale;
        w.Deactivated+=delegate{if(w.IsVisible)w.Close();};
        w.PreviewKeyDown+=delegate(object sender,System.Windows.Input.KeyEventArgs e){if(e.Key==System.Windows.Input.Key.Escape)w.Close();};
        w.Closed+=delegate{sizePopup=null;if(initial!=petScale){RememberPosition();SaveSettings();}};
        w.Show();w.Activate();slider.Focus();
    }
}
