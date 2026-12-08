#import "Pet.h"
#import <ServiceManagement/ServiceManagement.h>

enum { LaughFrames = 155 };

static int limit(int value,int lo,int hi) { return MIN(hi,MAX(lo,value)); }
static int randomDelay(int low,int high) { return low+(int)arc4random_uniform((uint32_t)(high-low+1)); }
static NSString *resource(NSString *name) { return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:name]; }

@interface PetView : NSView
@property(weak) Pet *pet;
@property NSPoint start, origin;
@property BOOL dragged;
@end
@interface Pet ()
@property(strong) NSCache<NSString *,NSImage *> *images;
@property(strong) NSImage *sequenceImage;
@property(copy) NSString *sequenceName;
@property(strong) dispatch_source_t pressure;
@property(strong) NSTimer *timer,*musicTimer;
@property(strong) NSSound *tap,*voice;
@property(strong) NSMutableArray *effects;
@property(strong) NSMutableSet *heard;
@property(strong) NSArray *anchors;
@property(strong) NSDictionary *commandEars;
@property(strong) NSImage *keyboard;
@property(copy) NSArray *keyboardParts;
@property(strong) NSData *mask;
@property double wear,lastTick,laughStart,blinkAt,glanceAt,nextNote,lastTap,glanceReturn,returnAmount;
@property double leftAt,rightAt;
@property int leftFinger,rightFinger;
@property int queuedLeft,queuedRight;
@property MusicState music;
@property BOOL queuedLaugh;
@property CFMachPortRef keyTap;
@property CFRunLoopSourceRef keySource;
- (void)draw;
@end
@implementation PetView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)drawRect:(NSRect)rect { NSRectFillUsingOperation(rect,NSCompositingOperationClear);[self.pet draw]; }
- (void)mouseDown:(NSEvent *)event { self.start=NSEvent.mouseLocation; self.origin=self.window.frame.origin; self.dragged=NO; }
- (void)mouseDragged:(NSEvent *)event {
    NSPoint p=NSEvent.mouseLocation; CGFloat dx=p.x-self.start.x,dy=p.y-self.start.y;
    if (!self.dragged && hypot(dx,dy)<3) return;
    self.dragged=YES; [self.window setFrameOrigin:NSMakePoint(self.origin.x+dx,self.origin.y+dy)]; [self.pet placeDialog];
}
- (void)mouseUp:(NSEvent *)event {
    if (self.dragged) { [self.pet persistPosition]; return; }
    NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    int x=floor(p.x*400/self.bounds.size.width),y=floor(p.y*440/self.bounds.size.height);
    if (x<0||x>=400||y<0||y>=440) return;
    const uint8_t *bits=self.pet.mask.bytes; unsigned i=y*400+x;
    if (bits && (bits[i>>3]&(1<<(i&7)))) [self.pet laugh];
}
- (void)rightMouseUp:(NSEvent *)event { if(self.pet.panel)[self.pet closeDialog];else [self.pet openDialog]; }
@end

