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
}
sealed class AgentReply {
    public string Text;
    public DesktopAction[] Actions;
}
static class PetAgent {
    internal sealed class Catalog {
        public string prompt {get;set;}
        public string browserSearchPattern {get;set;}
        public string help {get;set;}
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
    internal static string ExplicitBrowserQuery(string text){
        var match=System.Text.RegularExpressions.Regex.Match(text,catalog.Value.browserSearchPattern);
        return match.Success?match.Groups[1].Value.Trim():"";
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
            minutes=new {type="integer",minimum=1,maximum=10080,description="仅 remind_add 使用"}},
            required=new[]{"id","value"},additionalProperties=false};
        var paramsSpec=new {type="object",properties=new {actions=new {type="array",items=items}},required=new[]{"actions"},additionalProperties=false};
        var function=new {name="desktop",description="按顺序执行已请求的本机操作",parameters=paramsSpec};
        var request=new Dictionary<string,object>{
            {"model",config.Model.Trim()},{"messages",Messages(catalog.Value.prompt+" 当前系统 Windows。历史消息仅供理解指代，只执行本条用户消息要求的操作。",input,history)},
            {"tools",new[]{new {type="function",function=function}}}
        };
        if(!probe)request["stream"]=true;
        return await Send(config,endpoint,request,token,probe,progress).ConfigureAwait(false);
    }
    internal static async Task<string> Summarize(AgentSettings config,string question,object sources,CancellationToken token,IProgress<string> progress){
        return await SummarizeWithHistory(config,question,sources,token,progress,new List<string[]>());
    }
    internal static async Task<string> SummarizeWithHistory(AgentSettings config,string question,object sources,CancellationToken token,IProgress<string> progress,List<string[]> history){
        var input=new JavaScriptSerializer().Serialize(new {question=question,localDate=DateTime.Now.ToString("yyyy-MM-dd"),sources=sources});
        var request=new Dictionary<string,object>{{"model",config.Model.Trim()},{"stream",true},
            {"messages",Messages(catalog.Value.webAnswerPrompt,input,history)}};
        var response=await Send(config,config.Endpoint(),request,token,false,progress).ConfigureAwait(false);
        if(response.Actions!=null||string.IsNullOrWhiteSpace(response.Text))throw new InvalidDataException("未能整理搜索资料。");
        return response.Text;
    }
    static async Task<AgentReply> Send(AgentSettings config,Uri endpoint,Dictionary<string,object> request,CancellationToken token,bool probe,IProgress<string> progress){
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
                                    if(state.Line(line))return state.Finish(probe);
                                }
                            }
                            if(!events)return Parse(Encoding.UTF8.GetString(data.ToArray()),probe);
                            if(data.Length>0)state.Line(Encoding.UTF8.GetString(data.ToArray()).TrimEnd('\r'));
                            state.Line("");return state.Finish(probe);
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
        internal AgentReply Finish(bool probe){
            if(calls.Count>0?finish!="tool_calls":(!(done||finish=="stop")||finish=="length"||finish=="content_filter"))
                throw new InvalidDataException("回复中断或未完整生成，请重新发送。");
            var functions=calls.Values.Select(p=>new {type="function",function=new {name=p[0].ToString(),arguments=p[1].ToString()}}).ToArray();
            return Parse(json.Serialize(new {choices=new[]{new {message=new {content=text.ToString(),tool_calls=functions}}}}),probe);
        }
    }
    static AgentReply Parse(string body,bool probe){
        try{
            var json=new JavaScriptSerializer{MaxJsonLength=131072};
            var root=(Dictionary<string,object>)json.DeserializeObject(body);
            var choice=(Dictionary<string,object>)((object[])root["choices"])[0];
            var msg=(Dictionary<string,object>)choice["message"];
            object calls;
            if(msg.TryGetValue("tool_calls",out calls) && calls!=null && ((object[])calls).Length>0){
                var ids=new List<DesktopAction>();
                foreach(Dictionary<string,object> call in (object[])calls){
                    var f=(Dictionary<string,object>)call["function"];
                    if(!object.Equals(call["type"],"function")||!object.Equals(f["name"],"desktop"))throw new FormatException();
                    var args=(Dictionary<string,object>)json.DeserializeObject((string)f["arguments"]);
                    if(args.Count!=1)throw new FormatException();
                    foreach(object raw in (object[])args["actions"]){
                        string id=raw as string,value="";int minutes=0;
                        var step=raw as Dictionary<string,object>;
                        if(step!=null){
                            if(step.Keys.Any(k=>k!="id"&&k!="value"&&k!="minutes"))throw new FormatException();
                            id=step["id"] as string;
                            if(step.ContainsKey("value"))value=step["value"] as string;
                            if(step.ContainsKey("minutes")){
                                if(id!="remind_add"||!(step["minutes"] is int))throw new FormatException();
                                minutes=(int)step["minutes"];
                            }
                        }
                        if(id==null||value==null||!catalog.Value.actions.ContainsKey(id)||ids.Count>=4)throw new FormatException();
                        value=value.Trim();
                        if(catalog.Value.parameterized.Contains(id)!=(value.Length>0)||value.Length>2048||
                           value.Any(ch=>char.IsControl(ch)&&ch!='\n'&&ch!='\r'&&ch!='\t'))throw new FormatException();
                        if(id=="open_url"){
                            Uri u;
                            if(value.Any(char.IsWhiteSpace)||value.Contains("\\")||!Uri.TryCreate(value,UriKind.Absolute,out u)||
                               (u.Scheme!="https"&&u.Scheme!="http")||u.Host.Length==0||u.UserInfo.Length>0)throw new FormatException();
                        }
                        if(id=="remind_add"&&(minutes<1||minutes>10080))throw new FormatException();
                        if(id=="weather"&&value.Length>100)throw new FormatException();
                        if((id=="todo_done"||id=="remind_cancel")&&!System.Text.RegularExpressions.Regex.IsMatch(value,@"^[1-9][0-9]{0,8}$"))throw new FormatException();
                        if(id=="launch_app"&&!System.Text.RegularExpressions.Regex.IsMatch(value,@"\A[\p{L}\p{N} ._()+-]{1,96}\z"))throw new FormatException();
                        ids.Add(new DesktopAction{Id=id,Value=value,Minutes=minutes});
                    }
                }
                if(ids.Count==0||(ids.Any(a=>a.Id=="power")&&ids.Count!=1)||(probe && (ids.Count!=1||ids[0].Id!="time")))throw new FormatException();
                return new AgentReply{Actions=ids.ToArray()};
            }
            var reply=msg["content"] as string;
            if(probe||string.IsNullOrWhiteSpace(reply))throw new FormatException();
            return new AgentReply{Text=reply.Trim()};
        }catch(Exception){throw new InvalidDataException("模型返回了无法识别的结果。请使用支持工具调用的 Chat Completions 模型。");}
    }
}
