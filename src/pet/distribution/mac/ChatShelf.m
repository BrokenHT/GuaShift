#import "Pet.h"
#import "ChatShelf.h"
#import <sqlite3.h>

@interface ShelfButton : NSButton
@property(copy) void (^hover)(void);
@property(copy) void (^wheel)(NSInteger);
@property(strong) NSTrackingArea *tracking;
@end
@implementation ShelfButton
- (void)updateTrackingAreas {
    [super updateTrackingAreas];if(self.tracking)[self removeTrackingArea:self.tracking];
    self.tracking=[[NSTrackingArea alloc]initWithRect:NSZeroRect options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited owner:self userInfo:nil];
    [self addTrackingArea:self.tracking];
}
- (void)mouseEntered:(NSEvent *)e {if(self.hover)self.hover();}
- (void)scrollWheel:(NSEvent *)e {if(self.wheel&&fabs(e.scrollingDeltaY)>=.5)self.wheel(e.scrollingDeltaY<0?1:-1);else [super scrollWheel:e];}
@end

@interface DrawerToggle : NSButton
@property BOOL expanded;
@end
@implementation DrawerToggle
- (void)drawRect:(NSRect)dirty {
    NSRect b=self.bounds;NSPoint c=NSMakePoint(NSMidX(b),NSMidY(b));
    [[NSColor colorWithWhite:.75 alpha:1] setFill];[[NSBezierPath bezierPathWithOvalInRect:b] fill];
    CGFloat dir=(self.expanded?1:-1)*(self.isFlipped?-1:1);
    NSBezierPath *triangle=[NSBezierPath bezierPath];[triangle moveToPoint:NSMakePoint(c.x-5,c.y-2.25*dir)];
    [triangle lineToPoint:NSMakePoint(c.x+5,c.y-2.25*dir)];[triangle lineToPoint:NSMakePoint(c.x,c.y+4.5*dir)];[triangle closePath];
    [NSColor.whiteColor setFill];[triangle fill];
}
@end

@interface ShelfRow : NSView
@property(strong) ShelfButton *caption,*trash;
@property(strong) NSTrackingArea *tracking;
@property(copy) void (^preview)(void);
@end
@implementation ShelfRow
- (void)updateTrackingAreas {
    [super updateTrackingAreas];if(self.tracking)[self removeTrackingArea:self.tracking];
    self.tracking=[[NSTrackingArea alloc]initWithRect:NSZeroRect options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited owner:self userInfo:nil];[self addTrackingArea:self.tracking];
}
- (void)setHot:(BOOL)hot {
    self.layer.backgroundColor=hot?[NSColor colorWithWhite:.87 alpha:1].CGColor:NSColor.clearColor.CGColor;self.trash.hidden=!hot;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context){context.duration=.11;
        [[self.caption animator] setFrameOrigin:NSMakePoint(hot?10:6,hot?3:1)];
    } completionHandler:nil];
    if(hot&&self.preview)self.preview();
}
- (void)mouseEntered:(NSEvent *)event {[self setHot:YES];}
- (void)mouseExited:(NSEvent *)event {[self setHot:NO];}
- (void)scrollWheel:(NSEvent *)e {if(self.caption.wheel&&fabs(e.scrollingDeltaY)>=.5)self.caption.wheel(e.scrollingDeltaY<0?1:-1);}
@end

