#import "Pet.h"

typedef void (^WebData)(NSString *text,NSString *problem);
@interface WebFetch : NSObject <NSURLSessionDataDelegate>
@property(strong) NSMutableData *bytes;
@property(copy) WebData complete;
@property BOOL page,full;
@property NSUInteger redirects;
@end
static NSString *decodeWeb(NSData *data,NSString *declared,BOOL page){
    NSString *charset=declared;
    if(page&&!charset.length&&data.length){
        NSString *head=[[NSString alloc]initWithBytes:data.bytes length:MIN(data.length,4096) encoding:NSISOLatin1StringEncoding];
        NSRegularExpression *meta=[NSRegularExpression regularExpressionWithPattern:@"<meta\\b[^>]*?charset\\s*=\\s*['\"]?([a-zA-Z0-9_-]+)" options:NSRegularExpressionCaseInsensitive error:nil];
        NSTextCheckingResult *m=[meta firstMatchInString:head options:0 range:NSMakeRange(0,head.length)];
        if(m)charset=[head substringWithRange:[m rangeAtIndex:1]];
    }
    NSStringEncoding encoding=NSUTF8StringEncoding;
    if(charset.length){
        CFStringEncoding cf=CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)charset);
        if(cf!=kCFStringEncodingInvalidId)encoding=CFStringConvertEncodingToNSStringEncoding(cf);
    }
    for(NSUInteger trim=0;trim<=3&&trim<data.length;trim++){
        NSString *s=[[NSString alloc]initWithBytes:data.bytes length:data.length-trim encoding:encoding];
        if(s)return s;
    }
    return nil;
}
@implementation WebFetch
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    NSURL *u=request.URL;
    BOOL allowed=!self.page&&self.redirects<2&&[u.scheme.lowercaseString isEqual:@"https"]&&!u.user&&!u.password&&(!u.port||u.port.integerValue==443)
        &&[@[@"www.bing.com",@"cn.bing.com"] containsObject:u.host.lowercaseString?:@""]&&[@[@"/search",@"/news/search"] containsObject:u.path?:@""];
    if(allowed)self.redirects++;
    completion(allowed?request:nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    NSUInteger room=262144-self.bytes.length;
    [self.bytes appendBytes:data.bytes length:MIN(room,data.length)];
    if(self.bytes.length==262144){self.full=YES;[task cancel];}
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSInteger status=((NSHTTPURLResponse *)task.response).statusCode;
    NSString *text=nil;
    if((!error||(self.full&&self.page))&&status>=200&&status<300&&(!self.page||[task.response.MIMEType.lowercaseString isEqual:@"text/html"])){
        text=decodeWeb(self.bytes,task.response.textEncodingName,self.page);
    }
    NSString *problem=nil;
    if(!text){
        if(self.full)problem=@"返回内容超过大小限制";
        else if(status>=300)problem=[NSString stringWithFormat:@"搜索入口返回 HTTP %ld",(long)status];
        else if(error.code==NSURLErrorTimedOut)problem=@"连接搜索入口超时";
        else if(error)problem=@"无法连接搜索入口";
        else problem=@"无法解码搜索资料";
    }
    self.complete(text,problem);[session finishTasksAndInvalidate];
}
@end

