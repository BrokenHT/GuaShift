// On macOS: clang -fobjc-arc -fblocks tests/mac-search.m -framework Cocoa -framework Security -o /tmp/guashift-search-test && /tmp/guashift-search-test
#import "../src/pet/distribution/mac/Agent.m"
#import "../src/pet/distribution/mac/WebResearch.m"

@implementation Pet
@end

int main(void){
    @autoreleasepool {
        AgentHTTP *reader=[AgentHTTP new];
        reader.eventData=[NSMutableString string];reader.reply=[NSMutableString string];reader.calls=[NSMutableDictionary dictionary];
        NSArray *chunks=@[
            @"{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"type\":\"function\",\"function\":{\"name\":\"desktop\",\"arguments\":\"{\"}}]}}]}",
            @"{\"error\":null,\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"type\":null,\"function\":{\"arguments\":\"}\"}}]}}]}",
            @"{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":null}]}}]}",
            @"{\"choices\":[{\"delta\":null,\"finish_reason\":\"tool_calls\"}]}"];
        for(NSString *chunk in chunks){[reader.eventData setString:chunk];[reader consumeEvent];}
        NSCAssert(!reader.invalid&&[reader.calls[@0][1] isEqual:@"{}"]&&[reader.finish isEqual:@"tool_calls"],@"Lost a streamed tool call");
        NSString *xml=@"<rss><channel><item><title>Reference</title><description>API documentation</description><link>https://docs.blender.org/api/</link></item></channel></rss>";
        NSCAssert(parseFeed(xml,NO).count==1&&!parseFeed(@"<!doctype html><html/>",NO),@"Feed detection");
        NSCAssert([plain(@"ab😀cd",3) isEqual:@"ab"],@"Split Unicode character");
        NSArray *terms=searchTerms(@"Atlas Q7 2026款标准版");
        NSString *lite=@"<a href='//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2Fspec' class='result-link'>Atlas Q7 标准版</a><td class='result-snippet'>标准版续航510km，售价18.8万元。</td><a class='result-link' href='https://example.net/shop'>Atlas 商城</a><td class='result-snippet'>标准版商品在售。</td>";
        NSArray *results=ranked(parseLite(lite),terms,5);
        NSCAssert(results.count==1&&[results[0][@"url"] isEqual:@"https://example.org/spec"]&&[results[0][@"id"] integerValue]==1,@"Model filtering and redirected links");
        NSString *table=@"<meta charset='gbk'><table><tr><th>指导价</th><td>18.8万元</td></tr><tr><th>CLTC续航</th><td>510km</td></tr></table>";
        NSStringEncoding gb=CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingGB_18030_2000);
        NSString *decoded=decodeWeb([table dataUsingEncoding:gb],nil,YES);
        NSString *body=excerpt(decoded,terms);
        NSCAssert([body containsString:@"指导价"]&&[body containsString:@"18.8万元"]&&[body containsString:@"510km"],@"GBK configuration table");
        NSCAssert(!searchHasAnswer(@"参考链接：\n[配置表](https://example.org/spec)")&&searchHasAnswer(@"标准版续航510km。[1]"),@"Links mistaken for an answer");
        NSCAssert(!validSearchSummary(@"请查看以下链接：https://example.org",1),@"Link-only handoff");
        NSCAssert(!validSearchSummary(@"续航为 510 km [2]。",1)&&validSearchSummary(@"续航为 510 km [1]。",1),@"Citation outside returned sources");
        NSData *error=[@"{\"error\":{\"message\":\"Invalid stream value\"}}" dataUsingEncoding:NSUTF8StringEncoding];
        NSCAssert([httpProblem(400,error) containsString:@"stream"],@"Missing API error detail");
    }
    return 0;
}
