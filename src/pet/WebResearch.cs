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
    static string Plain(string markup,int limit){
        string value=WebUtility.HtmlDecode(Regex.Replace(markup??"","<[^>]{1,1024}>"," "));
        value=Regex.Replace(value,@"\s+"," ").Trim();
        return value.Length<=limit?value:value.Substring(0,limit);
    }
    internal static Source[] ReadFeed(string xml){return ParseFeed(xml,false);}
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
            if(found.Count==5)break;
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
                return Encoding.UTF8.GetString(buffer.ToArray()).TrimStart('\uFEFF');
            }
        }
    }
    static async Task Enrich(Source source,HttpClient http,CancellationToken token){
        using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(token)){
            deadline.CancelAfter(4500);
            try{
                string html=await Fetch(http,new Uri(source.url),true,deadline.Token).ConfigureAwait(false);
                var options=RegexOptions.IgnoreCase|RegexOptions.Singleline;
                var timeout=TimeSpan.FromMilliseconds(160);
                html=Regex.Replace(html,@"<(script|style|nav|header|footer)\b[^>]*>.*?</\1\s*>"," ",options,timeout);
                var paragraphs=new List<string>();
                foreach(Match m in Regex.Matches(html,@"<p\b[^>]*>(.*?)</p\s*>",options,timeout)){
                    string text=Plain(m.Groups[1].Value,720);
                    if(text.Length>=35&&!paragraphs.Contains(text))paragraphs.Add(text);
                    if(paragraphs.Count>=4)break;
                }
                source.excerpt=Plain(string.Join(" ",paragraphs),1500);
            }catch(Exception){token.ThrowIfCancellationRequested();}
        }
    }
    internal static Task<Source[]> Search(string query,CancellationToken token){return Lookup(query,false,token);}
    internal static Task<Source[]> News(string query,CancellationToken token){return Lookup(query,true,token);}
    static async Task<Source[]> Lookup(string query,bool news,CancellationToken token){
        using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(token))
        using(var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false,UseCookies=false,AutomaticDecompression=DecompressionMethods.GZip|DecompressionMethods.Deflate})){
            deadline.CancelAfter(15000);
            http.DefaultRequestHeaders.UserAgent.ParseAdd("GuaShift/1.1");
            Source[] sources=new Source[0];
            if(news){
                using(var attempt=CancellationTokenSource.CreateLinkedTokenSource(deadline.Token)){
                    attempt.CancelAfter(6500);
                    try{sources=ParseFeed(await Fetch(http,new Uri("https://www.bing.com/news/search?format=rss&q="+Uri.EscapeDataString(query)),false,attempt.Token).ConfigureAwait(false),true);}
                    catch(Exception){deadline.Token.ThrowIfCancellationRequested();}
                }
            }
            if(sources.Length==0)sources=ReadFeed(await Fetch(http,new Uri("https://www.bing.com/search?format=rss&q="+Uri.EscapeDataString(query)),false,deadline.Token).ConfigureAwait(false));
            var pages=sources.Where(s=>{var u=new Uri(s.url);return u.Scheme=="https"&&u.IsDefaultPort&&PetAgent.CanReadExcerpt(u.Host);}).Take(2);
            await Task.WhenAll(pages.Select(s=>Enrich(s,http,token))).ConfigureAwait(false);
            return sources;
        }
    }
}