@interface ShelfRing : NSView
@property double remaining;
@end
@implementation ShelfRing
- (void)drawRect:(NSRect)dirty {
    NSPoint c=NSMakePoint(NSMidX(self.bounds),NSMidY(self.bounds));
    NSBezierPath *track=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x-7,c.y-7,14,14)];[NSColor.lightGrayColor setStroke];track.lineWidth=.7;[track stroke];
    if(self.remaining<=0)return;
    if(self.remaining>=1){[NSColor.grayColor setStroke];track.lineWidth=2.4;[track stroke];return;}
    NSBezierPath *arc=[NSBezierPath bezierPath];[arc appendBezierPathWithArcWithCenter:c radius:7 startAngle:90-360*(1-self.remaining) endAngle:-270 clockwise:YES];
    [NSColor.grayColor setStroke];arc.lineWidth=2.4;[arc stroke];
}
@end
@interface ChatShelf ()
@property(weak) Pet *pet;
@property(strong) NSView *drawer;
@property(strong) NSPanel *preview;
@property(strong) DrawerToggle *toggle;
@property(weak) NSView *inputCard;
@property(strong) ShelfRing *ring;
@property(copy) NSString *active,*hovered;
@property NSInteger offset,questionOffset;
@property BOOL more,moreQuestions;
@property sqlite3 *db;
@end
@implementation ChatShelf
- (NSArray *)rows:(NSString *)sql bind:(NSArray<NSString *> *)values {
    if(!self.db)return nil;
    sqlite3_stmt *s=NULL;int rc=sqlite3_prepare_v2(self.db,sql.UTF8String,-1,&s,NULL);
    if(rc!=SQLITE_OK){sqlite3_finalize(s);return nil;}
    NSMutableArray *rows=[NSMutableArray array];
    for(NSUInteger i=0;i<values.count;i++){
        NSString *v=values[i];rc=sqlite3_bind_text(s,(int)i+1,v.UTF8String,(int)[v lengthOfBytesUsingEncoding:NSUTF8StringEncoding],SQLITE_TRANSIENT);
        if(rc!=SQLITE_OK){sqlite3_finalize(s);return nil;}
    }
    while((rc=sqlite3_step(s))==SQLITE_ROW){
        NSMutableArray *row=[NSMutableArray array];
        for(int j=0;j<sqlite3_column_count(s);j++){
            const void *bytes=sqlite3_column_text(s,j);int len=sqlite3_column_bytes(s,j);
            [row addObject:bytes?([[NSString alloc]initWithBytes:bytes length:len encoding:NSUTF8StringEncoding]?:@""):@""];
        }[rows addObject:row];
    }
    sqlite3_finalize(s);return rc==SQLITE_DONE?rows:nil;
}
- (instancetype)initWithPet:(Pet *)pet {
    if(!(self=[super init]))return nil;
    self.pet=pet;
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *folder=[[fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"NaiwaKeyboardPet"];
    [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    sqlite3 *db=NULL;
    if(sqlite3_open([[folder URLByAppendingPathComponent:@"chats.sqlite3"] fileSystemRepresentation],&db)==SQLITE_OK){
        self.db=db;sqlite3_busy_timeout(db,1200);[self rows:@"PRAGMA cache_size=-256" bind:@[]];
        [self rows:@"CREATE TABLE IF NOT EXISTS turns(id INTEGER PRIMARY KEY,chat TEXT NOT NULL,q TEXT NOT NULL,a TEXT NOT NULL,context INTEGER NOT NULL,units INTEGER NOT NULL DEFAULT 0)" bind:@[]];
        BOOL hasUnits=NO;for(NSArray *column in [self rows:@"PRAGMA table_info(turns)" bind:@[]])if([column[1] isEqual:@"units"])hasUnits=YES;
        if(!hasUnits)[self rows:@"ALTER TABLE turns ADD COLUMN units INTEGER NOT NULL DEFAULT 0" bind:@[]];
        [self rows:@"CREATE INDEX IF NOT EXISTS context_turns ON turns(chat,id) WHERE context=1" bind:@[]];
        [self rows:@"CREATE INDEX IF NOT EXISTS by_chat ON turns(chat,id)" bind:@[]];
        [self rows:@"CREATE TABLE IF NOT EXISTS chat_index(chat TEXT PRIMARY KEY,first_id INTEGER NOT NULL,last_id INTEGER NOT NULL)" bind:@[]];
        [self rows:@"CREATE INDEX IF NOT EXISTS recent_chat ON chat_index(last_id DESC)" bind:@[]];
        [self rows:@"CREATE TRIGGER IF NOT EXISTS index_turn AFTER INSERT ON turns BEGIN INSERT OR IGNORE INTO chat_index VALUES(new.chat,new.id,new.id); UPDATE chat_index SET last_id=new.id WHERE chat=new.chat; END" bind:@[]];
        if(![self rows:@"SELECT 1 FROM chat_index LIMIT 1" bind:@[]].count)[self rows:@"INSERT OR IGNORE INTO chat_index SELECT chat,min(id),max(id) FROM turns GROUP BY chat" bind:@[]];
        [self rows:@"CREATE TABLE IF NOT EXISTS selected(slot INTEGER PRIMARY KEY,chat TEXT NOT NULL)" bind:@[]];
        [self rows:@"INSERT OR IGNORE INTO selected VALUES(1,?)" bind:@[NSUUID.UUID.UUIDString]];
        self.active=[[self rows:@"SELECT chat FROM selected WHERE slot=1" bind:@[]].firstObject firstObject];
    }else if(db)sqlite3_close(db);
    self.inputCard=pet.input.superview;
    self.toggle=[[DrawerToggle alloc]initWithFrame:NSZeroRect];self.toggle.title=@"";self.toggle.bordered=NO;self.toggle.target=self;self.toggle.action=@selector(toggleDrawer:);self.toggle.toolTip=@"展开或收起聊天记录";[self.toggle setAccessibilityLabel:self.toggle.toolTip];
    self.toggle.frame=NSMakeRect(10,42,22,22);[self.inputCard addSubview:self.toggle];
    self.ring=[[ShelfRing alloc]initWithFrame:NSMakeRect(281,38,23,28)];[self.inputCard addSubview:self.ring];[self windowIDs];return self;
}
- (NSArray *)windowIDs {
    NSArray *rows=self.active?[self rows:@"SELECT id,units FROM turns WHERE chat=? AND context=1 ORDER BY id DESC LIMIT 10" bind:@[self.active]]:nil;
    NSMutableArray *pairs=[NSMutableArray array];NSUInteger used=0;
    for(NSArray *r in rows){
        NSUInteger size=[r[1] integerValue];
        if(!size){NSArray *legacy=[self rows:@"SELECT substr(q,1,20001),substr(a,1,20001) FROM turns WHERE id=?" bind:@[r[0]]].firstObject;size=[legacy[0] length]+[legacy[1] length];}
        if(size>20000-used)break;used+=size;[pairs addObject:r[0]];
    }
    self.ring.remaining=1-MAX(pairs.count/10.,used/20000.);
    self.ring.toolTip=rows?[NSString stringWithFormat:@"上下文（已使用 / 总共）\n字符：%@ / 20,000\n对话：%lu / 10 轮",[NSNumberFormatter localizedStringFromNumber:@(used) numberStyle:NSNumberFormatterDecimalStyle],(unsigned long)pairs.count]:@"无法读取聊天记录";
    [self.ring setNeedsDisplay:YES];return pairs;
}
- (NSArray *)contextMessages {
    NSArray *ids=[self windowIDs];NSMutableArray *messages=[NSMutableArray array];
    if(!ids.count)return messages;
    NSArray *turns=[self rows:@"SELECT q,a FROM turns WHERE chat=? AND context=1 AND id>=? AND id<=? ORDER BY id" bind:@[self.active,ids.lastObject,ids.firstObject]];
    for(NSArray *r in turns){[messages addObject:@{@"role":@"user",@"content":r[0]}];[messages addObject:@{@"role":@"assistant",@"content":r[1]}];}return messages;
}
- (BOOL)saveQuestion:(NSString *)question answer:(NSString *)answer context:(BOOL)context {
    BOOL ok=self.active&&[self rows:@"INSERT INTO turns(chat,q,a,context,units) VALUES(?,?,?,?,?)" bind:@[self.active,question,answer,context?@"1":@"0",[@(question.length+answer.length) stringValue]]];
    [self windowIDs];return ok;
}
- (void)hidePreview {
    if(self.preview){[self.pet.panel removeChildWindow:self.preview];[self.preview close];self.preview=nil;}self.hovered=nil;
}
- (void)collapse {
    [self hidePreview];if(!self.drawer)return;
    [self.drawer removeFromSuperview];self.drawer=nil;
    [self.inputCard setFrameOrigin:NSZeroPoint];
    [self.pet.panel setContentSize:NSMakeSize(352,76)];self.toggle.expanded=NO;[self.toggle setNeedsDisplay:YES];[self.pet placeDialog];
}
- (void)close {[self hidePreview];if(self.db){sqlite3_close(self.db);self.db=NULL;}}
- (void)dealloc {if(_db)sqlite3_close(_db);}
- (void)toggleDrawer:(id)sender {
    if(self.drawer){[self collapse];return;}if(self.pet.agentBusy||self.pet.confirming||self.pet.editing)return;
    [self.pet closeBubble];self.offset=0;
    self.drawer=[[NSView alloc]initWithFrame:NSMakeRect(0,0,352,114)];self.drawer.wantsLayer=YES;self.drawer.layer.cornerRadius=16;self.drawer.layer.backgroundColor=NSColor.whiteColor.CGColor;self.drawer.layer.borderWidth=2;self.drawer.layer.borderColor=[NSColor colorWithWhite:.75 alpha:1].CGColor;
    self.drawer.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [self.pet.panel setContentSize:NSMakeSize(352,193)];
    [self.inputCard setFrameOrigin:NSMakePoint(0,117)];
    [self.pet.panel.contentView addSubview:self.drawer];self.toggle.expanded=YES;[self.toggle setNeedsDisplay:YES];[self drawChats];[self.pet placeDialog];
}
- (ShelfButton *)button:(NSString *)title frame:(NSRect)frame action:(SEL)action parent:(NSView *)parent {
    ShelfButton *b=[[ShelfButton alloc]initWithFrame:frame];b.title=title;b.bordered=NO;b.alignment=NSTextAlignmentLeft;b.lineBreakMode=NSLineBreakByTruncatingTail;
    b.target=self;b.action=action;b.toolTip=title;[parent addSubview:b];return b;
}
- (void)drawChats {
    [self hidePreview];for(NSView *v in self.drawer.subviews.copy)[v removeFromSuperview];
    NSArray *rows=[self rows:@"SELECT s.chat,substr(t.q,1,55) FROM chat_index s JOIN turns t ON t.id=s.first_id ORDER BY s.last_id DESC LIMIT 4 OFFSET ?" bind:@[[@(self.offset) stringValue]]];self.more=rows.count>3;
    __weak ChatShelf *weak=self;
    for(NSUInteger i=0;i<MIN(3,rows.count);i++){
        NSString *ident=rows[i][0];ShelfRow *row=[[ShelfRow alloc]initWithFrame:NSMakeRect(9,82-i*26,334,25)];row.wantsLayer=YES;row.layer.cornerRadius=7;[self.drawer addSubview:row];
        ShelfButton *b=[self button:rows[i][1] frame:NSMakeRect(6,1,286,22) action:@selector(choose:) parent:row];row.caption=b;
        row.trash=[self button:@"" frame:NSMakeRect(302,0,28,25) action:@selector(removeChat:) parent:row];
        row.trash.identifier=ident;row.trash.image=[NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:@"删除聊天"];row.trash.imagePosition=NSImageOnly;
        row.trash.toolTip=@"删除聊天";row.trash.hidden=YES;
        b.identifier=ident;if([ident isEqual:self.active])b.font=[NSFont boldSystemFontOfSize:13];
        row.preview=^{if(![weak.hovered isEqual:ident])[weak questions:ident offset:0];};
        b.wheel=^(NSInteger d){if(d>0?weak.more:weak.offset>0){weak.offset+=d;[weak drawChats];}};row.trash.wheel=b.wheel;
    }
    if(!rows.count){NSTextField *empty=[NSTextField labelWithString:rows?@"还没有聊天记录":@"无法读取聊天记录"];empty.frame=NSMakeRect(18,82,230,22);[self.drawer addSubview:empty];}
    NSButton *new=[self button:@"新聊天" frame:NSMakeRect(15,5,90,24) action:@selector(startChat:) parent:self.drawer];
    new.image=[NSImage imageWithSystemSymbolName:@"pencil" accessibilityDescription:nil];new.imagePosition=NSImageLeft;
}
- (void)removeChat:(ShelfButton *)button {
    if(self.pet.agentBusy||self.pet.confirming)return;
    NSString *ident=button.identifier,*title=((ShelfRow *)button.superview).caption.title;
    NSAlert *alert=[NSAlert new];alert.messageText=@"删除聊天";alert.informativeText=[NSString stringWithFormat:@"删除「%@」及其中的所有消息？",title];
    [alert addButtonWithTitle:@"取消"];[alert addButtonWithTitle:@"删除"];
    [alert beginSheetModalForWindow:self.pet.panel completionHandler:^(NSModalResponse response){
        if(response!=NSAlertSecondButtonReturn||!self.db||!self.drawer)return;
        BOOL active=[ident isEqual:self.active];NSString *next=active?NSUUID.UUID.UUIDString:self.active;
        if(![self rows:@"BEGIN IMMEDIATE" bind:@[]]){[self.pet showBubble:@"未能删除这段聊天。"];return;}
        BOOL ok=[self rows:@"DELETE FROM turns WHERE chat=?" bind:@[ident]]&&[self rows:@"DELETE FROM chat_index WHERE chat=?" bind:@[ident]]&&(!active||[self rows:@"UPDATE selected SET chat=? WHERE slot=1" bind:@[next]])&&[self rows:@"COMMIT" bind:@[]];
        if(!ok){[self rows:@"ROLLBACK" bind:@[]];[self.pet showBubble:@"未能删除这段聊天。"];return;}
        self.active=next;self.offset=0;[self.pet closeBubble];[self windowIDs];[self drawChats];
    }];
}
- (void)questions:(NSString *)ident offset:(NSInteger)offset {
    self.hovered=ident;self.questionOffset=offset;
    NSArray *rows=[self rows:@"SELECT id,substr(q,1,90) FROM turns WHERE chat=? ORDER BY id DESC LIMIT 4 OFFSET ?" bind:@[ident,[@(offset) stringValue]]];self.moreQuestions=rows.count>3;
    if(!self.preview){
        self.preview=[[NSPanel alloc]initWithContentRect:NSMakeRect(0,0,192,85) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        self.preview.releasedWhenClosed=NO;self.preview.opaque=NO;self.preview.backgroundColor=NSColor.clearColor;self.preview.level=self.pet.panel.level;
        NSView *v=self.preview.contentView;v.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];v.wantsLayer=YES;v.layer.backgroundColor=NSColor.whiteColor.CGColor;v.layer.cornerRadius=9;v.layer.borderWidth=1.5;v.layer.borderColor=NSColor.grayColor.CGColor;
        [self.pet.panel addChildWindow:self.preview ordered:NSWindowAbove];
    }
    NSRect parent=self.pet.panel.frame,area=(self.pet.panel.screen?:NSScreen.mainScreen).visibleFrame;
    CGFloat x=NSMinX(parent)-192;if(x<NSMinX(area))x=MIN(NSMaxX(parent),NSMaxX(area)-192);
    [self.preview setFrameOrigin:NSMakePoint(x,NSMinY(parent)+25)];
    for(NSView *v in self.preview.contentView.subviews.copy)[v removeFromSuperview];
    __weak ChatShelf *weak=self;
    for(NSUInteger i=0;i<MIN(3,rows.count);i++){
        ShelfButton *b=[self button:rows[i][1] frame:NSMakeRect(7,56-i*25,178,25) action:@selector(replay:) parent:self.preview.contentView];b.identifier=rows[i][0];
        b.wheel=^(NSInteger d){if(d>0?weak.moreQuestions:weak.questionOffset>0)[weak questions:ident offset:weak.questionOffset+d];};
    }
    [self.preview orderFront:nil];
}
- (void)switchTo:(NSString *)ident answer:(NSString *)answer {
    if(self.pet.agentBusy||self.pet.confirming)return;
    if(![self rows:@"UPDATE selected SET chat=? WHERE slot=1" bind:@[ident]]){[self.pet showBubble:@"无法切换聊天。"];return;}
    self.active=ident;self.pet.submission++;[self collapse];[self.pet closeBubble];[self windowIDs];
    self.pet.input.stringValue=@"";[self.pet.panel makeFirstResponder:self.pet.input];
    if(answer){[self.pet showBubble:answer];[(NSTextView *)self.pet.bubbleScroll.documentView scrollRangeToVisible:NSMakeRange(0,0)];}
}
- (void)choose:(NSButton *)b {[self switchTo:b.identifier answer:nil];}
- (void)startChat:(id)sender {[self switchTo:NSUUID.UUID.UUIDString answer:nil];}
- (void)replay:(NSButton *)b {
    NSString *reply=[[self rows:@"SELECT a FROM turns WHERE chat=? AND id=?" bind:@[self.hovered,b.identifier]].firstObject firstObject];
    if(reply)[self switchTo:self.hovered answer:reply];
}
@end
