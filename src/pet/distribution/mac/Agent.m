#import "Pet.h"
#import <Security/Security.h>

@interface AgentPanel : NSPanel @end
@implementation AgentPanel
- (BOOL)canBecomeKeyWindow {return YES;}
@end

static NSDictionary *catalog(void) {
    static NSDictionary *value;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSURL *url=[NSBundle.mainBundle URLForResource:@"agent-catalog" withExtension:@"json"];
        NSData *data=[NSData dataWithContentsOfURL:url];
        if(data)value=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    });
    return value;
}
static NSMutableDictionary *keyQuery(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:@"app.naiwa.keyboardpet.agenttrial",
              (__bridge id)kSecAttrAccount:@"provider"} mutableCopy];
}
static NSDictionary *readConfig(OSStatus *status) {
    NSMutableDictionary *q=keyQuery();q[(__bridge id)kSecReturnData]=@YES;
    CFTypeRef item=NULL;*status=SecItemCopyMatching((__bridge CFDictionaryRef)q,&item);
    if(*status!=errSecSuccess)return nil;
    NSData *data=CFBridgingRelease(item);
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}
static BOOL saveConfig(NSDictionary *config) {
    NSMutableDictionary *q=keyQuery();
    NSData *data=[NSJSONSerialization dataWithJSONObject:config options:0 error:nil];
    NSDictionary *update=@{(__bridge id)kSecValueData:data};
    OSStatus status=SecItemUpdate((__bridge CFDictionaryRef)q,(__bridge CFDictionaryRef)update);
    if(status==errSecItemNotFound){[q addEntriesFromDictionary:update];status=SecItemAdd((__bridge CFDictionaryRef)q,NULL);}
    return status==errSecSuccess;
}
static NSURL *endpoint(NSDictionary *config) {
    NSURLComponents *u=[NSURLComponents componentsWithString:config[@"address"]];
    NSString *scheme=u.scheme.lowercaseString,*host=u.host.lowercaseString;
    BOOL local=[@[@"localhost",@"127.0.0.1",@"::1",@"[::1]"] containsObject:host?:@""];
    if(!host.length||u.user||u.password||u.query||u.fragment||
       !([scheme isEqual:@"https"]||(local&&[scheme isEqual:@"http"]))||![config[@"model"] length])return nil;
    NSString *path=u.path;while([path hasSuffix:@"/"])path=[path substringToIndex:path.length-1];
    if(![path hasSuffix:@"/chat/completions"])path=[path stringByAppendingString:@"/chat/completions"];
    u.path=path;return u.URL;
}

