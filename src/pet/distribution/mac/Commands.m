#import "Pet.h"
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>

@implementation CommandChip {
    NSTrackingArea *_hoverArea;
    BOOL _hovering;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(_hoverArea)[self removeTrackingArea:_hoverArea];
    _hoverArea=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways|NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:_hoverArea];
    _hovering=self.window && NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil],self.bounds);
    self.needsDisplay=YES;
}
- (void)mouseEntered:(NSEvent *)event {_hovering=YES;self.needsDisplay=YES;}
- (void)mouseExited:(NSEvent *)event {_hovering=NO;self.needsDisplay=YES;}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    if(_hovering && self.enabled){
        [[NSColor colorWithWhite:0 alpha:self.highlighted?0.16:0.08] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,2,2) xRadius:7 yRadius:7] fill];
    }
}
@end

@interface CommandPanel : NSPanel @end
@implementation CommandPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

static NSString *clean(NSString *value) {
    return [[value precomposedStringWithCompatibilityMapping] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static NSString *localIPs(void) {
    struct ifaddrs *list=NULL; NSMutableOrderedSet *addresses=[NSMutableOrderedSet orderedSet];
    if(getifaddrs(&list)==0){
        for(struct ifaddrs *a=list;a;a=a->ifa_next)if(a->ifa_addr && a->ifa_addr->sa_family==AF_INET && (a->ifa_flags&IFF_UP) && !(a->ifa_flags&IFF_LOOPBACK)){
            char buf[INET_ADDRSTRLEN];if(inet_ntop(AF_INET,&((struct sockaddr_in *)a->ifa_addr)->sin_addr,buf,sizeof(buf)))[addresses addObject:[NSString stringWithUTF8String:buf]];
        }
        freeifaddrs(list);
    }
    return addresses.count?[addresses.array componentsJoinedByString:@" · "]:@"当前没有活动的 IPv4 地址";
}
@implementation Pet (Commands)
- (NSArray *)savedShortcuts {
    return [self.prefs arrayForKey:@"shortcuts"]?:@[@{@"title":@"活动监视器",@"command":@"打开活动监视器"},@{@"title":@"下载",@"command":@"打开下载"},@{@"title":@"本机 IP",@"command":@"本机IP"}];
}
- (void)rebuildShortcuts {
    for(NSView *child in self.shortcuts.arrangedSubviews.copy){[self.shortcuts removeArrangedSubview:child];[child removeFromSuperview];}
    NSUInteger i=0;for(NSDictionary *shortcut in [self savedShortcuts]){
        NSButton *b=[CommandChip buttonWithTitle:shortcut[@"title"] target:self action:@selector(shortcutClicked:)];
        b.tag=i++;b.bezelStyle=NSBezelStyleRoundRect;b.controlSize=NSControlSizeSmall;b.toolTip=shortcut[@"command"];[self.shortcuts addArrangedSubview:b];
    }
    if(self.editing){NSButton *add=[NSButton buttonWithTitle:@"＋" target:self action:@selector(editShortcut:)];add.tag=-1;[self.shortcuts addArrangedSubview:add];}
    [self.shortcuts layoutSubtreeIfNeeded];NSSize fit=self.shortcuts.fittingSize;[self.shortcuts setFrameSize:NSMakeSize(MAX(1,fit.width),26)];
}
- (void)toggleEdit:(NSButton *)button { [self.chatShelf collapse];self.editing=!self.editing;button.title=self.editing?@"完成":@"编辑";[self rebuildShortcuts]; }
- (void)shortcutClicked:(NSButton *)button {
    if(self.agentBusy||self.confirming)return;
    if(self.editing){[self editShortcut:button];return;}
    self.input.stringValue=[self savedShortcuts][button.tag][@"command"];[self submit:button];
}
- (void)editShortcut:(NSButton *)button {
    NSInteger i=button.tag;NSMutableArray *items=[[self savedShortcuts] mutableCopy];
    NSAlert *alert=[NSAlert new];alert.messageText=i<0?@"添加快捷指令":@"编辑快捷指令";
    [alert addButtonWithTitle:@"保存"];[alert addButtonWithTitle:@"取消"];if(i>=0)[alert addButtonWithTitle:@"删除"];
    NSTextField *title=[NSTextField textFieldWithString:i<0?@"":items[i][@"title"]],*command=[NSTextField textFieldWithString:i<0?@"":items[i][@"command"]];
    title.placeholderString=@"按钮名称";command.placeholderString=@"指令";
    NSView *box=[[NSView alloc]initWithFrame:NSMakeRect(0,0,270,56)];title.frame=NSMakeRect(0,31,270,24);command.frame=NSMakeRect(0,0,270,24);
    [box addSubview:title];[box addSubview:command];alert.accessoryView=box;
    [alert beginSheetModalForWindow:self.panel completionHandler:^(NSModalResponse r){
        if(r==NSAlertThirdButtonReturn&&i>=0)[items removeObjectAtIndex:i];
        else if(r==NSAlertFirstButtonReturn){
            NSString *name=clean(title.stringValue),*cmd=clean(command.stringValue);
            if(!name.length||!cmd.length)return;
            NSDictionary *entry=@{@"title":name,@"command":cmd};if(i<0)[items addObject:entry];else items[i]=entry;
        }else return;
        [self.prefs setObject:items forKey:@"shortcuts"];[self rebuildShortcuts];
    }];
}
- (void)placeDialog {
    if(!self.panel)return;
    NSRect area=(self.window.screen?:NSScreen.mainScreen).visibleFrame,f=self.window.frame;
    NSSize size=self.panel.frame.size;CGFloat x=NSMidX(f)-size.width/2,y=NSMinY(f)-size.height-4;
    if(y<NSMinY(area)){
        // Keep the field under the pet while it is open; restore the saved pet origin on dismissal.
        CGFloat lift=MIN(NSMaxY(area)-NSMaxY(f),NSMinY(area)-y);
        if(lift>0){[self.window setFrameOrigin:NSMakePoint(f.origin.x,f.origin.y+lift)];y+=lift;}
    }
    [self.panel setFrameOrigin:NSMakePoint(MAX(NSMinX(area),MIN(NSMaxX(area)-size.width,x)),MAX(NSMinY(area),y))];
    [self placeBubble];
}
- (void)openDialog {
    [self restore];if(self.panel){[self.panel makeKeyAndOrderFront:nil];return;}
    [self persistPosition];self.editing=NO;
    self.panel=[[CommandPanel alloc]initWithContentRect:NSMakeRect(0,0,352,76) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    self.panel.releasedWhenClosed=NO;self.panel.hidesOnDeactivate=NO;self.panel.level=NSFloatingWindowLevel+1;self.panel.opaque=NO;self.panel.backgroundColor=NSColor.clearColor;
    NSView *box=[[NSView alloc]initWithFrame:self.panel.contentView.bounds];[self.panel.contentView addSubview:box];box.wantsLayer=YES;box.layer.backgroundColor=NSColor.whiteColor.CGColor;box.layer.cornerRadius=16;
    box.layer.borderWidth=3;box.layer.borderColor=NSColor.blackColor.CGColor;
    box.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
    self.input=[[NSTextField alloc]initWithFrame:NSMakeRect(39,40,238,24)];self.input.bordered=NO;self.input.drawsBackground=NO;self.input.focusRingType=NSFocusRingTypeNone;
    self.input.placeholderString=@"输入指令…";self.input.delegate=self;self.input.target=self;self.input.action=@selector(submit:);[box addSubview:self.input];
    NSButton *send=[NSButton buttonWithImage:self.icon target:self action:@selector(submit:)];send.bordered=NO;send.frame=NSMakeRect(309,37,31,31);send.imageScaling=NSImageScaleProportionallyUpOrDown;send.toolTip=@"发送";[box addSubview:send];
    NSScrollView *scroll=[[NSScrollView alloc]initWithFrame:NSMakeRect(13,7,275,27)];scroll.drawsBackground=NO;scroll.hasHorizontalScroller=YES;scroll.scrollerStyle=NSScrollerStyleOverlay;
    self.shortcuts=[NSStackView new];self.shortcuts.spacing=4;self.shortcuts.orientation=NSUserInterfaceLayoutOrientationHorizontal;scroll.documentView=self.shortcuts;[box addSubview:scroll];[self rebuildShortcuts];
    NSButton *edit=[NSButton buttonWithTitle:@"编辑" target:self action:@selector(toggleEdit:)];edit.bezelStyle=NSBezelStyleRoundRect;edit.controlSize=NSControlSizeSmall;edit.frame=NSMakeRect(294,10,47,22);[box addSubview:edit];
    self.chatShelf=[[ChatShelf alloc]initWithPet:self];
    [self placeDialog];[NSApp activateIgnoringOtherApps:YES];[self.panel makeKeyAndOrderFront:nil];[self.panel makeFirstResponder:self.input];[self pose:@"think"];
}
- (void)closeDialog {
    if(!self.panel)return;
    [self.chatShelf close];self.chatShelf=nil;self.pendingQuestion=nil;self.turnConfig=nil;
    for(NSURLSessionDataTask *task in self.searchTasks)[task cancel];self.searchTasks=nil;
    [self.agentTask cancel];self.agentTask=nil;self.agentBusy=NO;[self closeBubble];self.submission++;[self.panel orderOut:nil];[self.panel close];self.panel=nil;self.input=nil;self.shortcuts=nil;self.confirming=NO;self.editing=NO;
    NSString *point=[self.prefs stringForKey:@"position"];if(point)[self.window setFrameOrigin:NSPointFromString(point)];[self pose:nil];
}
- (void)controlTextDidChange:(NSNotification *)note {self.submission++;[self pose:@"think"];}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)selector {
    if(selector==@selector(cancelOperation:)){[self closeDialog];return YES;}return NO;
}
- (void)result:(BOOL)success message:(NSString *)message {
    if(self.pendingQuestion&&![self.chatShelf saveQuestion:self.pendingQuestion answer:message context:success&&self.rememberAnswer])message=[message stringByAppendingString:@"\n（本次回复未能保存到聊天记录。）"];
    self.pendingQuestion=nil;self.rememberAnswer=NO;self.actionReceipts=nil;self.recentSearch=nil;
    self.input.stringValue=@"";self.input.placeholderString=@"和奶蛙说句话…";[self showBubble:message];[self pose:success?@"ok":@"sad"];
}
- (void)submit:(id)sender {
    NSString *text=[self.input.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!text.length||self.confirming||self.agentBusy)return;
    [self.chatShelf collapse];[self closeBubble];self.pendingQuestion=text;self.rememberAnswer=NO;self.actionReceipts=[NSMutableArray array];self.recentSearch=nil;
    if(text.length>12000){[self result:NO message:@"每次最多可发送 12000 个字符。"];return;}
    NSUInteger generation=++self.submission;
    NSString *issue=nil;
    NSDictionary *reminder=[self clockReminder:text now:NSDate.date issue:&issue];
    if(!reminder&&!issue)reminder=[self localOrganizer:text issue:&issue];
    if(issue){[self result:NO message:issue];return;}
    if(reminder){self.agentBusy=YES;self.input.editable=NO;[self runActions:@[reminder] index:0 lines:[NSMutableArray array] success:YES generation:generation];return;}
    NSString *clarification=[self targetQuestion:text];
    if(clarification){self.rememberAnswer=YES;[self result:YES message:clarification];return;}
    NSInteger index=[self recallIndex:text];
    if(index){[self result:YES message:[self.chatShelf recall:index]];return;}
    NSDictionary *search=[self explicitBrowserSearch:text]?:[self repeatBrowser:text];
    if(search){self.agentBusy=YES;self.input.editable=NO;[self runActions:@[search] index:0 lines:[NSMutableArray array] success:YES generation:generation];return;}
    NSString *localText=clean(text);
    NSDictionary *offline=@{@"提醒列表":@"remind_list",@"待办列表":@"todo_list",@"最近便签":@"recent_notes"};
    if(offline[localText]){self.agentBusy=YES;self.input.editable=NO;[self runActions:@[@{@"id":offline[localText],@"value":@""}] index:0 lines:[NSMutableArray array] success:YES generation:generation];return;}
    if([@[@"关机",@"关闭电脑",@"shutdown",@"shutdown /s"] containsObject:localText.lowercaseString]){
        [self confirmShutdown:generation];return;
    }
    BOOL useAI=[self.prefs boolForKey:@"agentEnabled"];
    self.agentBusy=YES;self.input.editable=NO;
    [self performLocal:localText generation:generation completion:^(BOOL ok,NSString *message){
        if(!self.panel||generation!=self.submission)return;
        self.agentBusy=NO;self.input.editable=YES;
        if(!message&&useAI){[self askAgent:text generation:generation];return;}
        if(ok&&[message hasPrefix:@"已打开"])[self.actionReceipts addObject:message];
        [self result:ok message:message?:@"找不到这个应用或指令"];
    }];
}
- (void)confirmShutdown:(NSUInteger)generation {
        NSAlert *alert=[NSAlert new];alert.messageText=@"要关闭这台 Mac 吗？";[alert addButtonWithTitle:@"取消"];[alert addButtonWithTitle:@"关机"];self.confirming=YES;
        [alert beginSheetModalForWindow:self.panel completionHandler:^(NSModalResponse r){
            if(!self.panel||generation!=self.submission)return;self.confirming=NO;if(r!=NSAlertSecondButtonReturn){[self result:YES message:@"已取消关机。"];return;}
            NSDictionary *error=nil;NSAppleScript *script=[[NSAppleScript alloc]initWithSource:@"tell application \"System Events\" to shut down"];
            [script executeAndReturnError:&error];[self result:!error message:error?@"系统未执行关机":@"正在关机"];
        }];
}
- (void)performLocal:(NSString *)text generation:(NSUInteger)generation completion:(void (^)(BOOL,NSString *))done {
    NSString *key=text.lowercaseString,*answer=nil;
    if([@[@"本机ip",@"查看ip",@"查询本机ip",@"ipconfig",@"ifconfig"] containsObject:key])answer=localIPs();
    else if([@[@"hostname",@"电脑名",@"主机名"] containsObject:key])answer=NSProcessInfo.processInfo.hostName;
    else if([@[@"whoami",@"当前用户"] containsObject:key])answer=NSUserName();
    else if([@[@"现在几点",@"时间"] containsObject:key])answer=[NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle];
    else if([@[@"今天几号",@"date",@"日期"] containsObject:key])answer=[NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle];
    else if([@[@"帮助",@"help"]containsObject:key])answer=[self toolHelp];
    if(answer){done(YES,answer);return;}
    for(NSString *prefix in @[@"打开一下",@"打开",@"启动",@"运行",@"open ",@"start "])if([key hasPrefix:prefix]){text=clean([text substringFromIndex:prefix.length]);break;}
    NSDictionary *folders=@{@"下载":@(NSDownloadsDirectory),@"下载目录":@(NSDownloadsDirectory),@"文档":@(NSDocumentDirectory),@"桌面":@(NSDesktopDirectory),@"图片":@(NSPicturesDirectory)};
    if(folders[text]){
        NSURL *url=[NSFileManager.defaultManager URLsForDirectory:[folders[text] unsignedIntegerValue] inDomains:NSUserDomainMask].firstObject;
        BOOL ok=url&&[NSWorkspace.sharedWorkspace openURL:url];done(ok,ok?[@"已打开" stringByAppendingString:text]:@"无法打开文件夹");return;
    }
    NSDictionary *aliases=@{@"计算器":@"com.apple.calculator",@"calc":@"com.apple.calculator",@"任务管理器":@"com.apple.ActivityMonitor",@"活动监视器":@"com.apple.ActivityMonitor",@"taskmgr":@"com.apple.ActivityMonitor",@"设置":@"com.apple.systempreferences",@"系统设置":@"com.apple.systempreferences",@"记事本":@"com.apple.TextEdit",@"访达":@"com.apple.finder",@"资源管理器":@"com.apple.finder",@"音乐":@"com.apple.Music",@"浏览器":@"com.apple.Safari",@"微信":@"com.tencent.xinWeChat",@"谷歌浏览器":@"com.google.Chrome",@"visual studio code":@"com.microsoft.VSCode",@"酷狗":@"com.kugou.mac",@"网易云音乐":@"com.netease.163music"};
    NSWorkspace *ws=NSWorkspace.sharedWorkspace;NSString *bundle=aliases[text.lowercaseString];NSURL *url=bundle?[ws URLForApplicationWithBundleIdentifier:bundle]:nil;
    if(!url&&text.length && ![text containsString:@"/"]){NSString *path=[ws fullPathForApplication:text];if(path)url=[NSURL fileURLWithPath:path];}
    if(![url.pathExtension.lowercaseString isEqual:@"app"]){done(NO,nil);return;}
    [ws openApplicationAtURL:url configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:^(NSRunningApplication *app,NSError *error){
        dispatch_async(dispatch_get_main_queue(),^{if(self.panel&&generation==self.submission)done(app!=nil&&!error,error?@"应用启动失败":[NSString stringWithFormat:@"已打开「%@」",text]);});
    }];
}
@end
