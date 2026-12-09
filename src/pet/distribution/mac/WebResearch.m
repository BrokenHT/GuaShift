#import "Pet.h"

typedef void (^WebData)(NSString *);
@interface WebFetch : NSObject <NSURLSessionDataDelegate>
@property(strong) NSMutableData *bytes;
@property(copy) WebData complete;
@property BOOL page,full;
@end
@implementation WebFetch
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {completion(nil);}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    NSUInteger room=262144-self.bytes.length;
    [self.bytes appendBytes:data.bytes length:MIN(room,data.length)];
    if(self.bytes.length==262144){self.full=YES;[task cancel];}
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSInteger status=((NSHTTPURLResponse *)task.response).statusCode;
    NSString *text=nil;
    if((!error||(self.full&&self.page))&&status>=200&&status<300&&(!self.page||[task.response.MIMEType.lowercaseString isEqual:@"text/html"])){
        // A byte limit may split the last UTF-8 character of an HTML excerpt.
        for(NSUInteger trim=0;trim<=3&&trim<self.bytes.length&&!text;trim++){
            text=[[NSString alloc]initWithBytes:self.bytes.bytes length:self.bytes.length-trim encoding:NSUTF8StringEncoding];
        }
    }
    self.complete(text);[session finishTasksAndInvalidate];
}
@end

