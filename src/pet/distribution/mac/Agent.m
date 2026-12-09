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
static NSString *browserID(NSString *name) {
    if(![name isKindOfClass:NSString.class]||!name.length)return nil;
    NSDictionary *aliases=catalog()[@"browserAliases"];
    for(NSString *key in aliases)for(NSString *alias in aliases[key])
        if([alias caseInsensitiveCompare:name]==NSOrderedSame)return key;
    return nil;
}
static NSTextCheckingResult *intentMatch(NSString *key,NSString *input) {
    NSString *pattern=catalog()[key];if(!pattern)return nil;
    NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    return [rx firstMatchInString:input options:0 range:NSMakeRange(0,input.length)];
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
static void parseResponse(NSData *data,BOOL probe,BOOL allowLookup,AgentResponse done){
    @try{
        NSDictionary *root=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *choice=[root[@"choices"] firstObject];
        if([@[@"length",@"content_filter"] containsObject:choice[@"finish_reason"]?:@""]){done(nil,nil,@"模型没有给出完整回复，本次没有执行操作。");return;}
        NSDictionary *msg=choice[@"message"];
        NSArray *calls=msg[@"tool_calls"];NSMutableArray *ids=[NSMutableArray array];
        if(calls.count && allowLookup){
            NSDictionary *call=calls.firstObject,*func=call[@"function"];
            if(calls.count!=1||![call[@"type"] isEqual:@"function"]||![func[@"name"] isEqual:@"lookup_evidence"])goto invalid;
            NSDictionary *args=[NSJSONSerialization JSONObjectWithData:[func[@"arguments"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if(![args isKindOfClass:NSDictionary.class]||![args[@"aspect"] isKindOfClass:NSString.class]||!catalog()[@"researchAspects"][args[@"aspect"]])goto invalid;
            for(NSString *key in args)if(![key isEqual:@"aspect"]&&![key isEqual:@"focus"])goto invalid;
            if(args[@"focus"]&&![args[@"focus"] isKindOfClass:NSString.class])goto invalid;
            done(@[args],nil,nil);return;
        }
        if(calls.count){
            for(NSDictionary *call in calls){
                NSDictionary *func=call[@"function"];
                if(![call[@"type"] isEqual:@"function"]||![func[@"name"] isEqual:@"desktop"])goto invalid;
                NSDictionary *args=[NSJSONSerialization JSONObjectWithData:[func[@"arguments"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if(args.count!=1||![args[@"actions"] isKindOfClass:NSArray.class])goto invalid;
                for(id raw in args[@"actions"]){
                    NSString *ident=raw,*value=@"",*browser=nil;NSNumber *minutes=nil;
                    if([raw isKindOfClass:NSDictionary.class]){
                        for(NSString *key in raw)if(![key isEqual:@"id"]&&![key isEqual:@"value"]&&![key isEqual:@"minutes"]&&![key isEqual:@"browser"]&&![key isEqual:@"after_success"])goto invalid;
                        ident=raw[@"id"];value=raw[@"value"]?:@"";minutes=raw[@"minutes"];
                        if(raw[@"after_success"]&&(![raw[@"after_success"] isKindOfClass:NSNumber.class]||CFGetTypeID((__bridge CFTypeRef)raw[@"after_success"])!=CFBooleanGetTypeID()))goto invalid;
                        if(raw[@"browser"]){browser=browserID(raw[@"browser"]);if(!browser||(![ident isEqual:@"open_url"]&&![ident isEqual:@"browser_search"]&&![ident isEqual:@"repeat_browser_search"]))goto invalid;}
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
                    if(( [ident isEqual:@"copy_result"]||[ident isEqual:@"save_result"] )&&![value isEqual:@"last_reply"]&&(![value isEqual:@"previous_step"]||!ids.count))goto invalid;
                    if([ident isEqual:@"weather"]&&value.length>100)goto invalid;
                    if(( [ident isEqual:@"todo_done"]||[ident isEqual:@"remind_cancel"] )&&[value rangeOfString:@"^[1-9][0-9]{0,8}$" options:NSRegularExpressionSearch].location==NSNotFound)goto invalid;
                    if([ident isEqual:@"launch_app"]&&[value rangeOfString:@"\\A[\\p{L}\\p{N} ._()+-]{1,96}\\z" options:NSRegularExpressionSearch].location==NSNotFound)goto invalid;
                    if(([ident isEqual:@"recall_message"]||[ident isEqual:@"recall_reply"])&&[value rangeOfString:@"^-?[1-9][0-9]{0,8}$" options:NSRegularExpressionSearch].location==NSNotFound)goto invalid;
                    [ids addObject:@{@"id":ident,@"value":value,@"minutes":minutes?:@0,@"browser":browser?:@"",@"after_success":[raw isKindOfClass:NSDictionary.class]?(raw[@"after_success"]?:@NO):@NO}];
                }
            }
            NSArray *names=[ids valueForKey:@"id"];
            if(!ids.count||([names containsObject:@"power"]&&ids.count!=1)||(probe&&![names isEqual:@[@"time"]]))goto invalid;
            for(NSUInteger i=0;i+1<ids.count;i++){
                if(![ids[i][@"id"] isEqual:@"launch_app"])continue;
                NSString *target=browserID(ids[i][@"value"]);if(!target)continue;
                NSUInteger j=i+1;
                for(;j<ids.count;j++){
                    NSDictionary *step=ids[j];
                    if(![@[@"browser_search",@"open_url"] containsObject:step[@"id"]])break;
                    if([step[@"browser"] length]&&![target isEqual:step[@"browser"]])break;
                    NSMutableDictionary *bound=[step mutableCopy];bound[@"browser"]=target;if([ids[i][@"after_success"] boolValue])bound[@"after_success"]=@YES;ids[j]=bound;
                }
                if(j>i+1)[ids removeObjectAtIndex:i];
            }
            done(ids,nil,nil);return;
        }
        NSString *text=msg[@"content"];
        if(!probe&&[text isKindOfClass:NSString.class]){text=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(text.length){done(nil,text,nil);return;}}
    }@catch(NSException *exception){}
invalid:
    done(nil,nil,@"模型返回了无法识别的结果，请检查模型是否支持工具调用。");
}

@interface AgentHTTP : NSObject <NSURLSessionDataDelegate>
@property(strong) NSMutableData *data;
@property(copy) AgentResponse done;
@property BOOL probe,allowLookup,tooLarge,ended,invalid;
@property NSUInteger received;
@property(copy) void (^progress)(NSString *);
@property(strong) NSMutableString *eventData,*reply;
@property(copy) NSString *finish;
@property(strong) NSMutableDictionary *calls;
@property double lastUpdate;
@end
static NSString *httpProblem(NSInteger status,NSData *body){
    id json=body.length?[NSJSONSerialization JSONObjectWithData:body options:0 error:nil]:nil;
    id error=[json isKindOfClass:NSDictionary.class]?json[@"error"]:nil;
    NSString *detail=[error isKindOfClass:NSDictionary.class]&&[error[@"message"] isKindOfClass:NSString.class]?error[@"message"]:@"";
    NSString *reason=nil;
    for(NSString *field in @[@"context_length",@"context length",@"stream",@"tool_choice",@"tools",@"messages",@"model"]){
        if([detail rangeOfString:field options:NSCaseInsensitiveSearch].location!=NSNotFound){reason=field;break;}
    }
    if(status==401||status==403)return [NSString stringWithFormat:@"模型服务返回 HTTP %ld，请检查密钥和该模型的访问权限。",(long)status];
    if(status==429)return @"模型服务返回 HTTP 429，请检查限流或可用额度。";
    return reason?[NSString stringWithFormat:@"模型服务返回 HTTP %ld，错误涉及 %@。",(long)status,reason]:[NSString stringWithFormat:@"模型服务返回 HTTP %ld。",(long)status];
}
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
        if((packet[@"error"]&&packet[@"error"]!=NSNull.null)||![packet[@"choices"] isKindOfClass:NSArray.class]){self.invalid=YES;return;}
        NSDictionary *choice=[packet[@"choices"] firstObject];if(!choice)return;
        if([choice[@"finish_reason"] isKindOfClass:NSString.class])self.finish=choice[@"finish_reason"];
        NSDictionary *delta=choice[@"delta"];
        if(!delta||delta==(id)NSNull.null)return;
        if(![delta isKindOfClass:NSDictionary.class]){self.invalid=YES;return;}
        NSString *piece=delta[@"content"];
        if([piece isKindOfClass:NSString.class]&&piece.length){
            BOOL first=!self.reply.length;[self.reply appendString:piece];
            if(self.reply.length>65536){self.tooLarge=YES;return;}
            if(self.progress&&(first||nowSeconds()-self.lastUpdate>=.045)){self.progress(self.reply.copy);self.lastUpdate=nowSeconds();}
        }
        if(!delta[@"tool_calls"]||delta[@"tool_calls"]==NSNull.null)return;
        for(NSDictionary *call in delta[@"tool_calls"]){
            NSNumber *index=call[@"index"];
            if(![index isKindOfClass:NSNumber.class]||index.integerValue<0||index.integerValue>=4||
               (call[@"type"]&&call[@"type"]!=NSNull.null&&![call[@"type"] isEqual:@"function"])){self.invalid=YES;return;}
            NSArray *parts=self.calls[index];if(!parts){parts=@[[NSMutableString string],[NSMutableString string]];self.calls[index]=parts;}
            NSDictionary *func=call[@"function"];
            if(!func||func==(id)NSNull.null)continue;
            if(![func isKindOfClass:NSDictionary.class]){self.invalid=YES;return;}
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
    NSInteger status=((NSHTTPURLResponse *)task.response).statusCode;
    if(status>=300){NSUInteger room=8192-self.data.length;[self.data appendBytes:part.bytes length:MIN(room,part.length)];return;}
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
    parseResponse(data,self.probe,self.allowLookup,self.done);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSInteger code=((NSHTTPURLResponse *)task.response).statusCode;
    if(self.tooLarge)self.done(nil,nil,@"模型回复过长。");
    else if(self.invalid)self.done(nil,nil,@"无法识别流式回复，请重新发送。");
    else if(code>=300)self.done(nil,nil,httpProblem(code,self.data));
    else if(error&&!self.ended)self.done(nil,nil,@"连接失败、已取消或超时，请检查网络和地址。");
    else if(code<200)self.done(nil,nil,@"未收到有效的模型服务响应。");
    else if([self streamed:task])[self finishStream];
    else parseResponse(self.data,self.probe,self.allowLookup,self.done);
    [session finishTasksAndInvalidate];
}
@end
static NSURLSessionDataTask *sendBody(NSDictionary *config,NSDictionary *body,BOOL probe,void (^progress)(NSString *),AgentResponse done);
static NSArray *withHistory(NSString *system,NSArray *history,NSString *input){
    NSMutableArray *messages=[NSMutableArray arrayWithObject:@{@"role":@"system",@"content":system}];
    if(history)[messages addObjectsFromArray:history];[messages addObject:@{@"role":@"user",@"content":input}];return messages;
}
static NSURLSessionDataTask *ask(NSDictionary *config,NSString *input,NSArray *history,BOOL probe,BOOL retry,void (^progress)(NSString *),AgentResponse done) {
    NSURL *url=endpoint(config);
    if(!url||!catalog()){done(nil,nil,@"请检查 API 地址和模型名称。本机可用 HTTP，远程请用 HTTPS。");return nil;}
    NSArray *ids=[catalog()[@"actions"] allKeys];
    NSDictionary *item=@{@"type":@"object",@"properties":@{@"id":@{@"type":@"string",@"enum":ids},@"value":@{@"type":@"string",@"description":catalog()[@"argumentHelp"]},@"browser":@{@"type":@"string",@"enum":[catalog()[@"browserAliases"] allKeys]},@"after_success":@{@"type":@"boolean",@"description":@"本步仅在此前步骤成功后执行"},@"minutes":@{@"type":@"integer",@"minimum":@1,@"maximum":@10080,@"description":@"仅 remind_add 使用"}},@"required":@[@"id",@"value"],@"additionalProperties":@NO};
    NSDictionary *params=@{@"type":@"object",@"properties":@{@"actions":@{@"type":@"array",@"items":item}},@"required":@[@"actions"],@"additionalProperties":@NO};
    NSDictionary *func=@{@"name":@"desktop",@"description":@"按顺序执行已请求的本机操作",@"parameters":params};
    NSDateFormatter *fmt=[NSDateFormatter new];fmt.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];fmt.timeZone=NSTimeZone.localTimeZone;fmt.dateFormat=@"yyyy-MM-dd HH:mm ZZZZZ";
    NSString *instructions=[NSString stringWithFormat:@"%@%@ 本地日期时间 %@。",catalog()[@"prompt"],catalog()[@"reminderPlannerHint"],[fmt stringFromDate:NSDate.date]];
    if(retry)instructions=[instructions stringByAppendingString:catalog()[@"actionRetryHint"]];
    NSDictionary *body=@{@"stream":probe?@NO:@YES,@"model":config[@"model"],@"messages":withHistory([instructions stringByAppendingString:@" 当前系统 macOS。历史消息仅供理解指代，只执行本条用户消息要求的操作。weather 的 value 填用户指定的城市名，查当前、今天和明天天气；缺少城市先询问。"],history,input),@"tools":@[@{@"type":@"function",@"function":func}]};
    return sendBody(config,body,probe,progress,done);
}
static NSURLSessionDataTask *sendBody(NSDictionary *config,NSDictionary *body,BOOL probe,void (^progress)(NSString *),AgentResponse done){
    NSURL *url=endpoint(config);if(!url){done(nil,nil,@"AI 设置中的 API 地址或模型名称无效。");return nil;}
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url];r.HTTPMethod=@"POST";
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    if([config[@"key"] length])[r setValue:[@"Bearer " stringByAppendingString:config[@"key"]] forHTTPHeaderField:@"Authorization"];
    r.HTTPBody=[NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if(!r.HTTPBody.length){done(nil,nil,@"无法编码发给模型的请求。");return nil;}
    AgentHTTP *delegate=[AgentHTTP new];delegate.done=done;delegate.progress=progress;delegate.calls=[NSMutableDictionary dictionary];delegate.reply=[NSMutableString string];delegate.eventData=[NSMutableString string];delegate.probe=probe;delegate.allowLookup=[[body[@"tools"] firstObject][@"function"][@"name"] isEqual:@"lookup_evidence"];delegate.data=[NSMutableData data];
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
    self.task=ask([self config],@"调用 desktop 查询时间，只返回 time。",nil,YES,NO,nil,^(NSArray *ids,NSString *text,NSString *error){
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
- (NSDictionary *)explicitBrowserSearch:(NSString *)input {
    NSTextCheckingResult *m=intentMatch(@"browserSearchPattern",input);if(!m||intentMatch(@"nextCommandPattern",[input substringWithRange:[m rangeAtIndex:2]]))return nil;
    return @{@"id":@"browser_search",@"value":[input substringWithRange:[m rangeAtIndex:2]],@"browser":browserID([input substringWithRange:[m rangeAtIndex:1]])?:@""};
}
- (NSDictionary *)repeatBrowser:(NSString *)input {
    NSTextCheckingResult *m=intentMatch(@"repeatBrowserPattern",input);if(!m)return nil;
    NSRange range=[m rangeAtIndex:1];NSString *name=range.location==NSNotFound?@"":[input substringWithRange:range];
    return @{@"id":@"repeat_browser_search",@"value":@"",@"browser":browserID(name)?:name};
}
- (NSInteger)recallIndex:(NSString *)input {
    NSTextCheckingResult *m=intentMatch(@"recallPattern",input);if(!m)return 0;
    NSString *direction=[input substringWithRange:[m rangeAtIndex:1]];
    NSRange range=[m rangeAtIndex:2];
    if(range.location==NSNotFound)return [direction isEqual:@"上"]||[direction isEqual:@"最后"]?-1:0;
    NSString *digits=[input substringWithRange:range];
    NSInteger n=digits.integerValue;
    if(!n){
        NSInteger group=0,place=0;
        for(NSUInteger i=0;i<digits.length;i++){
            unichar c=[digits characterAtIndex:i];
            NSInteger unit=c==u'十'?10:c==u'百'?100:c==u'千'?1000:c==u'万'?10000:0;
            if(unit==10000){n+=(group+place)*unit;group=place=0;}
            else if(unit){group+=(place?:1)*unit;place=0;}
            else{NSString *digit=[digits substringWithRange:NSMakeRange(i,1)];
                if([digit isEqual:@"两"])digit=@"二";if([digit isEqual:@"〇"])digit=@"零";
                NSRange position=[@"零一二三四五六七八九" rangeOfString:digit];if(position.location==NSNotFound)return 0;
                place=position.location;}
        }
        n+=group+place;
    }
    return [direction isEqual:@"第"]?n:-n;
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
    [self linkSourcesAndScrollToTop];
}
- (void)showArchivedAnswer:(NSString *)message {
    [self showBubble:message];
    self.webSourceLinks=[NSMutableSet set];
    NSRange heading=[message rangeOfString:@"\n来源（点击网址查看）\n" options:NSBackwardsSearch];
    if(heading.location!=NSNotFound){
        NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:catalog()[@"sourceLinePattern"] options:0 error:nil];
        NSRange tail=NSMakeRange(NSMaxRange(heading),message.length-NSMaxRange(heading));
        for(NSTextCheckingResult *m in [rx matchesInString:message options:0 range:tail]){
            NSString *url=[message substringWithRange:[m rangeAtIndex:1]];
            if(webAddress(url))[self.webSourceLinks addObject:url];
        }
    }
    [self linkSourcesAndScrollToTop];
}
- (void)linkSourcesAndScrollToTop {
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
- (void)finishAction:(NSArray *)ids index:(NSUInteger)i lines:(NSMutableArray *)lines earlier:(BOOL)earlier ok:(BOOL)ok generation:(NSUInteger)g {
    if(g!=self.submission||!self.panel)return;
    NSDictionary *step=ids[i];NSString *ident=step[@"id"];
    NSString *label=[ident isEqual:@"launch_app"]?[@"打开应用 " stringByAppendingString:step[@"value"]]:catalog()[@"actions"][ident][1];
    if([step[@"browser"] length])label=[NSString stringWithFormat:@"%@（%@）",label,step[@"browser"]];
    NSString *status=ok?@"已完成。":([ident isEqual:@"launch_app"]?@"未找到或未能启动。":@"未完成。");
    NSString *receipt=[NSString stringWithFormat:@"%@：%@",label,status];
    if(ok&&([ident isEqual:@"remind_add"]||[ident isEqual:@"todo_add"])){
        NSString *msg=lines.lastObject;
        NSRange r=[msg rangeOfString:@"^已添加(?:提醒|待办) #[1-9][0-9]*(?=：)" options:NSRegularExpressionSearch];
        if(r.location!=NSNotFound)receipt=[msg substringWithRange:r];
    }
    [self.actionReceipts addObject:receipt];
    self.lastStepOK=ok;
    [self runActions:ids index:i+1 lines:lines success:earlier&&ok generation:g];
}
- (void)reviewQuery:(NSString *)query question:(NSString *)question sources:(NSArray *)sources
               news:(BOOL)news allowLookup:(BOOL)allow generation:(NSUInteger)g completion:(void (^)(BOOL,NSString *))done {
    NSDateFormatter *today=[NSDateFormatter new];today.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];today.dateFormat=@"yyyy-MM-dd";
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"question":question,@"query":query,@"localDate":[today stringFromDate:NSDate.date],@"sources":sources} options:0 error:nil];
    NSString *prompt=[catalog()[@"webAnswerPrompt"] stringByAppendingString:allow?catalog()[@"reviewPrompt"]:@" 本次检索已结束，仅按实际证据回答，并指出仍无法确认的关键信息。"];
    NSDictionary *config=self.turnConfig;
    NSMutableDictionary *body=[@{@"model":config[@"model"],@"stream":@YES,@"messages":withHistory(prompt,[self.chatShelf contextMessages],[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding])} mutableCopy];
    if(allow)body[@"tools"]=@[catalog()[@"researchTool"]];
    [self showBubble:[NSString stringWithFormat:@"正在整理 %lu 条搜索结果…",(unsigned long)sources.count]];
    self.agentTask=sendBody(config,body,NO,^(NSString *part){if(self.panel&&self.submission==g)[self showBubble:part];},^(NSArray *actions,NSString *reply,NSString *problem){
        if(!self.panel||self.submission!=g)return;
        if(allow&&[problem containsString:@"HTTP 400"]){
            [self reviewQuery:query question:question sources:sources news:news allowLookup:NO generation:g completion:done];return;
        }
        NSDictionary *lookup=actions.firstObject;
        if(allow&&lookup[@"aspect"]){
            self.usedEvidenceLookup=YES;
            NSString *refined=query,*focus=lookup[@"focus"],*suffix=catalog()[@"researchAspects"][lookup[@"aspect"]];
            if(focus.length&&focus.length<=32&&[question containsString:focus]&&![query containsString:focus]&&
               [focus rangeOfString:@"[^\\p{L}\\p{N} ._-]" options:NSRegularExpressionSearch].location==NSNotFound)
                refined=[refined stringByAppendingFormat:@" %@",focus];
            if([refined rangeOfString:suffix options:NSCaseInsensitiveSearch].location==NSNotFound)refined=[refined stringByAppendingFormat:@" %@",suffix];
            if([refined isEqual:query]){[self reviewQuery:query question:question sources:sources news:news allowLookup:NO generation:g completion:done];return;}
            [self showBubble:[@"正在补查：" stringByAppendingString:refined]];
            [self searchWeb:refined news:news hosts:catalog()[@"excerptHosts"] generation:g completion:^(NSArray *extra,NSString *error){
                if(!self.panel||self.submission!=g)return;
                NSMutableArray *merged=[sources mutableCopy];
                for(NSDictionary *item in extra){
                    NSUInteger index=[merged indexOfObjectPassingTest:^BOOL(NSDictionary *known,NSUInteger i,BOOL *stop){return [known[@"url"] isEqual:item[@"url"]];}];
                    NSMutableDictionary *row;
                    if(index==NSNotFound){
                        if(merged.count>=8)continue;
                        row=[item mutableCopy];row[@"id"]=@(merged.count+1);[merged addObject:row];
                    }else{
                        row=[merged[index] mutableCopy];merged[index]=row;
                        for(NSString *key in @[@"excerpt",@"snippet"])if([item[key] length]&&![item[key] isEqual:row[key]])
                            row[key]=[row[key] length]?[row[key] stringByAppendingFormat:@"\n%@",item[key]]:item[key];
                    }
                }
                [self reviewQuery:query question:question sources:merged news:news allowLookup:NO generation:g completion:done];
            }];return;
        }
        BOOL ok=!actions&&!problem&&validSearchSummary(reply,sources.count);
        NSMutableArray *sections=[NSMutableArray arrayWithObject:ok?reply:@"现有资料未能整理为完整答案，以下是相关摘录。"];
        if(!ok)for(NSDictionary *row in [sources subarrayWithRange:NSMakeRange(0,MIN(3,sources.count))])
            [sections addObject:[NSString stringWithFormat:@"[%@] %@",row[@"id"],searchEvidence(row,query)]];
        [sections addObject:@"\n来源（点击网址查看）"];
        for(NSDictionary *row in sources){
            [self.webSourceLinks addObject:row[@"url"]];
            NSString *date=[row[@"published"] length]?[@" · " stringByAppendingString:row[@"published"]]:@"";
            [sections addObject:[NSString stringWithFormat:@"[%@] %@%@\n%@",row[@"id"],row[@"title"],date,row[@"url"]]];
        }
        done(ok,[sections componentsJoinedByString:@"\n"]);
    });
}
- (void)runActions:(NSArray *)ids index:(NSUInteger)i lines:(NSMutableArray *)lines success:(BOOL)success generation:(NSUInteger)g {
    if(g!=self.submission||!self.panel)return;
    if(i==ids.count){[self agentFinished:success text:[lines componentsJoinedByString:@"\n"]];return;}
    NSString *ident=ids[i][@"id"],*value=ids[i][@"value"],*local=catalog()[@"actions"][ident][1];
    if(!success&&([ids[i][@"after_success"] boolValue]||intentMatch(@"conditionPattern",self.pendingQuestion?:@""))){
        NSString *skip=[NSString stringWithFormat:@"跳过「%@」，前面的步骤没有成功。",local];
        self.lastStepOK=NO;[lines addObject:skip];[self.actionReceipts addObject:skip];[self runActions:ids index:i+1 lines:lines success:NO generation:g];return;
    }
    if([ident isEqual:@"repeat_browser_search"]){
        NSDictionary *step=[self.chatShelf lastSearch:ids[i][@"browser"]];
        if(!step){[lines addObject:@"这段聊天最近没有浏览器搜索。你想搜什么？"];[self finishAction:ids index:i lines:lines earlier:success ok:NO generation:g];return;}
        NSMutableArray *updated=[ids mutableCopy];updated[i]=step;[self runActions:updated index:i lines:lines success:success generation:g];return;
    }
    if([ident isEqual:@"copy_result"]||[ident isEqual:@"save_result"]){
        BOOL archive=[value isEqual:@"last_reply"];
        NSString *source=archive?[self.chatShelf lastReply]:(self.lastStepOK?lines.lastObject:nil);
        if(!source.length){
            [lines addObject:archive?@"这段聊天还没有上一条回复。":@"上一步没有成功，未写入结果。"];
            [self finishAction:ids index:i lines:lines earlier:success ok:NO generation:g];return;
        }
        NSMutableArray *updated=[ids mutableCopy];
        updated[i]=@{@"id":[ident isEqual:@"copy_result"]?@"clipboard_copy":@"save_note",@"value":source};
        [self runActions:updated index:i lines:lines success:success generation:g];return;
    }
    if([ident isEqual:@"browser_search"])self.recentSearch=ids[i];
    if([ident isEqual:@"recall_message"]||[ident isEqual:@"recall_reply"]){[lines addObject:[self.chatShelf recallTurn:value.integerValue reply:[ident isEqual:@"recall_reply"]]];[self finishAction:ids index:i lines:lines earlier:success ok:YES generation:g];return;}
    if([ident isEqual:@"search_web"]||[ident isEqual:@"search_news"]){
        BOOL news=[ident isEqual:@"search_news"];
        NSString *question=self.pendingQuestion?:self.input.stringValue;
        [self showBubble:@"正在查找网页…"];
        [self searchWeb:value news:news hosts:catalog()[@"excerptHosts"] generation:g completion:^(NSArray *sources,NSString *error){
            if(!self.panel||self.submission!=g)return;
            if(!sources.count){
                [lines addObject:error?:@"没有找到可用的搜索资料，可以换个关键词再试。"];
                [self finishAction:ids index:i lines:lines earlier:success ok:NO generation:g];return;
            }
            [self reviewQuery:value question:question sources:sources news:news allowLookup:!self.usedEvidenceLookup generation:g completion:^(BOOL ok,NSString *answer){
                [lines addObject:answer];[self finishAction:ids index:i lines:lines earlier:success ok:ok generation:g];
            }];
        }];return;
    }
    if([ident isEqual:@"weather"]){
        [self cityWeather:value generation:g completion:^(BOOL ok,NSString *msg){
            [lines addObject:msg];[self finishAction:ids index:i lines:lines earlier:success ok:ok generation:g];
        }];return;
    }
    if([ident hasPrefix:@"todo_"]||[ident hasPrefix:@"remind_"]||[ident hasPrefix:@"clipboard_"]||
       [ident isEqual:@"system_info"]||[ident isEqual:@"disk"]||[ident hasSuffix:@"_folder"]){
        BOOL ok=YES;NSString *msg=[self utility:ids[i] success:&ok];[lines addObject:msg];
        [self finishAction:ids index:i lines:lines earlier:success ok:ok generation:g];return;
    }
    if([ident isEqual:@"launch_app"]){
        NSString *path=[NSWorkspace.sharedWorkspace fullPathForApplication:value];
        if(![path.pathExtension.lowercaseString isEqual:@"app"]){[lines addObject:[@"未找到应用：" stringByAppendingString:value]];[self finishAction:ids index:i lines:lines earlier:success ok:NO generation:g];return;}
        [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:path] configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:^(NSRunningApplication *app,NSError *error){
            dispatch_async(dispatch_get_main_queue(),^{BOOL ok=app!=nil&&!error;[lines addObject:[(ok?@"已打开：":@"未能打开：") stringByAppendingString:value]];[self finishAction:ids index:i lines:lines earlier:success ok:ok generation:g];});
        }];return;
    }
    if([ident isEqual:@"save_note"]||[ident isEqual:@"recent_notes"]){
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            NSString *msg=[self noteResult:ident value:value];
            dispatch_async(dispatch_get_main_queue(),^{
                [lines addObject:msg?:@"未能读写便签。"];[self finishAction:ids index:i lines:lines earlier:success ok:msg!=nil generation:g];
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
        NSString *browser=ids[i][@"browser"];
        if(browser.length){
            NSDictionary *bundles=@{@"Safari":@"com.apple.Safari",@"Chrome":@"com.google.Chrome",@"Edge":@"com.microsoft.edgemac",@"Firefox":@"org.mozilla.firefox",@"Brave":@"com.brave.Browser"};
            NSURL *app=[NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundles[browser]];
            if(!app||!url){[lines addObject:[NSString stringWithFormat:@"无法用 %@ 打开此链接，请检查浏览器是否已安装。",browser]];[self finishAction:ids index:i lines:lines earlier:success ok:NO generation:g];return;}
            [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:app configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:^(NSRunningApplication *application,NSError *error){
                dispatch_async(dispatch_get_main_queue(),^{
                    if(!self.panel||self.submission!=g)return;
                    BOOL ok=application!=nil&&!error;
                    [lines addObject:ok?[NSString stringWithFormat:search?@"已在 %@ 搜索「%@」。":@"已在 %@ 打开 %@。",browser,search?value:url.host]:[NSString stringWithFormat:@"无法用 %@ 打开此链接。",browser]];
                    [self finishAction:ids index:i lines:lines earlier:success ok:ok generation:g];
                });
            }];return;
        }
        BOOL opened=url&&[NSWorkspace.sharedWorkspace openURL:url];
        NSString *msg=search?[NSString stringWithFormat:@"已在浏览器搜索「%@」。",value]:[NSString stringWithFormat:@"已在浏览器打开 %@。",url.host];
        [lines addObject:opened?msg:@"无法打开默认浏览器。"];[self finishAction:ids index:i lines:lines earlier:success ok:opened generation:g];return;
    }
    if([ident isEqual:@"power"]){
        self.agentBusy=NO;self.input.editable=YES;[self confirmShutdown:g];return;
    }
    if([ident isEqual:@"unsupported"]){[lines addObject:@"这项操作我还做不到。"];[self finishAction:ids index:i lines:lines earlier:success ok:NO generation:g];return;}
    [self performLocal:local generation:g completion:^(BOOL ok,NSString *msg){
        [lines addObject:msg?:[NSString stringWithFormat:@"未能执行「%@」。",local]];[self finishAction:ids index:i lines:lines earlier:success ok:ok generation:g];
    }];
}
static NSInteger clockNumber(NSString *value){
    NSNumber *number=catalog()[@"reminderNumbers"][value];
    if(number)return number.integerValue;
    return [value rangeOfString:@"^[0-9]{1,2}$" options:NSRegularExpressionSearch].location==NSNotFound?-1:value.integerValue;
}
static NSTextCheckingResult *localIntent(NSString *name,NSString *input){
    NSString *pattern=catalog()[@"localIntents"][name];
    NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    return [rx firstMatchInString:input options:0 range:NSMakeRange(0,input.length)];
}
- (NSDictionary *)localOrganizer:(NSString *)input issue:(NSString **)issue {
    if(localIntent(@"recurring",input)){*issue=@"目前支持一次性提醒。要先设一次的话，请告诉我具体哪天、几点和事项。";return nil;}
    __block NSTextCheckingResult *m=localIntent(@"list",input);
    NSString *(^part)(NSUInteger)=^NSString *(NSUInteger i){
        NSRange r=[m rangeAtIndex:i];return r.location==NSNotFound?@"":[input substringWithRange:r];
    };
    if(m)return @{@"id":[part(1) isEqual:@"提醒"]?@"remind_list":@"todo_list",@"value":@""};
    m=localIntent(@"finish",input);
    if(m)return @{@"id":[part(1) isEqual:@"完成待办"]?@"todo_done":@"remind_cancel",@"value":part(2)};
    if(localIntent(@"undo",input)){
        NSString *receipt=[self.chatShelf lastReceipt]?:@"";
        if([receipt rangeOfString:@"^已添加提醒 #[1-9][0-9]*$" options:NSRegularExpressionSearch].location!=NSNotFound)
            return @{@"id":@"remind_cancel",@"value":[receipt componentsSeparatedByString:@"#"].lastObject};
        *issue=@"你要取消哪条提醒？可以先查看提醒列表，再输入“取消提醒 #编号”。";return nil;
    }
    if(intentMatch(@"nextCommandPattern",input))return nil;
    m=localIntent(@"add",input);
    if(m){NSString *task=[part(1) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(task.length&&task.length<=2048)return @{@"id":@"todo_add",@"value":task};}
    m=localIntent(@"relative",input);
    if(!m||(!part(1).length&&!part(4).length))return nil;
    NSString *unit=part(3),*n=part(2),*task=[part(5) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while([task hasSuffix:@"。"]||[task hasSuffix:@"！"]||[task hasSuffix:@"!"])task=[task substringToIndex:task.length-1];
    NSInteger delay=[n isEqual:@"半"]?([unit isEqual:@"小时"]?30:[unit isEqual:@"天"]?720:0):
        ([n rangeOfString:@"^[0-9]+$" options:NSRegularExpressionSearch].location==0?n.integerValue:clockNumber(n))*([unit isEqual:@"天"]?1440:[unit isEqual:@"小时"]?60:1);
    if(delay<1||delay>10080||!task.length||task.length>2048){*issue=@"请给出 1 分钟到 7 天内的提醒时间，并写明要提醒的事。";return nil;}
    return @{@"id":@"remind_add",@"value":task,@"minutes":@(delay)};
}
- (NSDictionary *)clockReminder:(NSString *)input now:(NSDate *)now issue:(NSString **)issue {
    NSTextCheckingResult *m=intentMatch(@"reminderClockPattern",input);
    if(!m||([m rangeAtIndex:1].location==NSNotFound&&[m rangeAtIndex:8].location==NSNotFound)||intentMatch(@"nextCommandPattern",input))return nil;
    NSString *(^part)(NSUInteger)=^NSString *(NSUInteger i){
        NSRange r=[m rangeAtIndex:i];return r.location==NSNotFound?@"":[input substringWithRange:r];
    };
    NSString *day=part(2),*period=part(3),*fraction=part(7),*minutes=part(5).length?part(5):part(6);
    NSInteger hour=clockNumber(part(4)),minute=minutes.length?clockNumber(minutes):[fraction isEqual:@"半"]?30:[fraction isEqual:@"一刻"]?15:[fraction isEqual:@"三刻"]?45:0;
    if(hour<0||hour>23||minute<0||minute>59||(period.length&&hour>12)){
        *issue=@"这个时间我没认准。请用类似“明天 10:30 提醒我下载文件”的写法。";return nil;
    }
    if(hour<12&&([period isEqual:@"下午"]||[period isEqual:@"傍晚"]||[period hasPrefix:@"晚"]||([period isEqual:@"中午"]&&hour<=6)))hour+=12;
    else if(hour==12&&[period isEqual:@"凌晨"])hour=0;
    NSCalendar *cal=[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];cal.timeZone=NSTimeZone.localTimeZone;
    NSInteger offset=[day hasPrefix:@"明"]?1:[day hasPrefix:@"后"]?2:0;
    BOOL midnight=hour==12&&[period hasPrefix:@"晚"];
    if(midnight){hour=0;offset++;}
    if(!midnight&&!day.length&&(hour<[cal component:NSCalendarUnitHour fromDate:now]||
       (hour==[cal component:NSCalendarUnitHour fromDate:now]&&minute<=[cal component:NSCalendarUnitMinute fromDate:now])))offset=1;
    NSDate *date=[cal dateByAddingUnit:NSCalendarUnitDay value:offset toDate:[cal startOfDayForDate:now] options:0];
    NSDateComponents *clock=[NSDateComponents new];clock.hour=hour;clock.minute=minute;clock.second=0;
    NSDate *start=[date dateByAddingTimeInterval:-1];
    NSDate *due=[cal nextDateAfterDate:start matchingComponents:clock options:NSCalendarMatchStrictly|NSCalendarMatchFirst];
    NSDate *last=[cal nextDateAfterDate:start matchingComponents:clock options:NSCalendarMatchStrictly|NSCalendarMatchLast];
    if(!due||![cal isDate:due inSameDayAsDate:date]||![due isEqualToDate:last]||[due compare:now]!=NSOrderedDescending){
        *issue=@"这个本地时间已经过去或遇到了夏令时切换，请换一个明确的未来时间。";return nil;
    }
    NSString *task=[part(9) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while([task hasSuffix:@"。"]||[task hasSuffix:@"！"]||[task hasSuffix:@"!"])task=[task substringToIndex:task.length-1];
    if(!task.length||task.length>2048){*issue=@"请把提醒的时间和事项写在一起，例如“明早十点提醒我下载毕设计划书”。";return nil;}
    return @{@"id":@"remind_add",@"value":task,@"due":@(due.timeIntervalSince1970)};
}
- (NSString *)targetQuestion:(NSString *)text {
    if(!intentMatch(@"clarifyTargetPattern",text))return nil;
    NSString *previous=[self.chatShelf lastReply];
    return !previous.length||intentMatch(@"multipleTargetsPattern",previous)?catalog()[@"clarifyTargetText"]:nil;
}
- (void)askAgent:(NSString *)text generation:(NSUInteger)g {
    OSStatus status;NSDictionary *config=readConfig(&status);
    if(!config){[self agentFinished:NO text:@"无法读取 AI 配置，请打开 AI 设置。"];return;}
    self.usedEvidenceLookup=NO;self.turnConfig=config;self.webSourceLinks=[NSMutableSet set];self.agentBusy=YES;self.input.editable=NO;[self pose:@"think"];
    [self startThinkingBubble];
    // Explicit standalone search requests already specify which tool to use.
    NSTextCheckingResult *match=localIntent(@"search",text);
    if(match){
        NSString *query=[[text substringWithRange:[match rangeAtIndex:1]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL needsContext=localIntent(@"reference",query)!=nil;
        if(query.length&&query.length<=2048&&!needsContext&&!intentMatch(@"nextCommandPattern",query)){
            NSString *ident=[query rangeOfString:@"新闻|今日要闻|最新报道" options:NSRegularExpressionSearch].location==NSNotFound?@"search_web":@"search_news";
            self.rememberAnswer=YES;[self runActions:@[@{@"id":ident,@"value":query}] index:0 lines:[NSMutableArray array] success:YES generation:g];return;
        }
    }
    [self plan:text config:config generation:g retry:NO];
}
- (void)plan:(NSString *)text config:(NSDictionary *)config generation:(NSUInteger)g retry:(BOOL)retry {
    BOOL command=localIntent(@"command",text)!=nil&&!localIntent(@"explanation",text);
    self.agentTask=ask(config,text,[self.chatShelf contextMessages],NO,retry,^(NSString *part){
        if(!command&&self.panel&&self.agentBusy&&self.submission==g)[self showBubble:part];
    },^(NSArray *ids,NSString *reply,NSString *error){
        if(!self.panel||self.submission!=g)return;
        self.agentTask=nil;
        if(command&&!ids&&!error&&localIntent(@"claimed",reply)){
            if(!retry){[self plan:text config:config generation:g retry:YES];return;}
            [self agentFinished:NO text:@"模型没有提交可执行的操作，这次没有执行。"];return;
        }
        self.rememberAnswer=!error;
        for(NSDictionary *action in ids)if(![@[@"search_web",@"search_news"] containsObject:action[@"id"]])self.rememberAnswer=NO;
        if(ids)[self runActions:ids index:0 lines:[NSMutableArray array] success:YES generation:g];
        else [self agentFinished:!error text:error?:reply];
    });
}
@end
