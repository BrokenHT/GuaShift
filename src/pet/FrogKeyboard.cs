using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

sealed partial class Frog {
    readonly Image keyboardImage=new Image();
    readonly WriteableBitmap keyboardBitmap=new WriteableBitmap(400,440,96,96,PixelFormats.Pbgra32,null);
    readonly byte[] tilePixels=new byte[250*300*4];
    BitmapSource lastHead,lastLeft,lastRight;

    // Sprite coordinates. Joining the three regions before WPF resamples the
    // picture prevents fractional window scales from exposing tile boundaries.
    void CopyTile(Image tile,ref BitmapSource last,int x,int y){
        var source=(BitmapSource)tile.Source;
        if(source==last)return;
        last=source;
        BitmapSource pixels=source.Format==PixelFormats.Pbgra32?source:new FormatConvertedBitmap(source,PixelFormats.Pbgra32,null,0);
        int stride=pixels.PixelWidth*4;
        pixels.CopyPixels(tilePixels,stride,0);
        keyboardBitmap.WritePixels(new Int32Rect(x,y,pixels.PixelWidth,pixels.PixelHeight),tilePixels,stride,0);
    }
    void ComposeKeyboard(){
        CopyTile(face,ref lastHead,0,0);
        CopyTile(leftArm,ref lastLeft,150,140);
        CopyTile(rightArm,ref lastRight,0,140);
        if(keyboardImage.Source==null)keyboardImage.Source=keyboardBitmap;
    }
}