static NSURLSessionDataTask *fetch(NSURL *url,BOOL page,WebData done){
    WebFetch *reader=[WebFetch new];reader.page=page;reader.bytes=[NSMutableData data];reader.complete=done;
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;config.HTTPShouldSetCookies=NO;config.URLCache=nil;
    config.timeoutIntervalForRequest=page?4.5:12;config.timeoutIntervalForResource=page?4.5:12;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:config delegate:reader delegateQueue:NSOperationQueue.mainQueue];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url];[request setValue:@"GuaShift/1.1" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *task=[session dataTaskWithRequest:request];[task resume];return task;
}
static NSString *plain(NSString *s,NSUInteger limit){
    if(!s.length)return @"";
    s=[s stringByReplacingOccurrencesOfString:@"<[^>]{1,1024}>" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
    NSDictionary *entities=@{@"&nbsp;":@" ",@"&amp;":@"&",@"&quot;":@"\"",@"&#39;":@"'",@"&lt;":@"<",@"&gt;":@">"};
    for(NSString *key in entities)s=[s stringByReplacingOccurrencesOfString:key withString:entities[key]];
    s=[s stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
    s=[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return s.length<=limit?s:[s substringToIndex:limit];
}
static NSArray *parseFeed(NSString *xml,BOOL news){
    if(!xml.length||[xml rangeOfString:@"<!DOCTYPE" options:NSCaseInsensitiveSearch].location!=NSNotFound)return nil;
    NSXMLDocument *doc=[[NSXMLDocument alloc]initWithXMLString:xml options:NSXMLNodeLoadExternalEntitiesNever error:nil];
    if(![doc.rootElement.name isEqual:@"rss"])return nil;
    NSMutableArray *sources=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    NSDateFormatter *reader=[NSDateFormatter new],*display=[NSDateFormatter new];
    reader.locale=display.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    reader.dateFormat=@"EEE, dd MMM yyyy HH:mm:ss zzz";display.dateFormat=@"yyyy-MM-dd";
    for(NSXMLElement *item in [doc nodesForXPath:@"/rss/channel/item" error:nil]){
        NSString *title=plain([item elementsForName:@"title"].firstObject.stringValue,180);
        NSString *snippet=plain([item elementsForName:@"description"].firstObject.stringValue,900);
        NSString *link=[[item elementsForName:@"link"].firstObject.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(!link.length||link.length>2048)continue;
        NSURLComponents *u=[NSURLComponents componentsWithString:link];
        if(news&&[u.host.lowercaseString isEqual:@"www.bing.com"]&&[u.path isEqual:@"/news/apiclick.aspx"]){
            NSString *article=nil;
            for(NSURLQueryItem *field in u.queryItems)if([field.name isEqual:@"url"]){article=field.value;break;}
            if(!article.length||article.length>2048)continue;
            link=article;u=[NSURLComponents componentsWithString:link];
        }
        if(!title.length||!snippet.length||!u.host.length||u.user||u.password||![@[@"https",@"http"] containsObject:u.scheme.lowercaseString?:@""]||[seen containsObject:link])continue;
        NSString *rawDate=[item elementsForName:@"pubDate"].firstObject.stringValue;
        NSDate *date=news&&rawDate?[reader dateFromString:rawDate]:nil;
        [seen addObject:link];[sources addObject:[@{@"id":@(sources.count+1),@"title":title,@"snippet":snippet,@"url":link,@"published":date?[display stringFromDate:date]:@""} mutableCopy]];
        if(sources.count==5)break;
    }
    return sources;
}
static NSString *excerpt(NSString *html){
    if(!html.length)return @"";
    html=[html stringByReplacingOccurrencesOfString:@"(?is)<(script|style|nav|header|footer)\\b[^>]*>.*?</\\1\\s*>" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,html.length)];
    NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:@"(?is)<p\\b[^>]*>(.*?)</p\\s*>" options:0 error:nil];
    NSMutableArray *para=[NSMutableArray array];
    [rx enumerateMatchesInString:html options:0 range:NSMakeRange(0,html.length) usingBlock:^(NSTextCheckingResult *match,NSMatchingFlags flags,BOOL *stop){
        if(!match)return;NSString *s=plain([html substringWithRange:[match rangeAtIndex:1]],720);
        if(s.length>=35&&![para containsObject:s])[para addObject:s];if(para.count>=4)*stop=YES;
    }];
    return plain([para componentsJoinedByString:@" "],1500);
}
@implementation Pet (WebResearch)
- (void)readPages:(NSArray *)pages index:(NSUInteger)i generation:(NSUInteger)g finished:(void (^)(void))done {
    if(!self.panel||g!=self.submission)return;
    if(i==pages.count){done();return;}
    NSMutableDictionary *source=pages[i];
    self.agentTask=fetch([NSURL URLWithString:source[@"url"]],YES,^(NSString *html){
        if(!self.panel||g!=self.submission)return;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            NSString *passage=excerpt(html);
            dispatch_async(dispatch_get_main_queue(),^{
                if(!self.panel||g!=self.submission)return;
                source[@"excerpt"]=passage;[self readPages:pages index:i+1 generation:g finished:done];
            });
        });
    });
}
- (void)searchWeb:(NSString *)query news:(BOOL)news hosts:(NSArray *)hosts generation:(NSUInteger)g completion:(void (^)(NSArray *,NSString *))done {
    NSURLComponents *u=[NSURLComponents componentsWithString:news?@"https://www.bing.com/news/search":@"https://www.bing.com/search"];
    u.queryItems=@[[NSURLQueryItem queryItemWithName:@"format" value:@"rss"],[NSURLQueryItem queryItemWithName:@"q" value:query]];
    u.percentEncodedQuery=[u.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    self.agentTask=fetch(u.URL,NO,^(NSString *xml){
        if(!self.panel||g!=self.submission)return;
        NSArray *sources=parseFeed(xml,news);
        if(news&&!sources.count){[self searchWeb:query news:NO hosts:hosts generation:g completion:done];return;}
        if(!sources){done(nil,@"暂时无法获取网页搜索资料，请稍后再试。");return;}
        NSMutableArray *pages=[NSMutableArray array];
        for(NSDictionary *source in sources){
            NSURL *link=[NSURL URLWithString:source[@"url"]];
            if([link.scheme.lowercaseString isEqual:@"https"]&&(!link.port||link.port.integerValue==443)&&[hosts containsObject:link.host.lowercaseString])[pages addObject:source];
            if(pages.count==2)break;
        }
        [self readPages:pages index:0 generation:g finished:^{done(sources,nil);}];
    });
}
@end
