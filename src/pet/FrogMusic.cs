using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

sealed partial class Frog {
    readonly MusicMonitor monitor=new MusicMonitor();
    readonly Point[] earAnchors=new Point[LaughFrames+16];
    readonly List<Note> notes=new List<Note>();
    sealed class Note {public TextBlock Glyph;public Point Start;public long Birth;public double Drift;}
    readonly Dictionary<string,Point> commandEars=new Dictionary<string,Point>();
    MusicState musicState;
    bool monitoring,closingMusic,queuedLaugh;
    const int Worn=83;
    double wearPosition;
    int wearFrame=-1;
    long wearClock,lastBeat,nextNote;
    double beatPhase;
    bool ChangingHeadset {get{return wearPosition!=(musicState==MusicState.Absent?0:Worn);}}
    void InitializeMusic(){
        using(var input=new StreamReader(Resource("music-anchors.txt"))){
            for(int i=0;i<earAnchors.Length;i++){
                string[] p=input.ReadLine().Split(' ');
                earAnchors[i]=new Point(double.Parse(p[0],CultureInfo.InvariantCulture)*Width/400,double.Parse(p[1],CultureInfo.InvariantCulture)*Height/440);
            }
        }
        using(var input=new StreamReader(Resource("command-ears.txt"))){
            string line;while((line=input.ReadLine())!=null){
                string[] parts=line.Split(' ');
                commandEars.Add(parts[0],new Point(double.Parse(parts[1],CultureInfo.InvariantCulture)*stage.Width/400,double.Parse(parts[2],CultureInfo.InvariantCulture)*stage.Height/440));
            }
        }
    }
    void WatchMusic(){
        if(monitoring)return;monitoring=true;
        monitor.Start(delegate(MusicState state){
            if(!Dispatcher.HasShutdownStarted)Dispatcher.BeginInvoke(new Action(delegate{if(!closingMusic)SetMusic(state,clock.ElapsedMilliseconds);}));
        });
    }
    void SetMusic(MusicState state,long now){
        if(state==musicState)return;
        if(!ChangingHeadset)wearClock=now;
        musicState=state;lastBeat=now;
        if(state!=MusicState.Playing){ClearNotes();beatPhase=0;}
        else nextNote=now+530;
        if(trayHidden){wearPosition=state==MusicState.Absent?0:Worn;wearFrame=-1;return;}
        Paint(now);
    }
    static BitmapImage ReadFrame(string name){
        using(var stream=Resource(name+".png")){
            var image=new BitmapImage();image.BeginInit();image.CacheOption=BitmapCacheOption.OnLoad;
            image.StreamSource=stream;image.EndInit();image.Freeze();return image;
        }
    }
    void KeyboardVisible(bool visible){
        keyboardImage.Visibility=visible?Visibility.Visible:Visibility.Hidden;
        laughImage.Visibility=visible?Visibility.Hidden:Visibility.Visible;
    }
    bool ShowWear(long now){
        if(laughStart>=0){wearClock=now;return false;}
        if(ChangingHeadset){
            double previous=wearPosition,delta=Math.Max(0,now-wearClock)*.03;
            bool takingOff=musicState==MusicState.Absent;
            wearPosition=Math.Max(0,Math.Min(Worn,wearPosition+(takingOff?-delta:delta)));
            // The pause at chest height is for inspection when putting them on.
            if(takingOff && previous>=47 && wearPosition<47)wearPosition=Math.Max(0,wearPosition-13);
            wearClock=now;
            if(ChangingHeadset){
                int frame=(int)Math.Round(wearPosition);
                if(frame!=wearFrame){
                    if(wearFrame<0){ClearPops();ClearNotes();leftHand.Queued=rightHand.Queued=-1;}
                    KeyboardVisible(false);DrawSequenceFrame("wear"+frame.ToString("D2"));wearFrame=frame;
                }
                timer.Interval=TimeSpan.FromMilliseconds(28);timer.Start();return true;
            }
        }
        if(wearFrame>=0){
            wearFrame=-1;laughImage.Source=null;KeyboardVisible(true);
            turn=0;glance=Glance.Waiting;nextGlance=now+IdleDelay;lastBeat=now;
            if(queuedLaugh){queuedLaugh=false;StartLaugh(now);return true;}
        }
        wearClock=now;return false;
    }
    BitmapImage Head(int pose,int blink){
        string name="musicH"+pose+"_"+blink;
        return Tile(name);
    }
    void DrawMusicHead(int gaze,int blink,long now){
        if(wearPosition!=Worn){face.Source=Tile("H"+gaze+"_"+blink);return;}
        bool playing=musicState==MusicState.Playing;
        if(playing)beatPhase=(beatPhase+Math.Max(0,now-lastBeat)*(2*Math.PI/1850.0))%(Math.PI*2);
        lastBeat=now;
        int anchor=gaze;
        if(playing && gaze==0){
            anchor=(int)Math.Round(13+1.55*Math.Sin(beatPhase));
            face.Source=Head(anchor,blink);
        }else face.Source=Head(gaze,blink);
        UpdateNotes(now,earAnchors[LaughFrames+anchor]);
    }
    void ClearNotes(){foreach(var note in notes)stage.Children.Remove(note.Glyph);notes.Clear();}
    void UpdateNotes(long now,Point ear){
        if(musicState!=MusicState.Playing || wearPosition!=Worn)return;
        if(now>=nextNote){
            var glyph=new TextBlock {Text=random.Next(2)==0?"♪":"♫",FontFamily=new FontFamily("Segoe UI Symbol"),
                FontSize=random.Next(14,18),FontWeight=FontWeights.Bold,Foreground=random.Next(2)==0?Brushes.Teal:Brushes.DarkGoldenrod,IsHitTestVisible=false};
            notes.Add(new Note{Glyph=glyph,Birth=now,Start=new Point(Math.Min(stage.Width-32,ear.X+5),Math.Max(15,ear.Y-7)),Drift=8+random.Next(12)});
            stage.Children.Add(glyph);nextNote=now+random.Next(730,1550);
        }
        for(int i=notes.Count-1;i>=0;i--){
            var n=notes[i];double t=(now-n.Birth)/820.0;
            if(t>=1){stage.Children.Remove(n.Glyph);notes.RemoveAt(i);continue;}
            Canvas.SetLeft(n.Glyph,n.Start.X+t*n.Drift+2*Math.Sin(t*5));
            Canvas.SetTop(n.Glyph,Math.Max(0,n.Start.Y-t*25));
            n.Glyph.Opacity=Math.Min(1,Math.Min(t*8,(1-t)*3));
        }
    }
}
