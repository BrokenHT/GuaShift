using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

static class WebResearch {
    internal sealed class Source {
        public int id;
        public string title,url,snippet,excerpt,published;
    }
    internal static Source[] MergeEvidence(Source[] first,Source[] extra){
        var merged=new List<Source>();
        foreach(var item in first.Concat(extra)){
            var known=merged.FirstOrDefault(s=>s.url==item.url);
            if(known!=null){
                if(!string.IsNullOrWhiteSpace(item.excerpt)&&known.excerpt!=item.excerpt)
                    known.excerpt=string.IsNullOrEmpty(known.excerpt)?item.excerpt:known.excerpt+"\n"+item.excerpt;
                if(!string.IsNullOrEmpty(item.snippet)&&known.snippet!=item.snippet)known.snippet+=" "+item.snippet;
            }else if(merged.Count<8){
                item.id=merged.Count+1;merged.Add(item);
            }
        }
        return merged.ToArray();
    }
    static string Plain(string markup,int limit){
        string value=WebUtility.HtmlDecode(Regex.Replace(markup??"","<[^>]{1,1024}>"," "));
        value=Regex.Replace(value,@"\s+"," ").Trim();
        if(value.Length<=limit)return value;
        return value.Substring(0,limit>0&&char.IsHighSurrogate(value[limit-1])?limit-1:limit);
    }
    internal static Source[] ReadFeed(string xml){return ParseFeed(xml,false).Take(5).ToArray();}
    static Source[] ParseFeed(string xml,bool news){
        var doc=new XmlDocument{XmlResolver=null};
        var options=new XmlReaderSettings{DtdProcessing=DtdProcessing.Prohibit,XmlResolver=null,MaxCharactersInDocument=262144};
        using(var reader=XmlReader.Create(new StringReader(xml),options))doc.Load(reader);
        var found=new List<Source>();
        foreach(XmlNode item in doc.SelectNodes("/rss/channel/item")){
            string title=Plain(item["title"]==null?"":item["title"].InnerText,180);
            string snippet=Plain(item["description"]==null?"":item["description"].InnerText,900);
            Uri link;
            if(title.Length==0||snippet.Length==0||item["link"]==null||!Uri.TryCreate(item["link"].InnerText.Trim(),UriKind.Absolute,out link)||
                (link.Scheme!="https"&&link.Scheme!="http")||link.UserInfo.Length!=0||link.IsLoopback||link.Host.Length==0||link.AbsoluteUri.Length>2048||
                found.Any(s=>s.url==link.AbsoluteUri))continue;
            if(news&&link.Host=="www.bing.com"&&link.AbsolutePath.EndsWith("/apiclick.aspx",StringComparison.OrdinalIgnoreCase)){
                var match=Regex.Match(link.Query,@"(?:[?&])url=([^&]+)",RegexOptions.IgnoreCase);
                Uri article;
                if(match.Success&&Uri.TryCreate(Uri.UnescapeDataString(match.Groups[1].Value),UriKind.Absolute,out article)&&
                   (article.Scheme=="https"||article.Scheme=="http")&&!article.IsLoopback&&article.UserInfo.Length==0)link=article;
            }
            if(found.Any(s=>s.url==link.AbsoluteUri))continue;
            DateTimeOffset date;string published=null;
            if(news&&item["pubDate"]!=null&&DateTimeOffset.TryParse(item["pubDate"].InnerText,out date))
                published=date.ToString("yyyy-MM-dd");
            found.Add(new Source{id=found.Count+1,title=title,url=link.AbsoluteUri,snippet=snippet,published=published});
            if(found.Count==15)break;
        }
        return found.ToArray();
    }
    static async Task<string> Fetch(HttpClient http,Uri uri,bool page,CancellationToken token){
        using(var response=await http.GetAsync(uri,HttpCompletionOption.ResponseHeadersRead,token).ConfigureAwait(false)){
            response.EnsureSuccessStatusCode();
            var contentType=response.Content.Headers.ContentType;
            if(page&&(contentType==null||!contentType.MediaType.Equals("text/html",StringComparison.OrdinalIgnoreCase)))return "";
            using(var stream=await response.Content.ReadAsStreamAsync().ConfigureAwait(false))
            using(token.Register(stream.Dispose))
            using(var buffer=new MemoryStream()){
                byte[] bytes=new byte[8192];int count;
                while(buffer.Length<262144&&(count=await stream.ReadAsync(bytes,0,bytes.Length,token).ConfigureAwait(false))!=0)
                    buffer.Write(bytes,0,Math.Min(count,262144-(int)buffer.Length));
                Encoding encoding=Encoding.UTF8;
                if(contentType!=null&&!string.IsNullOrWhiteSpace(contentType.CharSet)){
                    try{encoding=Encoding.GetEncoding(contentType.CharSet.Trim('"'));}catch(ArgumentException){}
                }
                var body=buffer.ToArray();
                if(page&&string.IsNullOrWhiteSpace(contentType.CharSet)){
                    string head=Encoding.ASCII.GetString(body,0,Math.Min(body.Length,4096));
                    var charset=Regex.Match(head,@"<meta\b[^>]*?charset\s*=\s*['""]?([a-zA-Z0-9_-]+)",RegexOptions.IgnoreCase);
                    if(charset.Success)try{encoding=Encoding.GetEncoding(charset.Groups[1].Value);}catch(ArgumentException){}
                }
                return encoding.GetString(body).TrimStart('\uFEFF');
            }
        }
    }
    static string[] Terms(string query){
        var terms=new List<string>();
        foreach(Match m in Regex.Matches(query.ToLowerInvariant(),@"[a-z0-9]+|[\u3400-\u9fff]+")){
            if(m.Value.Length<3||m.Value[0]<'\u3400')terms.Add(m.Value);
            else for(int i=1;i<m.Value.Length;i++)terms.Add(m.Value.Substring(i-1,2));
        }
        return terms.Distinct().Take(48).ToArray();
    }
    static int MatchScore(string text,string[] terms){
        return terms.Where(t=>text.IndexOf(t,StringComparison.OrdinalIgnoreCase)>=0)
            .Sum(t=>t.Any(char.IsDigit)?4:1);
    }
    static readonly Regex measured=new Regex(@"\d+(?:\.\d+)?\s*(?:万(?:元)?|元|公里|千米|千瓦|马力|毫米|公斤|英寸|小时|分钟|像素|km\b|kw(?:h)?\b|gb\b|tb\b|mah\b|hz\b|mm\b|mp\b|%|％)|(?:指导价|售价|续航|功率|容量|分辨率|内存|重量|尺寸|电池|CLTC)[^。！？]{0,28}?\d",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
    static int FactScore(string text){return Math.Min(3,measured.Matches(text??"").Count);}
    static Source[] Ranked(IEnumerable<Source> candidates,string query,int count){
        var terms=Terms(query);
        var models=terms.Where(t=>t.Any(char.IsDigit)&&t.Any(c=>c>='a'&&c<='z')).ToArray();
        bool specific=models.Length>0||terms.Any(t=>t.Any(char.IsDigit));
        var scored=candidates.Select(s=>new {s,match=MatchScore(s.title,terms)*2+MatchScore(s.snippet,terms)})
            .Where(x=>x.match>0&&(models.Length==0||MatchScore(x.s.title+" "+x.s.snippet,models)>0))
            .OrderByDescending(x=>x.match+(specific?4*(FactScore(x.s.snippet)+FactScore(x.s.excerpt)):0)).Select(x=>x.s).ToList();
        var picked=new List<Source>();var hosts=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(bool distinct in new[]{true,false}){
            foreach(var s in scored){
                if(picked.Any(p=>p.url==s.url||string.Equals(p.title,s.title,StringComparison.OrdinalIgnoreCase)))continue;
                if(distinct&&!hosts.Add(new Uri(s.url).Host))continue;
                s.id=picked.Count+1;picked.Add(s);if(picked.Count==count)return picked.ToArray();
            }
        }
        return picked.ToArray();
    }
    internal static bool HasAnswer(string text){
        string rest=Regex.Replace(text??"", @"\[[^\]\r\n]+\]\(https?://[^\s)]+\)|https?://\S+|\[\d+\]","",RegexOptions.IgnoreCase);
        rest=Regex.Replace(rest,@"(?m)^\s*(?:来源|参考链接|相关链接|链接|资料来源|参考资料)?\s*[:：]?\s*(?:[-*•]|\d+[.)、])?\s*$","");
        rest=Regex.Replace(rest,@"(?:请|可以)?(?:点击|查看|参考|访问)(?:以下|下面|这些|上述|相关)?(?:的)?(?:网址|网站|链接|页面)(?:了解详情)?|(?:以下|下面)是(?:相关)?(?:网址|链接)","",RegexOptions.IgnoreCase);
        return rest.Any(char.IsLetterOrDigit);
    }
    internal static bool ValidSummary(string text,int count){
        if(!HasAnswer(text))return false;
        foreach(Match citation in Regex.Matches(text,@"\[([0-9]{1,3})\](?!\()")){
            int id=int.Parse(citation.Groups[1].Value,System.Globalization.CultureInfo.InvariantCulture);
            if(id<1||id>count)return false;
        }
        return true;
    }
    internal static string EvidenceSummary(Source[] sources,string query){
        var terms=Terms(query);
        return "暂时没能生成总结。搜索结果摘要：\n"+string.Join("\n",sources.Take(3).Select(s=>{
            string passage=string.IsNullOrWhiteSpace(s.excerpt)?s.snippet:s.excerpt;
            var parts=Regex.Split(passage,@"(?<=[。！？])|(?<=\. )").Select(p=>p.Trim()).Where(p=>p.Length>=12);
            var best=parts.OrderByDescending(p=>MatchScore(p,terms)).FirstOrDefault()??passage;
            return "["+s.id+"] "+Plain(best,320);
        }));
    }
    static async Task Enrich(Source source,HttpClient http,string[] terms,CancellationToken token){
        using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(token)){
            deadline.CancelAfter(4500);
            try{
                string html=await Fetch(http,new Uri(source.url),true,deadline.Token).ConfigureAwait(false);
                var options=RegexOptions.IgnoreCase|RegexOptions.Singleline;
                var timeout=TimeSpan.FromMilliseconds(160);
                html=Regex.Replace(html,@"<(script|style|nav|header|footer)\b[^>]*>.*?(?:</\1\s*>|\z)"," ",options,timeout);
                var paragraphs=new List<string>();
                foreach(Match meta in Regex.Matches(html,@"<meta\b(?=[^>]*\b(?:name|property)\s*=\s*['""](?:description|og:description)['""])[^>]*\bcontent\s*=\s*['""]([^'""]{12,800})['""]",options,timeout)){
                    string description=Plain(meta.Groups[1].Value,640);if(description.Length>0)paragraphs.Add(description);
                }
                foreach(Match m in Regex.Matches(html,@"<(p|tr|li)\b[^>]*>(.*?)</\1\s*>",options,timeout)){
                    string text=Plain(m.Groups[2].Value,640);
                    if((text.Length>=12||FactScore(text)>0)&&!paragraphs.Contains(text))paragraphs.Add(text);
                    if(paragraphs.Count>=350)break;
                }
                var best=paragraphs.Select((p,i)=>new {p,i,score=MatchScore(p,terms)+(terms.Any(t=>t.Any(char.IsDigit))?FactScore(p)*4:0)})
                    .OrderByDescending(x=>x.score).Take(12).OrderBy(x=>x.i);
                source.excerpt=Plain(string.Join(" ",best.Select(x=>x.p)),2600);
            }catch(Exception){token.ThrowIfCancellationRequested();}
        }
    }
    internal static Task<Source[]> Search(string query,CancellationToken token){return Lookup(query,false,token);}
    internal static Task<Source[]> News(string query,CancellationToken token){return Lookup(query,true,token);}
    static async Task<Source[]> Feed(HttpClient http,string query,bool news,CancellationToken token){
        using(var attempt=CancellationTokenSource.CreateLinkedTokenSource(token)){
            attempt.CancelAfter(6500);
            try{
                string baseUrl=news?"https://www.bing.com/news/search":"https://www.bing.com/search";
                return ParseFeed(await Fetch(http,new Uri(baseUrl+"?format=rss&q="+Uri.EscapeDataString(query)),false,attempt.Token).ConfigureAwait(false),news);
            }catch(Exception){token.ThrowIfCancellationRequested();return new Source[0];}
        }
    }
    static Source[] LiteResults(string html){
        var options=RegexOptions.IgnoreCase|RegexOptions.Singleline;var timeout=TimeSpan.FromMilliseconds(200);
        var anchors=Regex.Matches(html,@"<a\b(?=[^>]*\bclass\s*=\s*['""]result-link['""])[^>]*\bhref\s*=\s*['""]([^'""]+)['""][^>]*>(.*?)</a>",options,timeout);
        var results=new List<Source>();
        for(int i=0;i<anchors.Count&&i<15;i++){
            Match a=anchors[i];int start=a.Index+a.Length;
            int end=i+1<anchors.Count?anchors[i+1].Index:html.Length;
            Match snippet=Regex.Match(html.Substring(start,Math.Min(end-start,8192)),@"<td\b[^>]*\bclass\s*=\s*['""]result-snippet['""][^>]*>(.*?)</td>",options,timeout);
            if(!snippet.Success)continue;
            string link=WebUtility.HtmlDecode(a.Groups[1].Value);
            Uri url;if(!Uri.TryCreate(new Uri("https://lite.duckduckgo.com/"),link,out url))continue;
            if(url.Host=="duckduckgo.com"||url.Host=="lite.duckduckgo.com"){
                var redirect=Regex.Match(url.Query,@"(?:[?&])uddg=([^&]+)");
                if(!redirect.Success||!Uri.TryCreate(Uri.UnescapeDataString(redirect.Groups[1].Value),UriKind.Absolute,out url))continue;
            }
            if((url.Scheme!="https"&&url.Scheme!="http")||url.IsLoopback||url.UserInfo.Length!=0||url.AbsoluteUri.Length>2048)continue;
            string title=Plain(a.Groups[2].Value,180),summary=Plain(snippet.Groups[1].Value,900);
            if(title.Length>0&&summary.Length>0)results.Add(new Source{title=title,snippet=summary,url=url.AbsoluteUri});
        }
        return results.ToArray();
    }
    static async Task<Source[]> Secondary(HttpClient http,string query,CancellationToken token){
        using(var attempt=CancellationTokenSource.CreateLinkedTokenSource(token)){
            attempt.CancelAfter(5500);
            try{
                var uri=new Uri("https://lite.duckduckgo.com/lite/?q="+Uri.EscapeDataString(query));
                return LiteResults(await Fetch(http,uri,true,attempt.Token).ConfigureAwait(false));
            }catch(Exception){token.ThrowIfCancellationRequested();return new Source[0];}
        }
    }
    static async Task<Source[]> Lookup(string query,bool news,CancellationToken token){
        using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(token))
        using(var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false,UseCookies=false,AutomaticDecompression=DecompressionMethods.GZip|DecompressionMethods.Deflate})){
            deadline.CancelAfter(15000);
            http.DefaultRequestHeaders.UserAgent.ParseAdd("GuaShift/1.1");
            var terms=Terms(query);
            var jobs=new List<Task<Source[]>>{Feed(http,query,news,deadline.Token),Secondary(http,query,deadline.Token)};
            bool includeNews=!news&&terms.Any(t=>t.Any(char.IsDigit));
            if(includeNews)jobs.Add(Feed(http,query,true,deadline.Token));
            var batches=await Task.WhenAll(jobs).ConfigureAwait(false);
            var sources=Ranked(batches.SelectMany(s=>s),query,10);
            if(sources.Length<2&&!includeNews){
                var extra=await Feed(http,query,!news,deadline.Token).ConfigureAwait(false);
                sources=Ranked(batches.SelectMany(s=>s).Concat(extra),query,10);
            }
            var pages=sources.Where(s=>{var u=new Uri(s.url);return u.Scheme=="https"&&u.IsDefaultPort&&PetAgent.CanReadExcerpt(u.Host);}).Take(5);
            await Task.WhenAll(pages.Select(s=>Enrich(s,http,terms,token))).ConfigureAwait(false);
            return Ranked(sources,query,5);
        }
    }
}
