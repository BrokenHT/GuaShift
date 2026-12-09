using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

sealed class AgentSettings {
    public bool Enabled {get;set;}
    public string Address {get;set;}
    public string Model {get;set;}
    public string Key {get;set;}
    public Uri Endpoint(){
        Uri u;
        if(!Uri.TryCreate((Address??"").Trim(),UriKind.Absolute,out u) ||
           !(u.Scheme=="https" || (u.Scheme=="http" && u.IsLoopback)) ||
           u.UserInfo.Length!=0 || u.Query.Length!=0 || u.Fragment.Length!=0)
            throw new ArgumentException("请输入 HTTPS API 地址。本机服务也可以使用 HTTP。");
        if(string.IsNullOrWhiteSpace(Model))throw new ArgumentException("请填写模型名称。");
        if((Key??"").Any(char.IsControl))throw new ArgumentException("请检查密钥里是否含有换行。");
        var path=u.GetLeftPart(UriPartial.Path).TrimEnd('/');
        return new Uri(path.EndsWith("/chat/completions",StringComparison.Ordinal)?path:path+"/chat/completions");
    }
    public static AgentSettings Read(string file){
        if(!File.Exists(file))return new AgentSettings();
        var bytes=ProtectedData.Unprotect(File.ReadAllBytes(file),null,DataProtectionScope.CurrentUser);
        return new JavaScriptSerializer().Deserialize<AgentSettings>(Encoding.UTF8.GetString(bytes));
    }
    public void Save(string file){
        if(Enabled)Endpoint();
        Directory.CreateDirectory(Path.GetDirectoryName(file));
        var bytes=Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(this));
        string tmp=file+"."+Guid.NewGuid().ToString("N");
        try{
            File.WriteAllBytes(tmp,ProtectedData.Protect(bytes,null,DataProtectionScope.CurrentUser));
            if(File.Exists(file))File.Replace(tmp,file,null);else File.Move(tmp,file);
        }finally{if(File.Exists(tmp))File.Delete(tmp);}
    }
}
sealed class DesktopAction {
    public string Id;
    public string Value;
    public int Minutes;
    public DateTime? DueLocal;
    public string Browser;
    public bool AfterSuccess;
}
sealed class AgentReply {
    public string Text;
    public DesktopAction[] Actions;
    public string EvidenceAspect,EvidenceFocus;
}
static class PetAgent {
    internal sealed class Catalog {
        public string prompt {get;set;}
        public string browserSearchPattern {get;set;}
        public Dictionary<string,string[]> browserAliases {get;set;}
        public string repeatBrowserPattern {get;set;}
        public string nextCommandPattern {get;set;}
        public string conditionPattern {get;set;}
        public string recallPattern {get;set;}
        public string help {get;set;}
        public Dictionary<string,object> researchTool {get;set;}
        public Dictionary<string,string> researchAspects {get;set;}
        public string reviewPrompt {get;set;}
        public string clarifyTargetPattern {get;set;}
        public string sourceLinePattern {get;set;}
        public string actionRetryHint {get;set;}
        public string reminderPlannerHint {get;set;}
        public Dictionary<string,string> localIntents {get;set;}
        public string reminderClockPattern {get;set;}
        public Dictionary<string,int> reminderNumbers {get;set;}
        public string clarifyTargetText {get;set;}
        public string multipleTargetsPattern {get;set;}
        public string webAnswerPrompt {get;set;}
        public string[] excerptHosts {get;set;}
        public string argumentHelp {get;set;}
        public string[] parameterized {get;set;}
        public Dictionary<string,string[]> actions {get;set;}
    }
    static readonly Lazy<Catalog> catalog=new Lazy<Catalog>(delegate{
        using(var reader=new StreamReader(typeof(PetAgent).Assembly.GetManifestResourceStream("agent-catalog.json")))
            return new JavaScriptSerializer().Deserialize<Catalog>(reader.ReadToEnd());
    });
    internal static string Name(string action){return catalog.Value.actions[action][0];}
    internal static string BrowserId(string text){
        if(string.IsNullOrEmpty(text))return null;
        foreach(var browser in catalog.Value.browserAliases)
            if(browser.Value.Contains(text.Trim(),StringComparer.OrdinalIgnoreCase))return browser.Key;
        return null;
    }
    internal static DesktopAction ExplicitBrowserSearch(string text){
        var match=System.Text.RegularExpressions.Regex.Match(text,catalog.Value.browserSearchPattern,System.Text.RegularExpressions.RegexOptions.IgnoreCase|System.Text.RegularExpressions.RegexOptions.CultureInvariant);
        return match.Success&&!System.Text.RegularExpressions.Regex.IsMatch(match.Groups[2].Value,catalog.Value.nextCommandPattern)?new DesktopAction{Id="browser_search",Value=match.Groups[2].Value.Trim(),Browser=BrowserId(match.Groups[1].Value)}:null;
    }
    internal static DesktopAction RepeatBrowser(string input){
        var m=System.Text.RegularExpressions.Regex.Match(input,catalog.Value.repeatBrowserPattern,System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if(!m.Success)return null;
        string name=m.Groups[1].Value;
        return new DesktopAction{Id="repeat_browser_search",Value="",Browser=name=="默认浏览器"?"默认浏览器":BrowserId(name)};
    }
    internal static bool Conditional(string text){return System.Text.RegularExpressions.Regex.IsMatch(text,catalog.Value.conditionPattern);}
    internal static int RecallIndex(string text){
        var m=System.Text.RegularExpressions.Regex.Match(text,catalog.Value.recallPattern);
        if(!m.Success)return 0;
        string direction=m.Groups[1].Value,digits=m.Groups[2].Value;int number;
        if(digits.Length==0)return direction=="上"||direction=="最后"?-1:0;
        if(!int.TryParse(digits,out number)){
            int group=0,place=0;number=0;
            foreach(char c in digits){
                int unit=c=='十'?10:c=='百'?100:c=='千'?1000:c=='万'?10000:0;
                if(unit==10000){number+=(group+place)*unit;group=place=0;}
                else if(unit>0){group+=(place==0?1:place)*unit;place=0;}
                else {place="零一二三四五六七八九".IndexOf(c=='两'?'二':c=='〇'?'零':c);}
            }
            number+=group+place;
        }
        if(number<=0)return 0;
        return direction=="第"?number:-number;
    }
    static System.Text.RegularExpressions.Match Intent(string id,string text){
        return System.Text.RegularExpressions.Regex.Match(text,catalog.Value.localIntents[id]);
    }
    internal static IEnumerable<string> ArchivedLinks(string answer){
        const string heading="\n来源（点击网址查看）\n";
        int start=answer.LastIndexOf(heading,StringComparison.Ordinal);
        if(start<0)yield break;
        foreach(System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(answer.Substring(start+heading.Length),catalog.Value.sourceLinePattern)){
            Uri uri;string url=m.Groups[1].Value;
            if(Uri.TryCreate(url,UriKind.Absolute,out uri)&&uri.UserInfo.Length==0&&uri.Host.Length>0)yield return url;
        }
    }
    internal static DesktopAction DirectResearch(string text){
        var m=Intent("search",text);
        if(!m.Success)return null;
        string term=m.Groups[1].Value.Trim();
        if(term.Length==0||term.Length>2048||Intent("reference",term).Success||System.Text.RegularExpressions.Regex.IsMatch(term,catalog.Value.nextCommandPattern))return null;
        bool news=System.Text.RegularExpressions.Regex.IsMatch(term,"新闻|今日要闻|最新报道");
        return new DesktopAction{Id=news?"search_news":"search_web",Value=term};
    }
    internal static DesktopAction LocalOrganizer(string input,Func<string> priorReceipt,out string issue){
        issue=null;
        if(Intent("recurring",input).Success){issue="目前支持一次性提醒。要先设一次的话，请告诉我具体哪天、几点和事项。";return null;}
        var m=Intent("list",input);
        if(m.Success)return new DesktopAction{Id=m.Groups[1].Value=="提醒"?"remind_list":"todo_list",Value=""};
        m=Intent("finish",input);
        if(m.Success)return new DesktopAction{Id=m.Groups[1].Value=="完成待办"?"todo_done":"remind_cancel",Value=m.Groups[2].Value};
        if(Intent("undo",input).Success){
            var created=System.Text.RegularExpressions.Regex.Match(priorReceipt()??"",@"\A已添加提醒 #(\d+)\z");
            if(created.Success)return new DesktopAction{Id="remind_cancel",Value=created.Groups[1].Value};
            issue="你要取消哪条提醒？可以先查看提醒列表，再输入“取消提醒 #编号”。";return null;
        }
        if(System.Text.RegularExpressions.Regex.IsMatch(input,catalog.Value.nextCommandPattern))return null;
        m=Intent("add",input);
        if(m.Success&&m.Groups[1].Value.Trim().Length>0&&m.Groups[1].Value.Length<=2048)return new DesktopAction{Id="todo_add",Value=m.Groups[1].Value.Trim()};
        m=Intent("relative",input);
        if(!m.Success||(!m.Groups[1].Success&&!m.Groups[4].Success))return null;
        string number=m.Groups[2].Value,unit=m.Groups[3].Value,task=m.Groups[5].Value.Trim().TrimEnd('。','！','!');
        int delay=number=="半"?(unit=="小时"?30:unit=="天"?720:0):ClockNumber(number)*(unit=="天"?1440:unit=="小时"?60:1);
        if(delay<1||delay>10080||task.Length==0||task.Length>2048){issue="请给出 1 分钟到 7 天内的提醒时间，并写明要提醒的事。";return null;}
        return new DesktopAction{Id="remind_add",Value=task,Minutes=delay};
    }
    static int ClockNumber(string text){
        int number;
        if(int.TryParse(text,out number)||catalog.Value.reminderNumbers.TryGetValue(text,out number))return number;
        return -1;
    }
    internal static DesktopAction ClockReminder(string input,DateTime now,out string issue){
        issue=null;
        var m=System.Text.RegularExpressions.Regex.Match(input,catalog.Value.reminderClockPattern);
        if(!m.Success||(!m.Groups[1].Success&&!m.Groups[8].Success)||System.Text.RegularExpressions.Regex.IsMatch(input,catalog.Value.nextCommandPattern))return null;
        string day=m.Groups[2].Value,period=m.Groups[3].Value,part=m.Groups[7].Value;
        int hour=ClockNumber(m.Groups[4].Value);
        string minuteText=m.Groups[5].Success?m.Groups[5].Value:m.Groups[6].Value;
        int minute=minuteText.Length>0?ClockNumber(minuteText):part=="半"?30:part=="一刻"?15:part=="三刻"?45:0;
        if(hour<0||hour>23||minute<0||minute>59||(period.Length>0&&hour>12)){
            issue="这个时间我没认准。请用类似“明天 10:30 提醒我下载文件”的写法。";return null;
        }
        if(hour<12&&(period=="下午"||period=="傍晚"||period.StartsWith("晚")||(period=="中午"&&hour<=6)))hour+=12;
        else if(hour==12&&period=="凌晨")hour=0;
        bool midnight=hour==12&&period.StartsWith("晚");
        var due=now.Date.AddDays((day.StartsWith("明")?1:day.StartsWith("后")?2:0)+(midnight?1:0)).AddHours(midnight?0:hour).AddMinutes(minute);
        if(due<=now&&day.Length==0)due=due.AddDays(1);
        if(due<=now||TimeZoneInfo.Local.IsInvalidTime(due)||TimeZoneInfo.Local.IsAmbiguousTime(due)){
            issue="这个本地时间已经过去或遇到了夏令时切换，请换一个明确的未来时间。";return null;
        }
        string task=m.Groups[9].Value.Trim().TrimEnd('。','！','!');
        if(task.Length==0||task.Length>2048){issue="请把提醒的时间和事项写在一起，例如“明早十点提醒我下载毕设计划书”。";return null;}
        return new DesktopAction{Id="remind_add",Value=task,DueLocal=due};
    }
    internal static string TargetQuestion(string text,Func<string> lastReply){
        if(!System.Text.RegularExpressions.Regex.IsMatch(text,catalog.Value.clarifyTargetPattern))return null;
        string previous=lastReply();
        return string.IsNullOrEmpty(previous)||System.Text.RegularExpressions.Regex.IsMatch(previous,catalog.Value.multipleTargetsPattern)?catalog.Value.clarifyTargetText:null;
    }
    internal static string EvidenceQuery(string initial,string question,AgentReply choice){
        string focus=choice.EvidenceFocus;
        if(!string.IsNullOrEmpty(focus)&&focus.Length<=32&&question.Contains(focus)&&!initial.Contains(focus)
           &&System.Text.RegularExpressions.Regex.IsMatch(focus,@"\A[\p{L}\p{N} ._-]+\z"))initial+=" "+focus;
        string suffix=catalog.Value.researchAspects[choice.EvidenceAspect];
        return initial.IndexOf(suffix,StringComparison.OrdinalIgnoreCase)>=0?initial:initial+" "+suffix;
    }
    internal static string Help {get{return catalog.Value.help;}}
    internal static bool CanReadExcerpt(string host){return catalog.Value.excerptHosts.Contains(host,StringComparer.OrdinalIgnoreCase);}
    internal static async Task<AgentReply> Ask(AgentSettings config,string input,CancellationToken token,bool probe=false,IProgress<string> progress=null){
        return await AskWithHistory(config,input,token,probe,progress,new List<string[]>());
    }
    internal static List<object> Messages(string system,string input,IEnumerable<string[]> history){
        var messages=new List<object>{new {role="system",content=system}};
        foreach(var turn in history){messages.Add(new {role="user",content=turn[0]});messages.Add(new {role="assistant",content=turn[1]});}
        messages.Add(new {role="user",content=input});return messages;
    }
    internal static async Task<AgentReply> AskWithHistory(AgentSettings config,string input,CancellationToken token,bool probe,IProgress<string> progress,List<string[]> history){
        Uri endpoint=config.Endpoint();
        var idSpec=new Dictionary<string,object>{{"type","string"},{"enum",catalog.Value.actions.Keys.ToArray()}};
        var items=new {type="object",properties=new {id=idSpec,value=new {type="string",description=catalog.Value.argumentHelp+" weather 填用户指定的城市名，查当前、今天和明天天气；缺少城市先询问。"},
            browser=new {type="string",description="仅用于 browser_search 或 open_url，填写用户指定的浏览器",@enum=catalog.Value.browserAliases.Keys.ToArray()},
            after_success=new {type="boolean",description="本步仅在此前步骤成功后执行"},minutes=new {type="integer",minimum=1,maximum=10080,description="仅 remind_add 使用"}},
            required=new[]{"id","value"},additionalProperties=false};
        var paramsSpec=new {type="object",properties=new {actions=new {type="array",items=items}},required=new[]{"actions"},additionalProperties=false};
        var function=new {name="desktop",description="按顺序执行已请求的本机操作",parameters=paramsSpec};
        string prompt=catalog.Value.prompt+catalog.Value.reminderPlannerHint+" 本地日期时间 "+DateTimeOffset.Now.ToString("yyyy-MM-dd HH:mm zzz",System.Globalization.CultureInfo.InvariantCulture)+"。当前系统 Windows。历史消息仅供理解指代，只执行本条用户消息要求的操作。";
        var request=new Dictionary<string,object>{{"model",config.Model.Trim()},{"messages",Messages(prompt,input,history)},
            {"tools",new[]{new {type="function",function=function}}}
        };
        if(!probe)request["stream"]=true;
        bool command=!probe&&Intent("command",input).Success&&!Intent("explanation",input).Success;
        var reply=await Send(config,endpoint,request,token,probe,command?null:progress).ConfigureAwait(false);
        if(!command||reply.Actions!=null||!Intent("claimed",reply.Text).Success)return reply;
        token.ThrowIfCancellationRequested();
        request["messages"]=Messages(prompt+catalog.Value.actionRetryHint,input,history);
        reply=await Send(config,endpoint,request,token,false,null).ConfigureAwait(false);
        if(reply.Actions==null&&Intent("claimed",reply.Text).Success)throw new InvalidDataException("模型没有提交可执行的操作，这次没有执行。");
        return reply;
    }
    internal static async Task<string> Summarize(AgentSettings config,string question,object sources,CancellationToken token,IProgress<string> progress){
        return await SummarizeWithHistory(config,question,sources,token,progress,new List<string[]>());
    }
    internal static async Task<string> SummarizeWithHistory(AgentSettings config,string question,object sources,CancellationToken token,IProgress<string> progress,List<string[]> history){
        var response=await ReviewSources(config,question,"",sources,false,token,progress,history).ConfigureAwait(false);
        if(response.Actions!=null||string.IsNullOrWhiteSpace(response.Text))throw new InvalidDataException("未能整理搜索资料。");
        return response.Text;
    }
    internal static async Task<AgentReply> ReviewSources(AgentSettings config,string question,string query,object sources,bool allowLookup,CancellationToken token,IProgress<string> progress,List<string[]> history){
        var input=new JavaScriptSerializer().Serialize(new {question=question,query=query,localDate=DateTime.Now.ToString("yyyy-MM-dd"),sources=sources});
        var request=new Dictionary<string,object>{{"model",config.Model.Trim()},{"stream",true},
            {"messages",Messages(catalog.Value.webAnswerPrompt+(allowLookup?catalog.Value.reviewPrompt:" 本次检索已结束，仅按实际证据回答，并指出仍无法确认的关键信息。"),input,history)}};
        if(allowLookup)request["tools"]=new[]{catalog.Value.researchTool};
        try{return await Send(config,config.Endpoint(),request,token,false,progress,allowLookup).ConfigureAwait(false);}
        catch(InvalidOperationException error){
            if(!allowLookup||!error.Message.StartsWith("API 返回 HTTP 400",StringComparison.Ordinal))throw;
        }
        token.ThrowIfCancellationRequested();
        return await ReviewSources(config,question,query,sources,false,token,progress,history).ConfigureAwait(false);
    }
    static async Task<AgentReply> Send(AgentSettings config,Uri endpoint,Dictionary<string,object> request,CancellationToken token,bool probe,IProgress<string> progress,bool allowLookup=false){
        var json=new JavaScriptSerializer{MaxJsonLength=131072};
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
        using(var client=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false})){
            client.Timeout=TimeSpan.FromSeconds(35);client.MaxResponseContentBufferSize=131072;
            if(!string.IsNullOrWhiteSpace(config.Key))client.DefaultRequestHeaders.Authorization=new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer",config.Key.Trim());
            using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(token))
            using(var post=new HttpRequestMessage(HttpMethod.Post,endpoint)){
                deadline.CancelAfter(TimeSpan.FromSeconds(60));post.Content=new StringContent(json.Serialize(request),Encoding.UTF8,"application/json");
                using(var response=await client.SendAsync(post,HttpCompletionOption.ResponseHeadersRead,deadline.Token).ConfigureAwait(false)){
                    if(!response.IsSuccessStatusCode)throw new InvalidOperationException("API 返回 HTTP "+(int)response.StatusCode+"，请核对地址、模型、密钥和额度。");
                    var type=response.Content.Headers.ContentType;
                    bool events=type!=null && string.Equals(type.MediaType,"text/event-stream",StringComparison.OrdinalIgnoreCase);
                    using(var stream=await response.Content.ReadAsStreamAsync().ConfigureAwait(false))
                    using(deadline.Token.Register(stream.Dispose)){
                        var state=new StreamReply(json,progress);
                        using(var data=new MemoryStream()){
                            byte[] chunk=new byte[4096];int count,total=0;
                            while((count=await stream.ReadAsync(chunk,0,chunk.Length,deadline.Token).ConfigureAwait(false))!=0){
                                total+=count;if(total>(events?2097152:131072))throw new InvalidDataException("模型回复过长。");
                                if(!events){data.Write(chunk,0,count);continue;}
                                for(int n=0;n<count;n++){
                                    if(chunk[n]!=10){data.WriteByte(chunk[n]);continue;}
                                    string line=Encoding.UTF8.GetString(data.GetBuffer(),0,(int)data.Length).TrimEnd('\r');
                                    data.SetLength(0);
                                    if(state.Line(line))return state.Finish(probe,allowLookup);
                                }
                            }
                            if(!events)return Decode(Encoding.UTF8.GetString(data.ToArray()),probe,allowLookup);
                            if(data.Length>0)state.Line(Encoding.UTF8.GetString(data.ToArray()).TrimEnd('\r'));
                            state.Line("");return state.Finish(probe,allowLookup);
                        }
                    }
                }
            }
        }
    }
    sealed class StreamReply {
        readonly JavaScriptSerializer json;
        readonly IProgress<string> progress;
        readonly StringBuilder eventData=new StringBuilder(),text=new StringBuilder();
        readonly SortedDictionary<int,StringBuilder[]> calls=new SortedDictionary<int,StringBuilder[]>();
        readonly System.Diagnostics.Stopwatch clock=System.Diagnostics.Stopwatch.StartNew();
        string finish;
        bool done;
        internal StreamReply(JavaScriptSerializer json,IProgress<string> progress){this.json=json;this.progress=progress;}
        internal bool Line(string line){
            if(line.StartsWith("data:",StringComparison.Ordinal)){
                if(eventData.Length>0)eventData.Append('\n');
                eventData.Append(line.Substring(5).TrimStart(' '));return false;
            }
            if(line.Length!=0||eventData.Length==0)return false;
            string payload=eventData.ToString();eventData.Clear();
            if(payload=="[DONE]"){done=true;return true;}
            var packet=(Dictionary<string,object>)json.DeserializeObject(payload);
            object value;if(packet.ContainsKey("error")||!packet.TryGetValue("choices",out value))throw new InvalidDataException("模型流式回复出错。");
            var choices=(object[])value;if(choices.Length==0)return false;
            var choice=(Dictionary<string,object>)choices[0];
            if(choice.TryGetValue("finish_reason",out value)&&value is string)finish=(string)value;
            if(!choice.TryGetValue("delta",out value)||value==null)return false;
            var delta=(Dictionary<string,object>)value;
            if(delta.TryGetValue("content",out value)&&value is string && ((string)value).Length>0){
                bool first=text.Length==0;text.Append((string)value);
                if(text.Length>65536)throw new InvalidDataException("模型回复过长。");
                if(progress!=null&&(first||clock.ElapsedMilliseconds>=45)){progress.Report(text.ToString());clock.Restart();}
            }
            if(delta.TryGetValue("tool_calls",out value)&&value!=null){
                foreach(Dictionary<string,object> call in (object[])value){
                    int index=(int)call["index"];if(index<0||index>=4)throw new InvalidDataException("无法识别工具调用。");
                    StringBuilder[] parts;
                    if(!calls.TryGetValue(index,out parts))calls[index]=parts=new[]{new StringBuilder(),new StringBuilder()};
                    if(call.TryGetValue("type",out value)&&value!=null&&!object.Equals(value,"function"))throw new InvalidDataException("无法识别工具类型。");
                    if(!call.TryGetValue("function",out value)||value==null)continue;
                    var function=(Dictionary<string,object>)value;
                    if(function.TryGetValue("name",out value))parts[0].Append(value as string);
                    if(function.TryGetValue("arguments",out value))parts[1].Append(value as string);
                }
            }
            return false;
        }
        internal AgentReply Finish(bool probe,bool allowLookup){
            if(calls.Count>0?finish!="tool_calls":(!(done||finish=="stop")||finish=="length"||finish=="content_filter"))
                throw new InvalidDataException("回复中断或未完整生成，请重新发送。");
            var functions=calls.Values.Select(p=>new {type="function",function=new {name=p[0].ToString(),arguments=p[1].ToString()}}).ToArray();
            return Decode(json.Serialize(new {choices=new[]{new {message=new {content=text.ToString(),tool_calls=functions}}}}),probe,allowLookup);
        }
    }
    static AgentReply Parse(string body,bool probe){return Decode(body,probe,false);}
    static AgentReply Decode(string body,bool probe,bool allowLookup){
        try{
            var json=new JavaScriptSerializer{MaxJsonLength=131072};
            var root=(Dictionary<string,object>)json.DeserializeObject(body);
            var choice=(Dictionary<string,object>)((object[])root["choices"])[0];
            object reason;
            if(choice.TryGetValue("finish_reason",out reason)&&(object.Equals(reason,"length")||object.Equals(reason,"content_filter")))
                throw new EndOfStreamException("模型没有给出完整回复，本次没有执行操作。");
            var msg=(Dictionary<string,object>)choice["message"];
            object calls;
            if(msg.TryGetValue("tool_calls",out calls) && calls!=null && ((object[])calls).Length>0){
                if(allowLookup){
                    var one=(object[])calls;if(one.Length!=1)throw new FormatException();
                    var call=(Dictionary<string,object>)one[0];var f=(Dictionary<string,object>)call["function"];
                    if(!object.Equals(call["type"],"function")||!object.Equals(f["name"],"lookup_evidence"))throw new FormatException();
                    var args=(Dictionary<string,object>)json.DeserializeObject((string)f["arguments"]);
                    var aspect=(string)args["aspect"];
                    if((args.ContainsKey("focus")&&!(args["focus"] is string))||args.Keys.Any(k=>k!="aspect"&&k!="focus")||!catalog.Value.researchAspects.ContainsKey(aspect))throw new FormatException();
                    return new AgentReply{EvidenceAspect=aspect,EvidenceFocus=args.ContainsKey("focus")?args["focus"] as string:null};
                }
                var ids=new List<DesktopAction>();
                foreach(Dictionary<string,object> call in (object[])calls){
                    var f=(Dictionary<string,object>)call["function"];
                    if(!object.Equals(call["type"],"function")||!object.Equals(f["name"],"desktop"))throw new FormatException();
                    var args=(Dictionary<string,object>)json.DeserializeObject((string)f["arguments"]);
                    if(args.Count!=1)throw new FormatException();
                    foreach(object raw in (object[])args["actions"]){
                        string id=raw as string,value="",browser=null;int minutes=0;bool afterSuccess=false;
                        var step=raw as Dictionary<string,object>;
                        if(step!=null){
                            if(step.Keys.Any(k=>k!="id"&&k!="value"&&k!="minutes"&&k!="browser"&&k!="after_success"))throw new FormatException();
                            id=step["id"] as string;
                            if(step.ContainsKey("value"))value=step["value"] as string;
                            if(step.ContainsKey("after_success")){if(!(step["after_success"] is bool))throw new FormatException();afterSuccess=(bool)step["after_success"];}
                            if(step.ContainsKey("browser")){
                                browser=BrowserId(step["browser"] as string);
                                if(browser==null||(id!="open_url"&&id!="browser_search"&&id!="repeat_browser_search"))throw new FormatException();
                            }
                            if(step.ContainsKey("minutes")){
                                if(id!="remind_add"||!(step["minutes"] is int))throw new FormatException();
                                minutes=(int)step["minutes"];
                            }
                        }
                        if(id==null||value==null||!catalog.Value.actions.ContainsKey(id)||ids.Count>=4)throw new FormatException();
                        value=value.Trim();
                        if(catalog.Value.parameterized.Contains(id)!=(value.Length>0)||value.Length>2048||
                           value.Any(ch=>char.IsControl(ch)&&ch!='\n'&&ch!='\r'&&ch!='\t'))throw new FormatException();
                        if((id=="copy_result"||id=="save_result")&&value!="last_reply"&&(value!="previous_step"||ids.Count==0))throw new FormatException();
                        if(id=="open_url"){
                            Uri u;
                            if(value.Any(char.IsWhiteSpace)||value.Contains("\\")||!Uri.TryCreate(value,UriKind.Absolute,out u)||
                               (u.Scheme!="https"&&u.Scheme!="http")||u.Host.Length==0||u.UserInfo.Length>0)throw new FormatException();
                        }
                        if(id=="remind_add"&&(minutes<1||minutes>10080))throw new FormatException();
                        if(id=="weather"&&value.Length>100)throw new FormatException();
                        if((id=="todo_done"||id=="remind_cancel")&&!System.Text.RegularExpressions.Regex.IsMatch(value,@"^[1-9][0-9]{0,8}$"))throw new FormatException();
                        if(id=="launch_app"&&!System.Text.RegularExpressions.Regex.IsMatch(value,@"\A[\p{L}\p{N} ._()+-]{1,96}\z"))throw new FormatException();
                        if((id=="recall_message"||id=="recall_reply")&&!System.Text.RegularExpressions.Regex.IsMatch(value,@"\A-?[1-9][0-9]{0,8}\z"))throw new FormatException();
                        ids.Add(new DesktopAction{Id=id,Value=value,Minutes=minutes,Browser=browser,AfterSuccess=afterSuccess});
                    }
                }
                if(ids.Count==0||(ids.Any(a=>a.Id=="power")&&ids.Count!=1)||(probe && (ids.Count!=1||ids[0].Id!="time")))throw new FormatException();
                for(int i=0;i+1<ids.Count;i++){
                    string target=ids[i].Id=="launch_app"?BrowserId(ids[i].Value):null;
                    if(target==null)continue;
                    int j=i+1;while(j<ids.Count&&(ids[j].Id=="browser_search"||ids[j].Id=="open_url")&&(ids[j].Browser==null||ids[j].Browser==target)){
                        ids[j].AfterSuccess|=ids[i].AfterSuccess;ids[j++].Browser=target;
                    }
                    if(j>i+1){ids.RemoveAt(i);i--;}
                }
                return new AgentReply{Actions=ids.ToArray()};
            }
            var reply=msg["content"] as string;
            if(probe||string.IsNullOrWhiteSpace(reply))throw new FormatException();
            return new AgentReply{Text=reply.Trim()};
        }catch(EndOfStreamException){throw;}catch(Exception){throw new InvalidDataException("模型返回了无法识别的结果。请使用支持工具调用的 Chat Completions 模型。");}
    }
}