typedef void (^AgentResponse)(NSArray *,NSString *,NSString *);
static NSURL *webAddress(NSString *value){
    if([value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound||[value containsString:@"\\"])return nil;
    NSURLComponents *u=[NSURLComponents componentsWithString:value];
    if(!u.host.length||u.user||u.password||![@[@"http",@"https"] containsObject:u.scheme.lowercaseString?:@""])return nil;
    return u.URL;
}
static void parseResponse(NSData *data,BOOL probe,AgentResponse done){
    @try{
        NSDictionary *root=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *msg=[root[@"choices"] firstObject][@"message"];
        NSArray *calls=msg[@"tool_calls"];NSMutableArray *ids=[NSMutableArray array];
        if(calls.count){
            for(NSDictionary *call in calls){
                NSDictionary *func=call[@"function"];
                if(![call[@"type"] isEqual:@"function"]||![func[@"name"] isEqual:@"desktop"])goto invalid;
                NSDictionary *args=[NSJSONSerialization JSONObjectWithData:[func[@"arguments"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if(args.count!=1||![args[@"actions"] isKindOfClass:NSArray.class])goto invalid;
                for(id raw in args[@"actions"]){
                    NSString *ident=raw,*value=@"";NSNumber *minutes=nil;
                    if([raw isKindOfClass:NSDictionary.class]){
                        for(NSString *key in raw)if(![key isEqual:@"id"]&&![key isEqual:@"value"]&&![key isEqual:@"minutes"])goto invalid;
                        ident=raw[@"id"];value=raw[@"value"]?:@"";minutes=raw[@"minutes"];
                    }
                    if(![ident isKindOfClass:NSString.class]||![value isKindOfClass:NSString.class]||!catalog()[@"actions"][ident]||ids.count>=4)goto invalid;
                    value=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if([catalog()[@"parameterized"] containsObject:ident]!=(value.length>0)||value.length>2048)goto invalid;
                    NSMutableCharacterSet *bad=[NSMutableCharacterSet characterSetWithRange:NSMakeRange(0,32)];[bad addCharactersInRange:NSMakeRange(127,33)];[bad removeCharactersInString:@"\n\r\t"];
                    if([value rangeOfCharacterFromSet:bad].location!=NSNotFound||([ident isEqual:@"open_url"]&&!webAddress(value)))goto invalid;
                    if([ident isEqual:@"remind_add"]){
                        if(![minutes isKindOfClass:NSNumber.class]||CFGetTypeID((__bridge CFTypeRef)minutes)==CFBooleanGetTypeID()||
                           minutes.integerValue<1||minutes.integerValue>10080||minutes.doubleValue!=minutes.integerValue)goto invalid;
                    }else if(minutes)goto invalid;
                    if([ident isEqual:@"weather"]&&value.length>100)goto invalid;
                    if(( [ident isEqual:@"todo_done"]||[ident isEqual:@"remind_cancel"] )&&[value rangeOfString:@"^[1-9][0-9]{0,8}$" options:NSRegularExpressionSearch].location==NSNotFound)goto invalid;
                    if([ident isEqual:@"launch_app"]&&[value rangeOfString:@"\\A[\\p{L}\\p{N} ._()+-]{1,96}\\z" options:NSRegularExpressionSearch].location==NSNotFound)goto invalid;
                    [ids addObject:@{@"id":ident,@"value":value,@"minutes":minutes?:@0}];
                }
            }
            NSArray *names=[ids valueForKey:@"id"];
            if(!ids.count||([names containsObject:@"power"]&&ids.count!=1)||(probe&&![names isEqual:@[@"time"]]))goto invalid;
            done(ids,nil,nil);return;
        }
        NSString *text=msg[@"content"];
        if(!probe&&[text isKindOfClass:NSString.class]&&text.length){done(nil,text,nil);return;}
    }@catch(NSException *exception){}
invalid:
    done(nil,nil,@"模型返回了无法识别的结果，请检查模型是否支持工具调用。");
}

@interface AgentHTTP : NSObject <NSURLSessionDataDelegate>
@property(strong) NSMutableData *data;
@property(copy) AgentResponse done;
@property BOOL probe,tooLarge,ended,invalid;
@property NSUInteger received;
@property(copy) void (^progress)(NSString *);
@property(strong) NSMutableString *eventData,*reply;
@property(copy) NSString *finish;
@property(strong) NSMutableDictionary *calls;
@property double lastUpdate;
@end
@implementation AgentHTTP
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {completion(nil);}
- (BOOL)streamed:(NSURLSessionTask *)task {
    return [task.response.MIMEType.lowercaseString isEqual:@"text/event-stream"];
}
- (void)consumeEvent {
    NSString *payload=self.eventData.copy;[self.eventData setString:@""];
    if(!payload.length||self.ended)return;
    if([payload isEqual:@"[DONE]"]){self.ended=YES;return;}
    @try{
        NSDictionary *packet=[NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if(packet[@"error"]||![packet[@"choices"] isKindOfClass:NSArray.class]){self.invalid=YES;return;}
        NSDictionary *choice=[packet[@"choices"] firstObject];if(!choice)return;
        if([choice[@"finish_reason"] isKindOfClass:NSString.class])self.finish=choice[@"finish_reason"];
        NSDictionary *delta=choice[@"delta"];NSString *piece=delta[@"content"];
        if([piece isKindOfClass:NSString.class]&&piece.length){
            BOOL first=!self.reply.length;[self.reply appendString:piece];
            if(self.reply.length>65536){self.tooLarge=YES;return;}
            if(self.progress&&(first||nowSeconds()-self.lastUpdate>=.045)){self.progress(self.reply.copy);self.lastUpdate=nowSeconds();}
        }
        if(!delta[@"tool_calls"]||delta[@"tool_calls"]==NSNull.null)return;
        for(NSDictionary *call in delta[@"tool_calls"]){
            NSNumber *index=call[@"index"];
            if(![index isKindOfClass:NSNumber.class]||index.integerValue<0||index.integerValue>=4||
               (call[@"type"]&&![call[@"type"] isEqual:@"function"])){self.invalid=YES;return;}
            NSArray *parts=self.calls[index];if(!parts){parts=@[[NSMutableString string],[NSMutableString string]];self.calls[index]=parts;}
            NSDictionary *func=call[@"function"];
            if([func[@"name"] isKindOfClass:NSString.class])[parts[0] appendString:func[@"name"]];
            if([func[@"arguments"] isKindOfClass:NSString.class])[parts[1] appendString:func[@"arguments"]];
        }
    }@catch(NSException *exception){self.invalid=YES;}
}
- (void)line:(NSString *)line {
    if(!line.length){[self consumeEvent];return;}
    if(![line hasPrefix:@"data:"])return;
    NSString *part=[line substringFromIndex:5];if([part hasPrefix:@" "])part=[part substringFromIndex:1];
    if(self.eventData.length)[self.eventData appendString:@"\n"];[self.eventData appendString:part];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)part {
    BOOL stream=[self streamed:task];self.received+=part.length;
    if(self.received>(stream?2097152:131072)){self.tooLarge=YES;[task cancel];return;}
    if(!stream){[self.data appendData:part];return;}
    if(((NSHTTPURLResponse *)task.response).statusCode!=200)return;
    const uint8_t *bytes=part.bytes;NSUInteger start=0;
    for(NSUInteger i=0;i<part.length;i++){
        if(bytes[i]!=10)continue;
        [self.data appendBytes:bytes+start length:i-start];start=i+1;
        NSString *line=[[NSString alloc]initWithData:self.data encoding:NSUTF8StringEncoding];self.data.length=0;
        if(!line){self.invalid=YES;[task cancel];return;}
        if([line hasSuffix:@"\r"])line=[line substringToIndex:line.length-1];
        [self line:line];if(self.ended||self.invalid||self.tooLarge){[task cancel];return;}
    }
    if(start<part.length)[self.data appendBytes:bytes+start length:part.length-start];
}
- (void)finishStream {
    if(self.data.length){NSString *line=[[NSString alloc]initWithData:self.data encoding:NSUTF8StringEncoding];if(line)[self line:[line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];else self.invalid=YES;}
    [self consumeEvent];
    BOOL complete=self.calls.count?[self.finish isEqual:@"tool_calls"]:(self.ended||[self.finish isEqual:@"stop"]);
    if(self.invalid||!complete||[self.finish isEqual:@"length"]||[self.finish isEqual:@"content_filter"]){self.done(nil,nil,@"回复中断或未完整生成，请重新发送。");return;}
    NSMutableArray *calls=[NSMutableArray array];
    for(NSNumber *key in [self.calls.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        NSArray *p=self.calls[key];[calls addObject:@{@"type":@"function",@"function":@{@"name":p[0],@"arguments":p[1]}}];
    }
    NSDictionary *message=@{@"content":self.reply,@"tool_calls":calls};
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"choices":@[@{@"message":message}]} options:0 error:nil];
    parseResponse(data,self.probe,self.done);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSInteger code=((NSHTTPURLResponse *)task.response).statusCode;
    if(self.tooLarge)self.done(nil,nil,@"模型回复过长。");
    else if(self.invalid)self.done(nil,nil,@"无法识别流式回复，请重新发送。");
    else if(error&&!self.ended)self.done(nil,nil,@"连接失败、已取消或超时，请检查网络和地址。");
    else if(code<200||code>=300)self.done(nil,nil,[NSString stringWithFormat:@"API 返回 HTTP %ld，请核对地址、模型、密钥和额度。",(long)code]);
    else if([self streamed:task])[self finishStream];
    else parseResponse(self.data,self.probe,self.done);
    [session finishTasksAndInvalidate];
}
@end
static NSURLSessionDataTask *sendBody(NSDictionary *config,NSDictionary *body,BOOL probe,void (^progress)(NSString *),AgentResponse done);
static NSArray *withHistory(NSString *system,NSArray *history,NSString *input){
    NSMutableArray *messages=[NSMutableArray arrayWithObject:@{@"role":@"system",@"content":system}];
    if(history)[messages addObjectsFromArray:history];[messages addObject:@{@"role":@"user",@"content":input}];return messages;
}
static NSURLSessionDataTask *ask(NSDictionary *config,NSString *input,NSArray *history,BOOL probe,void (^progress)(NSString *),AgentResponse done) {
    NSURL *url=endpoint(config);
    if(!url||!catalog()){done(nil,nil,@"请检查 API 地址和模型名称。本机可用 HTTP，远程请用 HTTPS。");return nil;}
    NSArray *ids=[catalog()[@"actions"] allKeys];
    NSDictionary *item=@{@"type":@"object",@"properties":@{@"id":@{@"type":@"string",@"enum":ids},@"value":@{@"type":@"string",@"description":catalog()[@"argumentHelp"]},@"minutes":@{@"type":@"integer",@"minimum":@1,@"maximum":@10080,@"description":@"仅 remind_add 使用"}},@"required":@[@"id",@"value"],@"additionalProperties":@NO};
    NSDictionary *params=@{@"type":@"object",@"properties":@{@"actions":@{@"type":@"array",@"items":item}},@"required":@[@"actions"],@"additionalProperties":@NO};
    NSDictionary *func=@{@"name":@"desktop",@"description":@"按顺序执行已请求的本机操作",@"parameters":params};
    NSDictionary *body=@{@"stream":@( !probe ),@"model":config[@"model"],@"messages":withHistory([catalog()[@"prompt"] stringByAppendingString:@" 当前系统 macOS。历史消息仅供理解指代，只执行本条用户消息要求的操作。weather 的 value 填用户指定的城市名，查当前、今天和明天天气；缺少城市先询问。"],history,input),@"tools":@[@{@"type":@"function",@"function":func}]};
    return sendBody(config,body,probe,progress,done);
}
static NSURLSessionDataTask *sendBody(NSDictionary *config,NSDictionary *body,BOOL probe,void (^progress)(NSString *),AgentResponse done){
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:endpoint(config)];r.HTTPMethod=@"POST";
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    if([config[@"key"] length])[r setValue:[@"Bearer " stringByAppendingString:config[@"key"]] forHTTPHeaderField:@"Authorization"];
    r.HTTPBody=[NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    AgentHTTP *delegate=[AgentHTTP new];delegate.done=done;delegate.progress=progress;delegate.calls=[NSMutableDictionary dictionary];delegate.reply=[NSMutableString string];delegate.eventData=[NSMutableString string];delegate.probe=probe;delegate.data=[NSMutableData data];
    NSURLSessionConfiguration *c=NSURLSessionConfiguration.ephemeralSessionConfiguration;c.timeoutIntervalForRequest=35;c.timeoutIntervalForResource=40;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:c delegate:delegate delegateQueue:NSOperationQueue.mainQueue];
    NSURLSessionDataTask *task=[session dataTaskWithRequest:r];[task resume];return task;
}
@interface AgentForm : NSObject
@property(strong) NSButton *enabled,*testButton,*saveButton;
@property(strong) NSTextField *address,*model,*key,*message;
@property(strong) NSURLSessionDataTask *task;
@property(weak) Pet *pet;
- (void)close:(id)sender;
- (void)test:(id)sender;
- (void)save:(id)sender;
@end
@implementation AgentForm
- (NSDictionary *)config {
    NSCharacterSet *ws=NSCharacterSet.whitespaceAndNewlineCharacterSet;
    return @{@"address":[self.address.stringValue stringByTrimmingCharactersInSet:ws],@"model":[self.model.stringValue stringByTrimmingCharactersInSet:ws],@"key":[self.key.stringValue stringByTrimmingCharactersInSet:ws]};
}
- (void)close:(id)sender { [self.task cancel];[self.pet.agentSettings close];self.pet.agentSettings=nil;self.pet.agentForm=nil; }
- (void)test:(id)sender {
    self.testButton.enabled=self.saveButton.enabled=NO;self.message.stringValue=@"正在验证模型和工具调用…";
    self.task=ask([self config],@"调用 desktop 查询时间，只返回 time。",nil,YES,nil,^(NSArray *ids,NSString *text,NSString *error){
        self.message.stringValue=error?:@"连接成功，模型支持桌面工具。";self.testButton.enabled=self.saveButton.enabled=YES;self.task=nil;
    });
}
- (void)save:(id)sender {
    NSDictionary *config=[self config];BOOL on=self.enabled.state==NSControlStateValueOn;
    if(on&&!endpoint(config)){self.message.stringValue=@"请检查 API 地址和模型名称。";return;}
    if(!saveConfig(config)){self.message.stringValue=@"无法存入当前用户的钥匙串。";return;}
    [self.pet.prefs setBool:on forKey:@"agentEnabled"];[self close:nil];
}
@end
@implementation Pet (Agent)
- (NSString *)explicitBrowserQuery:(NSString *)input {
    NSString *pattern=catalog()[@"browserSearchPattern"];if(!pattern)return nil;
    NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *m=[rx firstMatchInString:input options:0 range:NSMakeRange(0,input.length)];
    return m?[[input substringWithRange:[m rangeAtIndex:1]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:nil;
}
- (NSString *)toolHelp {return catalog()[@"help"];}
- (void)openAgentSettings {
    if(self.agentSettings){[self.agentSettings makeKeyAndOrderFront:nil];return;}
    OSStatus status;NSDictionary *old=readConfig(&status);
    AgentForm *form=[AgentForm new];self.agentForm=form;form.pet=self;
    NSPanel *w=[[AgentPanel alloc]initWithContentRect:NSMakeRect(0,0,390,340) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];self.agentSettings=w;
    w.releasedWhenClosed=NO;w.level=NSFloatingWindowLevel+2;w.hidesOnDeactivate=NO;w.opaque=NO;w.backgroundColor=NSColor.clearColor;w.movableByWindowBackground=YES;
    NSView *v=w.contentView;v.wantsLayer=YES;v.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];v.layer.backgroundColor=NSColor.whiteColor.CGColor;v.layer.cornerRadius=18;v.layer.borderColor=NSColor.blackColor.CGColor;v.layer.borderWidth=2;
    NSTextField *title=[NSTextField labelWithString:@"奶蛙 · AI 设置"];title.font=[NSFont boldSystemFontOfSize:18];title.frame=NSMakeRect(18,299,200,26);[v addSubview:title];
    NSButton *close=[NSButton buttonWithTitle:@"关闭" target:form action:@selector(close:)];close.frame=NSMakeRect(311,298,64,28);[v addSubview:close];
    form.enabled=[NSButton checkboxWithTitle:@"启用 AI 对话和桌面操作" target:nil action:nil];form.enabled.state=(!old||[self.prefs boolForKey:@"agentEnabled"]);form.enabled.frame=NSMakeRect(17,270,320,22);[v addSubview:form.enabled];
    form.address=[NSTextField textFieldWithString:old[@"address"]?:@""];form.model=[NSTextField textFieldWithString:old[@"model"]?:@""];form.key=[NSSecureTextField new];form.key.stringValue=old[@"key"]?:@"";
    NSArray *controls=@[form.address,form.model,form.key],*labels=@[@"API 地址（如 https://api.openai.com/v1）",@"模型名称",@"API 密钥"];
    for(NSInteger i=0;i<3;i++){
        CGFloat y=242-i*55;NSTextField *label=[NSTextField labelWithString:labels[i]];label.frame=NSMakeRect(18,y,350,20);[v addSubview:label];
        NSTextField *field=controls[i];field.frame=NSMakeRect(18,y-25,354,25);[v addSubview:field];
    }
    form.message=[NSTextField wrappingLabelWithString:(status==errSecSuccess||status==errSecItemNotFound)?@"密钥保存在本机钥匙串。":@"无法读取钥匙串，请检查访问权限。"];form.message.frame=NSMakeRect(18,52,354,43);[v addSubview:form.message];
    form.testButton=[NSButton buttonWithTitle:@"测试连接" target:form action:@selector(test:)];form.saveButton=[NSButton buttonWithTitle:@"保存" target:form action:@selector(save:)];
    form.testButton.frame=NSMakeRect(14,14,95,30);form.saveButton.frame=NSMakeRect(114,14,72,30);form.saveButton.bezelColor=NSColor.systemYellowColor;[v addSubview:form.testButton];[v addSubview:form.saveButton];
    [w center];[NSApp activateIgnoringOtherApps:YES];[w makeKeyAndOrderFront:nil];
}
- (void)closeBubble {
    self.webSourceLinks=nil;
    [self.dotsTimer invalidate];self.dotsTimer=nil;
    if(self.bubble)[self.panel removeChildWindow:self.bubble];[self.bubble close];self.bubble=nil;self.bubbleScroll=nil;
}
- (void)placeBubble {
    if(!self.bubble)return;
    NSRect area=(self.window.screen?:NSScreen.mainScreen).visibleFrame,pet=self.window.frame;
    NSSize size=self.bubble.frame.size;
    CGFloat x=NSMinX(pet)+pet.size.width*.51,y=NSMaxY(pet)-pet.size.height*.28;
    BOOL left=x-NSMinX(area)>=NSMaxX(area)-x,above=NSMaxY(area)-y>=size.height+10;
    CGFloat edge=x+(left?-1:1)*pet.size.width*.12;
    CGFloat bx=left?edge-size.width:edge,by=above?y:y-size.height;
    [self.bubble setFrameOrigin:NSMakePoint(MAX(NSMinX(area),MIN(NSMaxX(area)-size.width,bx)),MAX(NSMinY(area),MIN(NSMaxY(area)-size.height,by)))];
    CACornerMask square=above?(left?kCALayerMaxXMinYCorner:kCALayerMinXMinYCorner):(left?kCALayerMaxXMaxYCorner:kCALayerMinXMaxYCorner);
    self.bubble.contentView.layer.maskedCorners=(kCALayerMinXMinYCorner|kCALayerMinXMaxYCorner|kCALayerMaxXMinYCorner|kCALayerMaxXMaxYCorner)&~square;
}
- (void)paintBubble:(NSString *)message {
    if(!self.panel)return;
    BOOL create=!self.bubble;
    if(create){
        NSPanel *b=[[NSPanel alloc]initWithContentRect:NSMakeRect(0,0,120,42) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        self.bubble=b;b.releasedWhenClosed=NO;b.hidesOnDeactivate=NO;b.opaque=NO;b.backgroundColor=NSColor.clearColor;b.level=self.panel.level;
        b.contentView.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];b.contentView.wantsLayer=YES;
        CALayer *layer=b.contentView.layer;layer.cornerRadius=15;layer.borderWidth=3;layer.borderColor=NSColor.blackColor.CGColor;layer.backgroundColor=NSColor.whiteColor.CGColor;
        NSScrollView *scroll=[NSScrollView new];scroll.drawsBackground=NO;scroll.scrollerStyle=NSScrollerStyleOverlay;scroll.autohidesScrollers=YES;
        NSTextView *view=[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,100,22)];
        view.editable=NO;view.selectable=YES;view.drawsBackground=NO;view.font=[NSFont systemFontOfSize:14];view.textColor=NSColor.blackColor;view.textContainerInset=NSZeroSize;
        view.textContainer.lineFragmentPadding=0;view.textContainer.widthTracksTextView=YES;
        scroll.documentView=view;self.bubbleScroll=scroll;[b.contentView addSubview:scroll];
    }
    NSTextView *view=(NSTextView *)self.bubbleScroll.documentView;
    NSRect fit=[message boundingRectWithSize:NSMakeSize(264,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:@{NSFontAttributeName:view.font}];
    CGFloat w=MAX(104,MIN(305,ceil(fit.size.width)+35)),h=MAX(42,MIN(162,ceil(fit.size.height)+24));
    [self.bubble setContentSize:NSMakeSize(w,h)];self.bubbleScroll.frame=NSMakeRect(13,9,w-26,h-18);
    self.bubbleScroll.hasVerticalScroller=fit.size.height>h-18;
    [view setFrameSize:NSMakeSize(w-26,h-18)];view.string=message;[view.layoutManager ensureLayoutForTextContainer:view.textContainer];
    CGFloat used=[view.layoutManager usedRectForTextContainer:view.textContainer].size.height;
    [view setFrameSize:NSMakeSize(w-26,MAX(h-18,ceil(used)+2))];
    [view scrollRangeToVisible:NSMakeRange(message.length,0)];[self placeBubble];
    if(create){[self.panel addChildWindow:self.bubble ordered:NSWindowAbove];[self.bubble orderFront:nil];}
}
- (void)showBubble:(NSString *)message {
    [self.dotsTimer invalidate];self.dotsTimer=nil;[self paintBubble:message];
}
- (void)startThinkingBubble {
    [self showBubble:@"思考中."];__block NSUInteger dots=1;
    self.dotsTimer=[NSTimer scheduledTimerWithTimeInterval:.36 repeats:YES block:^(NSTimer *timer){
        dots=dots%3+1;[self paintBubble:[@"思考中" stringByAppendingString:[@"..." substringToIndex:dots]]];
    }];
}
- (void)agentFinished:(BOOL)ok text:(NSString *)text {
    self.agentTask=nil;self.turnConfig=nil;self.agentBusy=NO;self.input.editable=YES;[self result:ok message:text];
    NSTextView *view=(NSTextView *)self.bubbleScroll.documentView;
    [view.string enumerateSubstringsInRange:NSMakeRange(0,view.string.length) options:NSStringEnumerationByLines usingBlock:^(NSString *line,NSRange range,NSRange full,BOOL *stop){
        if([self.webSourceLinks containsObject:line])[view.textStorage addAttribute:NSLinkAttributeName value:[NSURL URLWithString:line] range:range];
    }];
    [view scrollRangeToVisible:NSMakeRange(0,0)];
}
- (NSString *)noteResult:(NSString *)ident value:(NSString *)value {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *support=[fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir=[support URLByAppendingPathComponent:@"NaiwaKeyboardPet/notes" isDirectory:YES];
    if(![fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil])return nil;
    if([ident isEqual:@"save_note"]){
        NSString *file=[NSString stringWithFormat:@"%020llu-%@.txt",(unsigned long long)clock_gettime_nsec_np(CLOCK_REALTIME),NSUUID.UUID.UUIDString];
        if(![value writeToURL:[dir URLByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:nil])return nil;
        return [@"便签已保存：" stringByAppendingString:value];
    }
    NSArray *files=[fm contentsOfDirectoryAtPath:dir.path error:nil];if(!files)return nil;
    NSMutableArray *notes=[NSMutableArray array];
    for(NSString *file in [[files sortedArrayUsingSelector:@selector(compare:)] reverseObjectEnumerator]){
        if(![file.pathExtension isEqual:@"txt"])continue;
        NSString *note=[NSString stringWithContentsOfURL:[dir URLByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil];
        if(!note)return nil;
        [notes addObject:[@"• " stringByAppendingString:note]];if(notes.count==5)break;
    }
    return notes.count?[notes componentsJoinedByString:@"\n"]:@"还没有便签。";
}
- (void)runActions:(NSArray *)ids index:(NSUInteger)i lines:(NSMutableArray *)lines success:(BOOL)success generation:(NSUInteger)g {
    if(g!=self.submission||!self.panel)return;
    if(i==ids.count){[self agentFinished:success text:[lines componentsJoinedByString:@"\n"]];return;}
    NSString *ident=ids[i][@"id"],*value=ids[i][@"value"],*local=catalog()[@"actions"][ident][1];
    if([ident isEqual:@"search_web"]||[ident isEqual:@"search_news"]){
        NSString *question=self.input.stringValue;NSDictionary *config=self.turnConfig;
        [self showBubble:@"正在查找网页…"];
        [self searchWeb:value news:[ident isEqual:@"search_news"] hosts:catalog()[@"excerptHosts"] generation:g completion:^(NSArray *sources,NSString *error){
            if(!sources.count){
                [lines addObject:error?:@"没有找到可用的搜索资料，可以换个关键词再试。"];
                [self runActions:ids index:i+1 lines:lines success:NO generation:g];return;
            }
            NSDateFormatter *today=[NSDateFormatter new];today.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];today.dateFormat=@"yyyy-MM-dd";
            NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"question":question,@"localDate":[today stringFromDate:NSDate.date],@"sources":sources} options:0 error:nil];
            NSDictionary *body=@{@"model":config[@"model"],@"stream":@YES,@"messages":withHistory(catalog()[@"webAnswerPrompt"],[self.chatShelf contextMessages],[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding])};
            [self showBubble:[NSString stringWithFormat:@"正在整理 %lu 条搜索结果…",(unsigned long)sources.count]];
            self.agentTask=sendBody(config,body,NO,^(NSString *part){if(self.panel&&self.submission==g)[self showBubble:part];},^(NSArray *ignored,NSString *reply,NSString *problem){
                if(!self.panel||self.submission!=g)return;
                BOOL summarized=!ignored&&!problem&&reply.length>0;
                NSMutableArray *sections=[NSMutableArray arrayWithObject:summarized?reply:@"暂时没能生成总结。搜索结果摘要："];
                if(!summarized)for(NSDictionary *s in [sources subarrayWithRange:NSMakeRange(0,MIN(3,sources.count))])[sections addObject:[NSString stringWithFormat:@"[%@] %@",s[@"id"],s[@"snippet"]]];
                [sections addObject:@"\n来源（点击网址查看）"];for(NSDictionary *s in sources){
                    [self.webSourceLinks addObject:s[@"url"]];
                    NSString *date=[s[@"published"] length]?[@" · " stringByAppendingString:s[@"published"]]:@"";
                    [sections addObject:[NSString stringWithFormat:@"[%@] %@%@\n%@",s[@"id"],s[@"title"],date,s[@"url"]]];
                }
                [lines addObject:[sections componentsJoinedByString:@"\n"]];[self runActions:ids index:i+1 lines:lines success:success&&summarized generation:g];
            });
        }];return;
    }
    if([ident isEqual:@"weather"]){
        [self cityWeather:value generation:g completion:^(BOOL ok,NSString *msg){
            [lines addObject:msg];[self runActions:ids index:i+1 lines:lines success:success&&ok generation:g];
        }];return;
    }
    if([ident hasPrefix:@"todo_"]||[ident hasPrefix:@"remind_"]||[ident hasPrefix:@"clipboard_"]||
       [ident isEqual:@"system_info"]||[ident isEqual:@"disk"]||[ident hasSuffix:@"_folder"]){
        BOOL ok=YES;NSString *msg=[self utility:ids[i] success:&ok];[lines addObject:msg];
        [self runActions:ids index:i+1 lines:lines success:success&&ok generation:g];return;
    }
    if([ident isEqual:@"launch_app"]){
        NSString *path=[NSWorkspace.sharedWorkspace fullPathForApplication:value];
        if(![path.pathExtension.lowercaseString isEqual:@"app"]){[lines addObject:[@"未找到应用：" stringByAppendingString:value]];[self runActions:ids index:i+1 lines:lines success:NO generation:g];return;}
        [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:path] configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:^(NSRunningApplication *app,NSError *error){
            dispatch_async(dispatch_get_main_queue(),^{BOOL ok=app!=nil&&!error;[lines addObject:[(ok?@"已打开：":@"未能打开：") stringByAppendingString:value]];[self runActions:ids index:i+1 lines:lines success:success&&ok generation:g];});
        }];return;
    }
    if([ident isEqual:@"save_note"]||[ident isEqual:@"recent_notes"]){
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            NSString *msg=[self noteResult:ident value:value];
            dispatch_async(dispatch_get_main_queue(),^{
                [lines addObject:msg?:@"未能读写便签。"];[self runActions:ids index:i+1 lines:lines success:success&&msg!=nil generation:g];
            });
        });return;
    }
    if([ident isEqual:@"open_url"]||[ident isEqual:@"browser_search"]){
        BOOL search=[ident isEqual:@"browser_search"];NSURL *url=nil;
        if(search){
            NSCharacterSet *safe=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
            NSString *query=[value stringByAddingPercentEncodingWithAllowedCharacters:safe];
            url=[NSURL URLWithString:[@"https://www.bing.com/search?q=" stringByAppendingString:query]];
        }else url=webAddress(value);
        BOOL opened=url&&[NSWorkspace.sharedWorkspace openURL:url];
        NSString *msg=search?[NSString stringWithFormat:@"已在浏览器搜索「%@」。",value]:[NSString stringWithFormat:@"已在浏览器打开 %@。",url.host];
        [lines addObject:opened?msg:@"无法打开默认浏览器。"];[self runActions:ids index:i+1 lines:lines success:success&&opened generation:g];return;
    }
    if([ident isEqual:@"power"]){
        self.agentBusy=NO;self.input.editable=YES;self.input.stringValue=@"关机";[self submit:nil];return;
    }
    if([ident isEqual:@"unsupported"]){[lines addObject:@"这项操作我还做不到。"];[self runActions:ids index:i+1 lines:lines success:NO generation:g];return;}
    [self performLocal:local generation:g completion:^(BOOL ok,NSString *msg){
        [lines addObject:msg?:[NSString stringWithFormat:@"未能执行「%@」。",local]];[self runActions:ids index:i+1 lines:lines success:success&&ok generation:g];
    }];
}
- (void)askAgent:(NSString *)text generation:(NSUInteger)g {
    OSStatus status;NSDictionary *config=readConfig(&status);
    if(!config){[self agentFinished:NO text:@"无法读取 AI 配置，请打开 AI 设置。"];return;}
    self.turnConfig=config;self.webSourceLinks=[NSMutableSet set];self.agentBusy=YES;self.input.editable=NO;[self pose:@"think"];
    [self startThinkingBubble];
    self.agentTask=ask(config,text,[self.chatShelf contextMessages],NO,^(NSString *part){
        if(self.panel&&self.agentBusy&&self.submission==g)[self showBubble:part];
    },^(NSArray *ids,NSString *reply,NSString *error){
        if(!self.panel||self.submission!=g)return;
        self.agentTask=nil;
        self.rememberAnswer=!error;
        for(NSDictionary *action in ids)if(![@[@"search_web",@"search_news"] containsObject:action[@"id"]])self.rememberAnswer=NO;
        if(ids)[self runActions:ids index:0 lines:[NSMutableArray array] success:YES generation:g];
        else [self agentFinished:!error text:error?:reply];
    });
}
@end