@interface IconSliderCell : NSSliderCell
@property(strong) NSImage *icon;
@end
@implementation IconSliderCell
- (void)drawKnob:(NSRect)knob {
    NSRect r=NSMakeRect(NSMidX(knob)-9,NSMidY(knob)-9,18,18);
    [self.icon drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
@end

static CGEventRef pressEvent(CGEventTapProxy proxy,CGEventType type,CGEventRef event,void *context) {
    Pet *pet=(__bridge Pet *)context;
    if(type==kCGEventTapDisabledByTimeout || type==kCGEventTapDisabledByUserInput) {
        if (pet.keyTap) CGEventTapEnable(pet.keyTap,true);
    } else if(type==kCGEventKeyDown && !pet.panel.isKeyWindow && !pet.hidden) {
        UniChar chars[4];UniCharCount count=0;
        CGEventKeyboardGetUnicodeString(event,4,&count,chars);
        NSString *key=count==1 && chars[0]<128 ? [NSString stringWithCharacters:chars length:1] : @"";
        [pet onKey:key];
    }
    return event;
}

@implementation Pet
- (void)installKeyboardMonitor {
    if(self.keyTap || !CGPreflightListenEventAccess())return;
    self.keyTap=CGEventTapCreate(kCGSessionEventTap,kCGTailAppendEventTap,kCGEventTapOptionListenOnly,CGEventMaskBit(kCGEventKeyDown),pressEvent,(__bridge void *)self);
    if(self.keyTap){
        self.keySource=CFMachPortCreateRunLoopSource(NULL,self.keyTap,0);
        CFRunLoopAddSource(CFRunLoopGetMain(),self.keySource,kCFRunLoopCommonModes);CGEventTapEnable(self.keyTap,true);
    }
}
- (void)keyboardPermission:(id)sender {
    CGRequestListenEventAccess();[self installKeyboardMonitor];
    if(!self.keyTap)[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"]];
}
- (NSMenuItem *)add:(NSString *)title selector:(SEL)action menu:(NSMenu *)menu {
    NSMenuItem *item=[menu addItemWithTitle:title action:action keyEquivalent:@""];item.target=self;return item;
}
- (void)menuWillOpen:(NSMenu *)menu {
    SMAppServiceStatus status=SMAppService.mainAppService.status;
    self.startup.state=status==SMAppServiceStatusEnabled?NSControlStateValueOn:status==SMAppServiceStatusRequiresApproval?NSControlStateValueMixed:NSControlStateValueOff;
    for(NSMenuItem *item in menu.itemArray)if(item.representedObject)item.state=[self.prefs boolForKey:item.representedObject];
}
- (void)toggleLogin:(NSMenuItem *)item {
    SMAppService *service=SMAppService.mainAppService; NSError *error=nil;
    if(service.status==SMAppServiceStatusRequiresApproval){[SMAppService openSystemSettingsLoginItems];return;}
    BOOL enabled=service.status==SMAppServiceStatusEnabled;
    BOOL ok=enabled?[service unregisterAndReturnError:&error]:[service registerAndReturnError:&error];
    if(!ok && error)[NSApp presentError:error];
    else if(service.status==SMAppServiceStatusRequiresApproval)[SMAppService openSystemSettingsLoginItems];
    [self menuWillOpen:self.status.menu];
}
- (void)toggleOption:(NSMenuItem *)item {
    NSString *key=item.representedObject;BOOL enabled=![self.prefs boolForKey:key];[self.prefs setBool:enabled forKey:key];item.state=enabled;
    if(!enabled && [key isEqual:@"laughSound"])[self.voice stop];
    if(!enabled && [key isEqual:@"letters"])[self.effects removeAllObjects];[self wake];
}
- (void)makeMenu {
    self.status=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *small=[self.icon copy];small.size=NSMakeSize(20,20);self.status.button.image=small;self.status.button.toolTip=@"奶蛙键盘桌宠";
    NSMenu *m=[NSMenu new];m.delegate=self;
    [self add:@"显示奶蛙" selector:@selector(restore) menu:m];[self add:@"和奶蛙说话…" selector:@selector(openDialog) menu:m];
    [self add:@"隐藏奶蛙" selector:@selector(hidePet) menu:m];
    NSMenu *sizes=[NSMenu new];NSMenuItem *scale=[m addItemWithTitle:@"调节奶蛙大小" action:nil keyEquivalent:@""];scale.submenu=sizes;
    NSSlider *slider=[[NSSlider alloc]initWithFrame:NSMakeRect(12,4,166,24)];IconSliderCell *cell=[IconSliderCell new];cell.icon=self.icon;slider.cell=cell;
    slider.minValue=.5;slider.maxValue=2;slider.doubleValue=[self.prefs doubleForKey:@"scale"];slider.continuous=YES;slider.target=self;slider.action=@selector(resize:);
    NSView *holder=[[NSView alloc]initWithFrame:NSMakeRect(0,0,190,32)];[holder addSubview:slider];NSMenuItem *row=[NSMenuItem new];row.view=holder;[sizes addItem:row];
    [m addItem:NSMenuItem.separatorItem];
    for(NSArray *pair in @[@[@"敲击音",@"tap"],@[@"弹出字母和数字",@"letters"],@[@"大笑音效",@"laughSound"]]){
        NSMenuItem *item=[self add:pair[0] selector:@selector(toggleOption:) menu:m];item.representedObject=pair[1];
    }
    self.startup=[self add:@"开机自启动" selector:@selector(toggleLogin:) menu:m];[self add:@"键盘输入监控权限…" selector:@selector(keyboardPermission:) menu:m];
    [m addItem:NSMenuItem.separatorItem];[m addItemWithTitle:@"退出奶蛙" action:@selector(terminate:) keyEquivalent:@""];self.status.menu=m;
}
- (void)resize:(NSSlider *)slider {
    double s=slider.doubleValue; NSRect f=self.window.frame; NSSize size=NSMakeSize(280*s,308*s);
    f.origin.x+=(f.size.width-size.width)/2; f.size=size;
    [self.window setFrame:f display:YES];[self constrain];[self persistPosition];[self.prefs setDouble:s forKey:@"scale"];[self placeDialog];
}
- (void)constrain {
    NSScreen *screen=self.window.screen?:NSScreen.mainScreen;NSRect a=screen.visibleFrame,f=self.window.frame;
    f.origin.x=MAX(NSMinX(a),MIN(NSMaxX(a)-f.size.width,f.origin.x));f.origin.y=MAX(NSMinY(a),MIN(NSMaxY(a)-f.size.height,f.origin.y));
    [self.window setFrameOrigin:f.origin];
}
- (void)persistPosition { [self.prefs setObject:NSStringFromPoint(self.window.frame.origin) forKey:@"position"]; }
- (void)restore { self.hidden=NO;[self.window orderFrontRegardless];[self wake]; }
- (void)discardFrames {
    [self.images removeAllObjects];self.sequenceImage=nil;self.sequenceName=nil;self.keyboard=nil;self.keyboardParts=nil;
}
- (void)hidePet { [self closeDialog];self.hidden=YES;[self.window orderOut:nil];[self.timer invalidate];[self.voice stop];self.laughStart=-1;[self discardFrames]; }
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.prefs=NSUserDefaults.standardUserDefaults;
    [self.prefs registerDefaults:@{@"scale":@1,@"tap":@YES,@"letters":@YES,@"laughSound":@YES}];
    self.icon=[[NSImage alloc]initWithContentsOfFile:resource(@"frog.png")];
    self.tap=[[NSSound alloc]initWithContentsOfFile:resource(@"tap.wav") byReference:NO];
    self.voice=[[NSSound alloc]initWithContentsOfFile:resource(@"step-laugh.wav") byReference:NO];
    self.mask=[NSData dataWithContentsOfFile:resource(@"frog-hit.bin")];
    self.images=[NSCache new];self.images.countLimit=12;self.images.totalCostLimit=3*1024*1024;
    self.pressure=dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,0,DISPATCH_MEMORYPRESSURE_WARN|DISPATCH_MEMORYPRESSURE_CRITICAL,dispatch_get_main_queue());
    __weak Pet *weakSelf=self;dispatch_source_set_event_handler(self.pressure,^{[weakSelf discardFrames];});dispatch_resume(self.pressure);
    self.effects=[NSMutableArray array];self.heard=[NSMutableSet set];
    self.anchors=[[NSString stringWithContentsOfFile:resource(@"music-anchors.txt") encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    NSMutableDictionary *ears=[NSMutableDictionary dictionary];
    for(NSString *line in [[NSString stringWithContentsOfFile:resource(@"command-ears.txt") encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]){
        NSArray *parts=[line componentsSeparatedByString:@" "];if(parts.count==3)ears[parts[0]]=[NSString stringWithFormat:@"%@ %@",parts[1],parts[2]];
    }self.commandEars=ears;
    double s=MAX(.5,MIN(2,[self.prefs doubleForKey:@"scale"])); NSRect area=NSScreen.mainScreen.visibleFrame;
    NSRect frame=NSMakeRect(NSMaxX(area)-280*s-12,NSMinY(area)+5,280*s,308*s);
    NSString *saved=[self.prefs stringForKey:@"position"];if(saved)frame.origin=NSPointFromString(saved);
    self.window=[[NSWindow alloc]initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed=NO;self.window.opaque=NO;self.window.hasShadow=NO;self.window.backgroundColor=NSColor.clearColor;self.window.level=NSFloatingWindowLevel;
    self.window.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary;
    PetView *view=[[PetView alloc]initWithFrame:NSMakeRect(0,0,frame.size.width,frame.size.height)];view.pet=self;self.window.contentView=view;
    self.queuedLeft=self.queuedRight=-1;self.laughStart=self.leftAt=self.rightAt=-100;self.lastTick=nowSeconds();self.blinkAt=self.lastTick+3;self.glanceAt=self.lastTick+12;
    [self constrain];[self makeMenu];[self restore];
    if(![self.prefs boolForKey:@"loginConfigured"]){
        SMAppService *service=SMAppService.mainAppService;
        if(service.status!=SMAppServiceStatusNotRegistered || [service registerAndReturnError:nil])[self.prefs setBool:YES forKey:@"loginConfigured"];
    }
    [self installKeyboardMonitor];
    if(!self.keyTap && ![self.prefs boolForKey:@"askedForKeys"]){
        [self.prefs setBool:YES forKey:@"askedForKeys"];CGRequestListenEventAccess();
    }
    self.musicTimer=[NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *timer){
        [self installKeyboardMonitor];MusicState state=readMusicState(self.heard);
        if(state!=self.music){self.music=state;if(state!=MusicPlaying)[self.effects removeAllObjects];[self wake];}
    }];
}
- (void)applicationWillTerminate:(NSNotification *)n {
    [self.timer invalidate];[self.musicTimer invalidate];if(self.keySource){CFRunLoopRemoveSource(CFRunLoopGetMain(),self.keySource,kCFRunLoopCommonModes);CFRelease(self.keySource);}
    if(self.keyTap){CFMachPortInvalidate(self.keyTap);CFRelease(self.keyTap);}
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)flag { [self restore];return YES; }
- (void)onKey:(NSString *)key {
    if(self.gesture || self.laughStart>=0 || (self.wear>0 && self.wear<83))return;
    double t=nowSeconds();double elapsed=t-self.glanceAt;
    self.returnAmount=elapsed>=0&&elapsed<3.1?MAX(0,MIN(1,MIN(elapsed/.45,(3.1-elapsed)/.45))):0;self.glanceReturn=t;self.glanceAt=t+12;
    NSString *k=key.uppercaseString;BOOL literal=k.length==1&&[@"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ" containsString:k];
    BOOL left=literal?[@"12345QWERTASDFGZXCVB" containsString:k]:self.leftAt<self.rightAt;
    int f=!literal?0:[@"1QAZ0P" containsString:k]?3:[@"2WSX9OL" containsString:k]?2:[@"3EDC8IK" containsString:k]?1:0;
    if(left){
        if(t-self.leftAt<.144)self.queuedLeft=f;else{self.leftAt=t;self.leftFinger=f;self.queuedLeft=-1;}
    }else{
        if(t-self.rightAt<.144)self.queuedRight=f;else{self.rightAt=t;self.rightFinger=f;self.queuedRight=-1;}
    }
    if(literal && [self.prefs boolForKey:@"letters"])[self effect:key at:NSMakePoint(left?165:102,210) time:t];
    if([self.prefs boolForKey:@"tap"]&&t-self.lastTap>.036){self.lastTap=t;[self.tap stop];[self.tap play];}
    [self wake];
}
- (void)effect:(NSString *)text at:(NSPoint)p time:(double)t {
    if(self.effects.count>=8)[self.effects removeObjectAtIndex:0];
    [self.effects addObject:@{@"text":text,@"p":[NSValue valueWithPoint:p],@"t":@(t),@"drift":@(randomDelay(-18,18))}];
}
- (void)laugh {
    if(self.gesture || self.laughStart>=0)return;
    if((self.music!=MusicAbsent && self.wear<83)||(self.music==MusicAbsent && self.wear>0)){self.queuedLaugh=YES;return;}
    self.queuedLeft=self.queuedRight=-1;self.laughStart=nowSeconds();[self.effects removeAllObjects];if([self.prefs boolForKey:@"laughSound"]){[self.voice stop];[self.voice play];}[self wake];
}
- (void)pose:(NSString *)name {
    if([self.gesture isEqual:name])return;
    double t=nowSeconds();self.originStep=[self.gesture isEqual:@"think"]?MIN(9,1+(t-self.gestureStart)/.045):0;
    if(!name&&self.originStep>0)name=@"lowerHand";
    self.gesture=name;self.gestureStart=t;self.laughStart=-1;[self.voice stop];[self.effects removeAllObjects];[self wake];
}
- (NSString *)commandPose:(double)t {
    double a=t-self.gestureStart;NSString *kind=self.gesture;int f=1;
    if([kind isEqual:@"lowerHand"]){kind=@"think";f=ceil(self.originStep-a/.032);if(f<1){self.gesture=nil;return nil;}}
    else if([kind isEqual:@"think"]){f=limit(1+a/.045,1,9);if(f==9&&fmod(a,3.3)>3.08)f=fmod(a,3.3)>3.22?11:10;}
    else if([kind isEqual:@"sad"]){
        double lift=self.originStep>0?(9-self.originStep)*.03:0;
        if(a<lift){kind=@"think";f=limit(self.originStep+a/.03,1,9);}
        else if(self.originStep>0 && a<lift+.57){kind=@"release";f=limit(1+(a-lift)/.038,1,15);}
        else {a-=lift+(self.originStep>0?.57:0);if(self.originStep==0&&a<.648)f=limit(1+a/.072,1,9);
            else {if(self.originStep==0)a-=.648;f=a<.25?9:a<.4?10:a<.58?11:12;
                if(a>2.15){int half=17-(int)((a-2.15)/.038);if(half<=0){self.gesture=nil;return nil;}f=(half&1)?30+half/2:12+half/2;}}}
    }else{
        double down=self.originStep*.032;
        if(a<down){kind=@"think";f=limit(ceil(self.originStep-a/.032),1,9);}
        else {a-=down;f=limit(1+a/.045,1,9);if(a>1.85){f=9-(int)((a-1.85)/.032);if(f<1){self.gesture=nil;return nil;}}}
    }
    return [NSString stringWithFormat:@"%@%d",kind,f];
}
- (void)wake {
    [self.timer invalidate];if(self.hidden)return;
    [self.window.contentView setNeedsDisplay:YES];
}
- (NSImage *)image:(NSString *)name size:(NSSize)size {
    NSImage *img=[self.images objectForKey:name];
    if(!img){img=[[NSImage alloc]initWithContentsOfFile:resource([NSString stringWithFormat:@"frames/%@.png",name])];if(!img)return nil;
        [self.images setObject:img forKey:name cost:(NSUInteger)(size.width*size.height*4)];}
    return img;
}
- (void)sprite:(NSString *)name in:(NSRect)r {
    if(![self.sequenceName isEqual:name]){
        self.sequenceImage=nil;
        self.sequenceImage=[[NSImage alloc]initWithContentsOfFile:resource([NSString stringWithFormat:@"frames/%@.png",name])];
        self.sequenceImage.cacheMode=NSImageCacheNever;self.sequenceName=name;
    }
    [self.sequenceImage drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
- (void)drawKeyboardParts:(NSArray *)parts {
    if(![self.keyboardParts isEqual:parts]){
        NSBitmapImageRep *pixels=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:NULL pixelsWide:400 pixelsHigh:440 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:pixels];
        NSRect rects[]={NSMakeRect(0,300,400,140),NSMakeRect(0,0,150,300),NSMakeRect(150,0,250,300)};
        for(int i=0;i<3;i++)[[self image:parts[i] size:rects[i].size] drawInRect:rects[i] fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1 respectFlipped:NO hints:nil];
        [NSGraphicsContext restoreGraphicsState];
        NSImage *joined=[[NSImage alloc]initWithSize:NSMakeSize(400,440)];[joined addRepresentation:pixels];self.keyboard=joined;self.keyboardParts=[parts copy];
    }
    [self.keyboard drawInRect:NSMakeRect(0,0,400,440) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
- (void)draw {
    double t=nowSeconds(),dt=MIN(.2,MAX(0,t-self.lastTick));self.lastTick=t;
    double target=self.music==MusicAbsent?0:83;
    BOOL wearing=self.wear!=target && self.laughStart<0 && !self.gesture;
    if(wearing)self.wear+=copysign(MIN(fabs(target-self.wear),dt*30),target-self.wear);
    if(self.queuedLaugh && self.wear==target){self.queuedLaugh=NO;[self laugh];}
    NSString *full=nil,*ear=nil;BOOL fast=wearing;double next=60;
    if(self.laughStart>=0){int f=(int)((t-self.laughStart)*30);
        if(f<LaughFrames){full=[NSString stringWithFormat:@"%@%03d",self.wear==83?@"musicLaugh":@"laugh",f];ear=self.anchors[f];fast=YES;}
        else{self.laughStart=-1;self.glanceAt=t+12;}
    }else if(self.gesture){
        NSString *p=[self commandPose:t];if(p){full=[NSString stringWithFormat:@"cmd%@%@",self.wear==83?@"Music":@"",p];ear=self.commandEars[p];fast=YES;
            if([self.gesture isEqual:@"think"] && t-self.gestureStart>.405){double phase=fmod(t-self.gestureStart,3.3);
                fast=NO;next=phase<3.08?3.08-phase:phase<3.22?3.22-phase:3.3-phase;}
        }
    }else if(wearing){full=[NSString stringWithFormat:@"wear%02d",limit(lround(self.wear),0,83)];}
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *scale=[NSAffineTransform transform];[scale scaleXBy:self.window.contentView.bounds.size.width/400 yBy:self.window.contentView.bounds.size.height/440];[scale concat];
    NSGraphicsContext.currentContext.imageInterpolation=NSImageInterpolationHigh;
    if(full){[self sprite:full in:NSMakeRect(0,0,400,440)];}
    else{
        self.sequenceImage=nil;self.sequenceName=nil;
        if(self.queuedLeft>=0&&t-self.leftAt>=.144){self.leftAt=t;self.leftFinger=self.queuedLeft;self.queuedLeft=-1;}
        if(self.queuedRight>=0&&t-self.rightAt>=.144){self.rightAt=t;self.rightFinger=self.queuedRight;self.queuedRight=-1;}
        double a=t-self.glanceAt;if(a>=3.1){self.glanceAt=t+randomDelay(20,40);a=-1;}
        double turn=MAX(0,MIN(1,MIN(a/.45,(3.1-a)/.45)));turn=MAX(turn,self.returnAmount*MAX(0,1-(t-self.glanceReturn)/.15));
        double b=t-self.blinkAt;if(b>=.205){self.blinkAt=t+randomDelay(3,6);b=-1;}
        int blink=limit(lround(5*MIN(b/.072,(.205-b)/.108)),0,5),g=limit(lround(10*turn),0,10);
        if(self.wear==83 && self.music==MusicPlaying && !g)g=limit(lround(13+1.55*sin(t*2*M_PI/1.85)),11,15);
        NSMutableArray *parts=[NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%@%d_%d",self.wear==83?@"musicH":@"H",g,blink]];
        for(int i=0;i<2;i++){
            double elapsed=t-(i?self.leftAt:self.rightAt);NSString *side=i?@"L":@"R";
            NSString *key=elapsed<.144?[NSString stringWithFormat:@"%@%d_%d",side,i?self.leftFinger:self.rightFinger,limit(1+elapsed/.016,1,9)]:[side stringByAppendingString:@"rest"];
            [parts addObject:key];if(elapsed<.144)fast=YES;
        }
        [self drawKeyboardParts:parts];
        if(self.anchors.count>LaughFrames+g)ear=self.anchors[LaughFrames+g];
        fast|=b>=0 || (a>=0&&(a<.45||a>2.65)) || turn>0 && t-self.glanceReturn<.15;
        if(a<0)next=MIN(next,-a);else if(a<2.65)next=MIN(next,2.65-a);
        if(b<0)next=MIN(next,-b);
    }
    if(self.wear==83&&self.music==MusicPlaying){fast=YES;if(ear && t>=self.nextNote){
        NSArray *xy=[ear componentsSeparatedByString:@" "];if(xy.count>=2)[self effect:@"♪" at:NSMakePoint([xy[0] doubleValue],[xy[1] doubleValue]) time:t];self.nextNote=t+.8;
    }}
    for(NSDictionary *effect in self.effects.copy){
        double age=(t-[effect[@"t"] doubleValue])/.7;if(age>=1){[self.effects removeObject:effect];continue;}
        fast=YES;NSString *label=effect[@"text"];BOOL note=[label isEqual:@"♪"];NSPoint p=[effect[@"p"] pointValue];
        p.x+=age*[effect[@"drift"] doubleValue];p.y-=age*45;CGFloat opacity=MIN(1,3*(1-age));
        NSRect box=NSMakeRect(p.x-12,p.y-13,26,27);
        if(!note){NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6];[[NSColor.whiteColor colorWithAlphaComponent:opacity]setFill];[path fill];[[NSColor.blackColor colorWithAlphaComponent:opacity]setStroke];[path stroke];}
        NSDictionary *attrs=@{NSFontAttributeName:[NSFont boldSystemFontOfSize:18],NSForegroundColorAttributeName:[(note?NSColor.systemTealColor:NSColor.blackColor) colorWithAlphaComponent:opacity]};
        NSSize size=[label sizeWithAttributes:attrs];[label drawAtPoint:NSMakePoint(NSMidX(box)-size.width/2,NSMidY(box)-size.height/2) withAttributes:attrs];
    }
    [NSGraphicsContext restoreGraphicsState];
    [self.timer invalidate];if(!self.hidden)self.timer=[NSTimer scheduledTimerWithTimeInterval:fast?1./60:MAX(.016,next) repeats:NO block:^(NSTimer *timer){[self.window.contentView setNeedsDisplay:YES];}];
}
@end

int main(int argc,const char *argv[]) {
    @autoreleasepool {NSApplication *app=NSApplication.sharedApplication;[app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) Pet *delegate=[Pet new];app.delegate=delegate;[app run];}
    return 0;
}
