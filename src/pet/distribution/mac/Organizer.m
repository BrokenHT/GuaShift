#import "Pet.h"

static BOOL validOrganizer(id state){
    if(!state)return YES;
    if(![state isKindOfClass:NSDictionary.class]||![state[@"items"] isKindOfClass:NSArray.class]||
       ![state[@"next"] isKindOfClass:NSNumber.class]||[state[@"next"] integerValue]<1)return NO;
    for(id row in state[@"items"]){
        if(![row isKindOfClass:NSDictionary.class]||![row[@"id"] isKindOfClass:NSNumber.class]||
           [row[@"id"] integerValue]<1||[row[@"id"] integerValue]>=[state[@"next"] integerValue]||
           ![row[@"text"] isKindOfClass:NSString.class]||![row[@"due"] isKindOfClass:NSNumber.class]||
           !isfinite([row[@"due"] doubleValue])||[row[@"due"] doubleValue]<0)return NO;
    }
    return YES;
}
@implementation Pet (Organizer)
- (void)weatherJSON:(NSString *)base params:(NSDictionary *)params generation:(NSUInteger)g completion:(void (^)(NSDictionary *))done {
    NSURLComponents *u=[NSURLComponents componentsWithString:base];NSMutableArray *query=[NSMutableArray array];
    for(NSString *k in params)[query addObject:[NSURLQueryItem queryItemWithName:k value:params[k]]];u.queryItems=query;
    NSURLRequest *request=[NSURLRequest requestWithURL:u.URL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10];
    self.agentTask=[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSDictionary *json=nil;
        if(!error&&((NSHTTPURLResponse *)response).statusCode==200&&data.length>0&&data.length<=65536){
            id body=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];if([body isKindOfClass:NSDictionary.class])json=body;
        }
        dispatch_async(dispatch_get_main_queue(),^{if(self.panel&&self.submission==g){self.agentTask=nil;done(json);}});
    }];[self.agentTask resume];
}
- (void)cityWeather:(NSString *)city generation:(NSUInteger)g completion:(void (^)(BOOL,NSString *))done {
    NSString *failure=[NSString stringWithFormat:@"未能读取「%@」的天气，请检查网络或换一个城市名。",city];
    [self weatherJSON:@"https://geocoding-api.open-meteo.com/v1/search" params:@{@"language":@"zh",@"count":@"1",@"name":city} generation:g completion:^(NSDictionary *geo){
        NSDictionary *loc=[geo[@"results"] isKindOfClass:NSArray.class]?[geo[@"results"] firstObject]:nil;
        if(![loc isKindOfClass:NSDictionary.class]||![loc[@"latitude"] isKindOfClass:NSNumber.class]||![loc[@"longitude"] isKindOfClass:NSNumber.class]){done(NO,failure);return;}
        NSDictionary *params=@{@"latitude":[loc[@"latitude"] stringValue],@"longitude":[loc[@"longitude"] stringValue],@"current":@"temperature_2m,relative_humidity_2m",@"daily":@"temperature_2m_min,temperature_2m_max,precipitation_probability_max",@"timezone":@"auto",@"forecast_days":@"2"};
        [self weatherJSON:@"https://api.open-meteo.com/v1/forecast" params:params generation:g completion:^(NSDictionary *forecast){
            NSDictionary *current=forecast[@"current"],*daily=forecast[@"daily"];
            if(![daily isKindOfClass:NSDictionary.class]||![current isKindOfClass:NSDictionary.class]||![current[@"temperature_2m"] isKindOfClass:NSNumber.class]||![current[@"relative_humidity_2m"] isKindOfClass:NSNumber.class]){done(NO,failure);return;}
            NSMutableArray *lines=[NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%@ · %@\n当前 %@ °C，湿度 %@%%",loc[@"name"],loc[@"country"]?:@"",current[@"temperature_2m"],current[@"relative_humidity_2m"]]];
            for(NSString *key in @[@"temperature_2m_min",@"temperature_2m_max",@"precipitation_probability_max"]){
                NSArray *a=daily[key];if(![a isKindOfClass:NSArray.class]||a.count<2||![a[0] isKindOfClass:NSNumber.class]||![a[1] isKindOfClass:NSNumber.class]){done(NO,failure);return;}
            }
            for(NSUInteger i=0;i<2;i++)[lines addObject:[NSString stringWithFormat:@"%@ %@～%@ °C，最高降水概率 %@%%",i==0?@"今天":@"明天",daily[@"temperature_2m_min"][i],daily[@"temperature_2m_max"][i],daily[@"precipitation_probability_max"][i]]];
            [lines addObject:@"天气数据：Open-Meteo"];done(YES,[lines componentsJoinedByString:@"\n"]);
        }];
    }];
}
- (void)displayReminder:(NSString *)message {
    [self.reminderNotice close];
    NSPanel *panel=[[NSPanel alloc]initWithContentRect:NSMakeRect(0,0,300,90) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    self.reminderNotice=panel;panel.releasedWhenClosed=NO;panel.level=NSFloatingWindowLevel+2;
    panel.hidesOnDeactivate=NO;panel.opaque=NO;panel.backgroundColor=NSColor.clearColor;
    NSView *box=panel.contentView;box.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];box.wantsLayer=YES;
    box.layer.backgroundColor=NSColor.whiteColor.CGColor;box.layer.cornerRadius=15;box.layer.borderWidth=3;box.layer.borderColor=NSColor.blackColor.CGColor;
    NSTextField *heading=[NSTextField labelWithString:@"奶蛙提醒你"];heading.font=[NSFont boldSystemFontOfSize:15];heading.frame=NSMakeRect(14,58,270,22);[box addSubview:heading];
    NSTextField *body=[NSTextField wrappingLabelWithString:message];body.frame=NSMakeRect(14,10,272,43);body.maximumNumberOfLines=2;body.lineBreakMode=NSLineBreakByTruncatingTail;[box addSubview:body];
    NSRect frame=(self.window.screen?:NSScreen.mainScreen).visibleFrame;
    [panel setFrameOrigin:NSMakePoint(NSMaxX(frame)-312,NSMaxY(frame)-104)];[panel orderFrontRegardless];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,12*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(self.reminderNotice==panel){[panel close];self.reminderNotice=nil;}
    });
}
- (void)refreshReminders {
    [self.reminderTimer invalidate];self.reminderTimer=nil;
    NSDictionary *state=[self.prefs objectForKey:@"organizer"];
    if(!validOrganizer(state))return;
    NSArray *items=state[@"items"];if(!items.count)return;
    NSMutableArray *pending=[NSMutableArray array],*due=[NSMutableArray array];
    double now=NSDate.date.timeIntervalSince1970,next=0;
    for(NSDictionary *item in items){
        double when=[item[@"due"] doubleValue];
        if(when>0&&when<=now){[due addObject:item[@"text"]];continue;}
        [pending addObject:item];if(when>0&&(next==0||when<next))next=when;
    }
    if(due.count){
        [self displayReminder:[due componentsJoinedByString:@"\n"]];
        [self.prefs setObject:@{@"next":state[@"next"],@"items":pending} forKey:@"organizer"];
    }
    if(next>0)self.reminderTimer=[NSTimer scheduledTimerWithTimeInterval:MAX(.25,MIN(60,next-now)) repeats:NO block:^(NSTimer *timer){[self refreshReminders];}];
}
- (NSString *)utility:(NSDictionary *)action success:(BOOL *)ok {
    NSString *ident=action[@"id"],*value=action[@"value"];
    if([ident isEqual:@"clipboard_show"]){
        NSString *text=[NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        if(!text.length)return @"剪贴板里没有文字。";
        return text.length<=2048?text:[[text substringToIndex:2048] stringByAppendingString:@"\n（仅显示前 2048 字）"];
    }
    if([ident isEqual:@"clipboard_copy"]){
        NSPasteboard *pb=NSPasteboard.generalPasteboard;[pb clearContents];*ok=[pb setString:value forType:NSPasteboardTypeString];return *ok?@"已复制到剪贴板。":@"无法写入剪贴板。";
    }
    if([ident isEqual:@"system_info"])return [NSString stringWithFormat:@"macOS %@ · %lu 个逻辑处理器",NSProcessInfo.processInfo.operatingSystemVersionString,(unsigned long)NSProcessInfo.processInfo.processorCount];
    NSFileManager *fm=NSFileManager.defaultManager;
    if([ident isEqual:@"disk"]){
        NSDictionary *info=[fm attributesOfFileSystemForPath:NSHomeDirectory() error:nil];if(!info){*ok=NO;return @"未能读取磁盘空间。";}
        return [NSString stringWithFormat:@"个人文件夹所在磁盘剩余 %.1f / %.1f GiB",[info[NSFileSystemFreeSize] doubleValue]/1073741824.,[info[NSFileSystemSize] doubleValue]/1073741824.];
    }
    if([ident hasSuffix:@"_folder"]){
        NSURL *url=fm.homeDirectoryForCurrentUser;
        if(![ident isEqual:@"home_folder"])url=[fm URLsForDirectory:([ident isEqual:@"music_folder"]?NSMusicDirectory:NSMoviesDirectory) inDomains:NSUserDomainMask].firstObject;
        *ok=url&&[NSWorkspace.sharedWorkspace openURL:url];return *ok?[@"已打开 " stringByAppendingString:url.lastPathComponent]:@"无法打开文件夹。";
    }
    BOOL reminder=[ident hasPrefix:@"remind_"];NSString *kind=reminder?@"提醒":@"待办";
    NSDictionary *state=[self.prefs objectForKey:@"organizer"];
    if(!validOrganizer(state)){*ok=NO;return @"提醒和待办记录格式异常，无法读写。原记录已保留。";}
    NSMutableArray *items=[state[@"items"] mutableCopy]?:[NSMutableArray array];NSInteger next=[state[@"next"] integerValue];if(next<=0)next=1;
    if([ident hasSuffix:@"_list"]){
        NSMutableArray *lines=[NSMutableArray array];
        NSArray *ordered=[items sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"due" ascending:YES],[NSSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];
        NSDateFormatter *fmt=[NSDateFormatter new];fmt.dateFormat=@"MM-dd HH:mm";
        for(NSDictionary *item in ordered){
            double due=[item[@"due"] doubleValue];if((due>0)!=reminder)continue;
            if(lines.count==30){[lines addObject:@"当前显示前 30 项。"];break;}
            NSString *date=reminder?[[fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:due]] stringByAppendingString:@" "]:@"";
            [lines addObject:[NSString stringWithFormat:@"#%@ %@%@",item[@"id"],date,item[@"text"]]];
        }
        return lines.count?[lines componentsJoinedByString:@"\n"]:[NSString stringWithFormat:@"没有未完成的%@。",kind];
    }
    NSString *message=nil;
    if([ident hasSuffix:@"_add"]){
        NSInteger mins=[action[@"minutes"] integerValue];double due=reminder?(action[@"due"]?[action[@"due"] doubleValue]:NSDate.date.timeIntervalSince1970+mins*60):0;
        [items addObject:@{@"id":@(next),@"due":@(due),@"text":value}];
        NSString *when=reminder?[NSString stringWithFormat:@"（%ld 分钟后）",(long)mins]:@"";
        if(reminder&&action[@"due"]){
            NSDateFormatter *fmt=[NSDateFormatter new];fmt.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];fmt.timeZone=NSTimeZone.localTimeZone;fmt.dateFormat=@"yyyy-MM-dd HH:mm";
            when=[NSString stringWithFormat:@"（%@）",[fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:due]]];
        }
        message=[NSString stringWithFormat:@"已添加%@ #%ld：%@%@",kind,(long)next,value,when];next++;
    }else{
        NSInteger number=value.integerValue;
        NSUInteger idx=[items indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger index,BOOL *stop){return [item[@"id"] integerValue]==number&&([item[@"due"] doubleValue]>0)==reminder;}];
        if(idx==NSNotFound){*ok=NO;return [NSString stringWithFormat:@"找不到%@ #%ld。",kind,(long)number];}
        [items removeObjectAtIndex:idx];message=[NSString stringWithFormat:@"%@ #%ld。",reminder?@"已取消提醒":@"已完成待办",(long)number];
    }
    [self.prefs setObject:@{@"next":@(next),@"items":items} forKey:@"organizer"];if(reminder)[self refreshReminders];return message;
}
@end