static NSURLSessionDataTask *fetch(NSURL *url,BOOL page,WebData done){
    WebFetch *reader=[WebFetch new];reader.page=page;reader.bytes=[NSMutableData data];reader.complete=done;
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;config.HTTPShouldSetCookies=NO;config.URLCache=nil;
    config.timeoutIntervalForRequest=page?4.5:6;config.timeoutIntervalForResource=page?4.5:6;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:config delegate:reader delegateQueue:NSOperationQueue.mainQueue];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url];[request setValue:@"GuaShift/1.1" forHTTPHeaderField:@"User-Agent"];
    if(!page)[request setValue:@"application/rss+xml, application/xml, text/xml" forHTTPHeaderField:@"Accept"];
    NSURLSessionDataTask *task=[session dataTaskWithRequest:request];[task resume];return task;
}
static NSString *plain(NSString *s,NSUInteger limit){
    if(!s.length)return @"";
    s=[s stringByReplacingOccurrencesOfString:@"<[^>]{1,1024}>" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
    NSDictionary *entities=@{@"&nbsp;":@" ",@"&amp;":@"&",@"&quot;":@"\"",@"&#39;":@"'",@"&lt;":@"<",@"&gt;":@">"};
    for(NSString *key in entities)s=[s stringByReplacingOccurrencesOfString:key withString:entities[key]];
    s=[s stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
    s=[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(s.length<=limit)return s;
    if(limit&&CFStringIsSurrogateHighCharacter([s characterAtIndex:limit-1]))limit--;
    return [s substringToIndex:limit];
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
        if(news&&[@[@"www.bing.com",@"cn.bing.com"] containsObject:u.host.lowercaseString?:@""]&&[u.path isEqual:@"/news/apiclick.aspx"]){
            NSString *article=nil;
            for(NSURLQueryItem *field in u.queryItems)if([field.name isEqual:@"url"]){article=field.value;break;}
            if(!article.length||article.length>2048)continue;
            link=article;u=[NSURLComponents componentsWithString:link];
        }
        if(!title.length||!snippet.length||!u.host.length||u.user||u.password||![@[@"https",@"http"] containsObject:u.scheme.lowercaseString?:@""]||[seen containsObject:link])continue;
        NSString *rawDate=[item elementsForName:@"pubDate"].firstObject.stringValue;
        NSDate *date=news&&rawDate?[reader dateFromString:rawDate]:nil;
        [seen addObject:link];[sources addObject:[@{@"id":@(sources.count+1),@"title":title,@"snippet":snippet,@"url":link,@"published":date?[display stringFromDate:date]:@""} mutableCopy]];
        if(sources.count==15)break;
    }
    return sources;
}
static NSRegularExpression *pattern(NSString *s){
    return [NSRegularExpression regularExpressionWithPattern:s options:NSRegularExpressionCaseInsensitive|NSRegularExpressionDotMatchesLineSeparators error:nil];
}
static NSArray *searchTerms(NSString *query){
    NSMutableOrderedSet *terms=[NSMutableOrderedSet orderedSet];NSString *s=query.lowercaseString;
    for(NSTextCheckingResult *m in [pattern(@"[a-z0-9]+|[\\u3400-\\u9fff]+") matchesInString:s options:0 range:NSMakeRange(0,s.length)]){
        NSString *w=[s substringWithRange:m.range];
        if([w characterAtIndex:0]>=0x3400&&w.length>2){
            for(NSUInteger i=1;i<w.length&&terms.count<48;i++)[terms addObject:[w substringWithRange:NSMakeRange(i-1,2)]];
        }else [terms addObject:w];
        if(terms.count>=48)break;
    }
    return terms.array;
}
static BOOL hasDigit(NSString *s){return [s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location!=NSNotFound;}
static NSInteger matchScore(NSString *s,NSArray *terms){
    NSInteger n=0;for(NSString *w in terms)if([s rangeOfString:w options:NSCaseInsensitiveSearch].location!=NSNotFound)n+=hasDigit(w)?4:1;
    return n;
}
static NSInteger facts(NSString *s){
    if(!s.length)return 0;
    static NSRegularExpression *rx;static dispatch_once_t once;
    dispatch_once(&once,^{rx=pattern(@"\\d+(?:\\.\\d+)?\\s*(?:万元?|元|公里|千瓦|马力|毫米|公斤|英寸|小时|分钟|像素|km\\b|kwh?\\b|gb\\b|tb\\b|mah\\b|hz\\b|mm\\b|%|％)|(?:指导价|售价|续航|功率|容量|内存|尺寸|重量|电池|CLTC)[^。！？]{0,28}?\\d");});
    return MIN(3,[rx numberOfMatchesInString:s options:0 range:NSMakeRange(0,s.length)]);
}
static void sortByScore(NSMutableArray *rows){
    [rows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [b[@"score"] compare:a[@"score"]];}];
}
static NSArray *ranked(NSArray *sources,NSArray *terms,NSUInteger limit){
    NSMutableArray *models=[NSMutableArray array],*rows=[NSMutableArray array];BOOL numeric=NO;
    for(NSString *t in terms)if(hasDigit(t)){numeric=YES;if([t rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location!=NSNotFound)[models addObject:t];}
    for(NSDictionary *s in sources){
        NSString *title=s[@"title"],*snippet=s[@"snippet"];NSInteger score=2*matchScore(title,terms)+matchScore(snippet,terms);
        if(!score||(models.count&&!matchScore(title,models)&&!matchScore(snippet,models)))continue;
        if(numeric)score+=4*(facts(snippet)+facts(s[@"excerpt"]));
        [rows addObject:@{@"score":@(score),@"source":s}];
    }
    sortByScore(rows);
    NSMutableSet *urls=[NSMutableSet set],*titles=[NSMutableSet set],*hosts=[NSMutableSet set];NSMutableArray *out=[NSMutableArray array];
    for(int pass=0;pass<2;pass++)for(NSDictionary *row in rows){
        NSDictionary *s=row[@"source"];NSString *url=s[@"url"],*title=s[@"title"],*host=[NSURL URLWithString:url].host.lowercaseString;
        if(!host.length||[urls containsObject:url]||[titles containsObject:title]||(!pass&&[hosts containsObject:host]))continue;
        [urls addObject:url];[titles addObject:title];[hosts addObject:host];
        NSMutableDictionary *item=[s mutableCopy];item[@"id"]=@(out.count+1);[out addObject:item];if(out.count==limit)return out;
    }
    return out;
}
static NSArray *parseLite(NSString *html){
    if(!html.length)return @[];
    NSArray *anchors=[pattern(@"<a\\b(?=[^>]*\\bclass\\s*=\\s*['\"]result-link['\"])[^>]*\\bhref\\s*=\\s*['\"]([^'\"]+)['\"][^>]*>(.*?)</a>") matchesInString:html options:0 range:NSMakeRange(0,html.length)];
    NSRegularExpression *rx=pattern(@"<td\\b[^>]*\\bclass\\s*=\\s*['\"]result-snippet['\"][^>]*>(.*?)</td>");
    NSMutableArray *out=[NSMutableArray array];
    for(NSUInteger i=0;i<MIN(anchors.count,15);i++){
        NSTextCheckingResult *a=anchors[i];NSUInteger start=NSMaxRange(a.range),end=i+1<anchors.count?[anchors[i+1] range].location:html.length;
        NSTextCheckingResult *m=[rx firstMatchInString:html options:0 range:NSMakeRange(start,MIN(8192,end-start))];if(!m)continue;
        NSString *raw=[[html substringWithRange:[a rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
        NSURL *link=[NSURL URLWithString:raw relativeToURL:[NSURL URLWithString:@"https://lite.duckduckgo.com/"]].absoluteURL;
        if([@[@"duckduckgo.com",@"lite.duckduckgo.com"] containsObject:link.host.lowercaseString?:@""]){
            NSArray *items=[NSURLComponents componentsWithURL:link resolvingAgainstBaseURL:NO].queryItems;link=nil;
            for(NSURLQueryItem *item in items)if([item.name isEqual:@"uddg"]){link=[NSURL URLWithString:item.value];break;}
        }
        if(!link.host.length||link.user||link.password||link.absoluteString.length>2048||![@[@"https",@"http"] containsObject:link.scheme.lowercaseString?:@""])continue;
        NSString *title=plain([html substringWithRange:[a rangeAtIndex:2]],180),*snippet=plain([html substringWithRange:[m rangeAtIndex:1]],900);
        if(title.length&&snippet.length)[out addObject:@{@"title":title,@"snippet":snippet,@"url":link.absoluteString,@"published":@""}];
    }
    return out;
}
static NSString *excerpt(NSString *html,NSArray *terms){
    if(!html.length)return @"";
    html=[pattern(@"<(script|style|nav|header|footer)\\b[^>]*>.*?(?:</\\1\\s*>|\\z)") stringByReplacingMatchesInString:html options:0 range:NSMakeRange(0,html.length) withTemplate:@" "];
    BOOL numeric=NO;for(NSString *t in terms)if(hasDigit(t)){numeric=YES;break;}
    NSMutableArray *rows=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    for(NSRegularExpression *rx in @[pattern(@"<meta\\b(?=[^>]*\\b(?:name|property)\\s*=\\s*['\"](?:description|og:description)['\"])[^>]*\\bcontent\\s*=\\s*['\"]([^'\"]{12,800})['\"]"),pattern(@"<(p|tr|li)\\b[^>]*>(.*?)</\\1\\s*>")]){
        [rx enumerateMatchesInString:html options:0 range:NSMakeRange(0,html.length) usingBlock:^(NSTextCheckingResult *m,NSMatchingFlags flags,BOOL *stop){
            if(!m)return;NSString *p=plain([html substringWithRange:[m rangeAtIndex:m.numberOfRanges-1]],640);
            NSInteger fact=facts(p);if((p.length<12&&!fact)||[seen containsObject:p])return;
            [seen addObject:p];[rows addObject:@{@"text":p,@"pos":@(m.range.location),@"score":@(matchScore(p,terms)+(numeric?fact*4:0))}];
            if(rows.count>=350)*stop=YES;
        }];
    }
    sortByScore(rows);
    NSArray *best=[[rows subarrayWithRange:NSMakeRange(0,MIN(12,rows.count))] sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"pos" ascending:YES]]];
    return plain([[best valueForKey:@"text"] componentsJoinedByString:@"\n"],2600);
}
BOOL searchHasAnswer(NSString *reply){
    if(!reply.length)return NO;
    NSString *s=[pattern(@"\\[[^\\]\\r\\n]+\\]\\(https?://[^\\s)]+\\)|https?://\\S+|\\[\\d+\\]") stringByReplacingMatchesInString:reply options:0 range:NSMakeRange(0,reply.length) withTemplate:@""];
    s=[pattern(@"(?m)^\\h*(?:来源|参考链接|相关链接|链接|资料来源|参考资料)?\\h*[:：]?\\h*(?:[-*•]|\\d+[.)、])?\\h*$") stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0,s.length) withTemplate:@""];
    s=[pattern(@"(?:请|可以)?(?:点击|查看|参考|访问)(?:以下|下面|这些|上述|相关)?(?:的)?(?:网址|网站|链接|页面)(?:了解详情)?|(?:以下|下面)是(?:相关)?(?:网址|链接)") stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0,s.length) withTemplate:@""];
    return [s rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location!=NSNotFound;
}
BOOL validSearchSummary(NSString *reply,NSUInteger count){
    if(!searchHasAnswer(reply))return NO;
    for(NSTextCheckingResult *m in [pattern(@"\\[([0-9]{1,3})\\](?!\\()") matchesInString:reply options:0 range:NSMakeRange(0,reply.length)]){
        NSInteger ident=[[reply substringWithRange:[m rangeAtIndex:1]] integerValue];
        if(ident<1||(NSUInteger)ident>count)return NO;
    }
    return YES;
}
NSString *searchEvidence(NSDictionary *source,NSString *query){
    NSString *s=[source[@"excerpt"] length]?source[@"excerpt"]:source[@"snippet"];
    NSArray *terms=searchTerms(query);NSString *best=nil;NSInteger high=-1;
    for(NSString *p in [s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"。！？\n"]]){
        NSInteger score=matchScore(p,terms)+facts(p);if(p.length>=12&&score>high){best=p;high=score;}
    }
    return plain(best?:s,320);
}
@implementation Pet (WebResearch)
- (void)fetchSearchURL:(NSURL *)url page:(BOOL)page generation:(NSUInteger)g completion:(WebData)done {
    if(!self.panel||self.submission!=g){done(nil,nil);return;}
    if(!self.searchTasks)self.searchTasks=[NSMutableSet set];
    __block __weak NSURLSessionDataTask *weakTask=nil;
    NSURLSessionDataTask *task=fetch(url,page,^(NSString *text,NSString *error){
        NSURLSessionDataTask *completed=weakTask;if(completed)[self.searchTasks removeObject:completed];
        if(self.panel&&self.submission==g)done(text,error);else done(nil,nil);
    });weakTask=task;[self.searchTasks addObject:task];
}
- (void)readSearchResults:(NSArray *)sources terms:(NSArray *)terms hosts:(NSArray *)hosts generation:(NSUInteger)g completion:(void (^)(NSArray *,NSString *))done {
    dispatch_group_t group=dispatch_group_create();NSUInteger pending=0;
    for(NSMutableDictionary *s in sources){
        NSURL *u=[NSURL URLWithString:s[@"url"]];
        if(![u.scheme.lowercaseString isEqual:@"https"]||(u.port&&u.port.integerValue!=443)||![hosts containsObject:u.host.lowercaseString])continue;
        dispatch_group_enter(group);
        [self fetchSearchURL:u page:YES generation:g completion:^(NSString *html,NSString *problem){
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
                NSString *p=excerpt(html,terms);
                dispatch_async(dispatch_get_main_queue(),^{s[@"excerpt"]=p;dispatch_group_leave(group);});
            });
        }];
        if(++pending==5)break;
    }
    dispatch_group_notify(group,dispatch_get_main_queue(),^{if(self.panel&&g==self.submission)done(ranked(sources,terms,5),nil);});
}
- (void)collectSearch:(NSString *)query entries:(NSArray *)entries generation:(NSUInteger)g completion:(void (^)(NSArray *,NSString *))done {
    dispatch_group_t group=dispatch_group_create();
    NSMutableDictionary *batches=[NSMutableDictionary dictionary];__block NSString *problem=nil;
    for(NSString *entry in entries){
        BOOL lite=[entry hasPrefix:@"https://lite."];
        NSURLComponents *u=[NSURLComponents componentsWithString:entry];
        NSURLQueryItem *term=[NSURLQueryItem queryItemWithName:@"q" value:query];
        u.queryItems=lite?@[term]:@[[NSURLQueryItem queryItemWithName:@"format" value:@"rss"],term];
        u.percentEncodedQuery=[u.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
        dispatch_group_enter(group);
        [self fetchSearchURL:u.URL page:lite generation:g completion:^(NSString *text,NSString *error){
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
                NSArray *rows=lite?parseLite(text):parseFeed(text,[u.path isEqual:@"/news/search"]);
                dispatch_async(dispatch_get_main_queue(),^{
                    batches[entry]=rows?:@[];if(error)problem=error;dispatch_group_leave(group);
                });
            });
        }];
    }
    dispatch_group_notify(group,dispatch_get_main_queue(),^{
        if(!self.panel||self.submission!=g)return;
        NSMutableArray *all=[NSMutableArray array];for(NSString *entry in entries)[all addObjectsFromArray:batches[entry]];
        done(all,problem);
    });
}
- (void)searchWeb:(NSString *)query news:(BOOL)news hosts:(NSArray *)hosts generation:(NSUInteger)g completion:(void (^)(NSArray *,NSString *))done {
    NSString *web=@"https://www.bing.com/search",*articles=@"https://www.bing.com/news/search";
    NSMutableArray *entries=[NSMutableArray arrayWithObjects:news?articles:web,@"https://lite.duckduckgo.com/lite/",nil];
    if(hasDigit(query))[entries addObject:news?web:articles];
    NSArray *terms=searchTerms(query);
    [self collectSearch:query entries:entries generation:g completion:^(NSArray *all,NSString *problem){
        NSArray *first=ranked(all,terms,10);
        if(first.count>=2){[self readSearchResults:first terms:terms hosts:hosts generation:g completion:done];return;}
        NSMutableArray *fallback=[NSMutableArray arrayWithObject:@"https://cn.bing.com/search"];
        if(![entries containsObject:articles])[fallback addObject:articles];
        if(![entries containsObject:web])[fallback addObject:web];
        [self collectSearch:query entries:fallback generation:g completion:^(NSArray *more,NSString *error){
            NSArray *merged=ranked([all arrayByAddingObjectsFromArray:more],terms,10);
            if(!merged.count){NSString *why=error?:problem;done(nil,why?[@"联网搜索失败：" stringByAppendingString:why]:@"没有找到与问题相符的资料，可以换个关键词。");return;}
            [self readSearchResults:merged terms:terms hosts:hosts generation:g completion:done];
        }];
    }];
}
@end
