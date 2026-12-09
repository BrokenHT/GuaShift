using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

// A connection lives only for the operation. Archived replies are paged from disk.
sealed class ChatHistory : IDisposable {
    const string Lib="winsqlite3.dll";
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl,CharSet=CharSet.Unicode)] static extern int sqlite3_open16(string path,out IntPtr db);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl,CharSet=CharSet.Unicode)] static extern int sqlite3_prepare16_v2(IntPtr db,string sql,int length,out IntPtr stmt,IntPtr tail);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl,CharSet=CharSet.Unicode)] static extern int sqlite3_bind_text16(IntPtr stmt,int index,string text,int bytes,IntPtr destructor);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr stmt);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr stmt);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_count(IntPtr stmt);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text16(IntPtr stmt,int index);
    [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_bytes16(IntPtr stmt,int index);
    IntPtr db;
    internal string Current;
    internal ChatHistory(string folder){
        Directory.CreateDirectory(folder);
        try{
            Check(sqlite3_open16(Path.Combine(folder,"chats.sqlite3"),out db));
            Rows("PRAGMA busy_timeout=1200");Rows("PRAGMA cache_size=-256");
            Rows("CREATE TABLE IF NOT EXISTS turns(id INTEGER PRIMARY KEY,chat TEXT NOT NULL,q TEXT NOT NULL,a TEXT NOT NULL,context INTEGER NOT NULL,units INTEGER NOT NULL DEFAULT 0)");
            if(!Rows("PRAGMA table_info(turns)").Any(r=>r[1]=="units")){
                Rows("ALTER TABLE turns ADD COLUMN units INTEGER NOT NULL DEFAULT 0");
            }
            var fields=Rows("PRAGMA table_info(turns)").Select(r=>r[1]).ToList();
            foreach(string column in new[]{"receipt","search_term","search_browser"})
                if(!fields.Contains(column))Rows("ALTER TABLE turns ADD COLUMN "+column+" TEXT");
            Rows("CREATE INDEX IF NOT EXISTS context_turns ON turns(chat,id) WHERE context=1");
            Rows("CREATE INDEX IF NOT EXISTS by_chat ON turns(chat,id)");
            Rows("CREATE TABLE IF NOT EXISTS chat_index(chat TEXT PRIMARY KEY,first_id INTEGER NOT NULL,last_id INTEGER NOT NULL)");
            Rows("CREATE INDEX IF NOT EXISTS recent_chat ON chat_index(last_id DESC)");
            Rows("CREATE TRIGGER IF NOT EXISTS index_turn AFTER INSERT ON turns BEGIN INSERT OR IGNORE INTO chat_index VALUES(new.chat,new.id,new.id); UPDATE chat_index SET last_id=new.id WHERE chat=new.chat; END");
            if(Rows("SELECT 1 FROM chat_index LIMIT 1").Count==0)Rows("INSERT OR IGNORE INTO chat_index SELECT chat,min(id),max(id) FROM turns GROUP BY chat");
            Rows("CREATE TABLE IF NOT EXISTS selected(slot INTEGER PRIMARY KEY,chat TEXT NOT NULL)");
            Rows("INSERT OR IGNORE INTO selected VALUES(1,?)",Guid.NewGuid().ToString("N"));
            Current=Rows("SELECT chat FROM selected WHERE slot=1")[0][0];
        }catch{Dispose();throw;}
    }
    static void Check(int code){if(code!=0)throw new IOException("聊天记录读写失败（"+code+"）");}
    public void Dispose(){if(db!=IntPtr.Zero){sqlite3_close(db);db=IntPtr.Zero;}}
    internal List<string[]> Rows(string sql,params string[] args){
        IntPtr stmt;Check(sqlite3_prepare16_v2(db,sql,-1,out stmt,IntPtr.Zero));
        try{
            for(int i=0;i<args.Length;i++)Check(sqlite3_bind_text16(stmt,i+1,args[i],args[i].Length*2,new IntPtr(-1)));
            int step;var rows=new List<string[]>();
            while((step=sqlite3_step(stmt))==100){
                var row=new string[sqlite3_column_count(stmt)];
                for(int i=0;i<row.Length;i++){
                    IntPtr text=sqlite3_column_text16(stmt,i);
                    row[i]=text==IntPtr.Zero?null:Marshal.PtrToStringUni(text,sqlite3_column_bytes16(stmt,i)/2);
                }
                rows.Add(row);
            }
            if(step!=101)Check(step);
            return rows;
        }finally{sqlite3_finalize(stmt);}
    }
    internal void Select(string id){Rows("UPDATE selected SET chat=? WHERE slot=1",id);Current=id;}
    internal void Delete(string id){
        string next=id==Current?Guid.NewGuid().ToString("N"):Current;
        Rows("BEGIN IMMEDIATE");
        try{
            Rows("DELETE FROM turns WHERE chat=?",id);
            Rows("DELETE FROM chat_index WHERE chat=?",id);
            if(id==Current)Rows("UPDATE selected SET chat=? WHERE slot=1",next);
            Rows("COMMIT");
        }catch{Rows("ROLLBACK");throw;}
        Current=next;
    }
    internal void Append(string question,string answer,bool context){
        Rows("INSERT INTO turns(chat,q,a,context,units) VALUES(?,?,?,?,?)",Current,question,answer,context?"1":"0",(question.Length+answer.Length).ToString(CultureInfo.InvariantCulture));
    }
    internal void AppendOperation(string question,string answer,string receipt,DesktopAction search){
        Rows("INSERT INTO turns(chat,q,a,context,units,receipt,search_term,search_browser) VALUES(?,?,?,1,?,?,?,?)",Current,question,answer,
            (receipt.Length+"本机操作".Length).ToString(CultureInfo.InvariantCulture),receipt,search==null?"":search.Value,search==null?"":search.Browser??"");
    }
    internal DesktopAction LastSearch(string preferred){
        var rows=Rows("SELECT search_term,search_browser FROM (SELECT id,search_term,search_browser FROM turns WHERE chat=? ORDER BY id DESC LIMIT 10) WHERE length(search_term)>0 ORDER BY id DESC LIMIT 1",Current);
        if(rows.Count==0)return null;
        string browser=preferred??rows[0][1];
        return new DesktopAction{Id="browser_search",Value=rows[0][0],Browser=string.IsNullOrEmpty(browser)||browser=="默认浏览器"?null:browser};
    }
    internal string Recall(int index){return RecallTurn(index,false);}
    internal string RecallTurn(int index,bool reply){
        string order=index>0?"ASC":"DESC";
        var rows=Rows("SELECT "+(reply?"a":"q")+" FROM turns WHERE chat=? ORDER BY id "+order+" LIMIT 1 OFFSET ?",Current,(Math.Abs(index)-1).ToString(CultureInfo.InvariantCulture));
        return rows.Count==0?(reply?"当前聊天里还没有这条回复。":"当前聊天里还没有这条用户消息。"):(reply?"我当时回复的是：\n":"你当时输入的是：\n")+rows[0][0];
    }
    internal string LastReceipt(){
        var rows=Rows("SELECT coalesce(receipt,'') FROM turns WHERE chat=? ORDER BY id DESC LIMIT 1",Current);
        return rows.Count==0?null:rows[0][0];
    }
    internal string LastReply(){
        var rows=Rows("SELECT a FROM turns WHERE chat=? ORDER BY id DESC LIMIT 1",Current);
        return rows.Count==0?null:rows[0][0];
    }
    internal int RowCount(string chat){
        var rows=chat==null?Rows("SELECT count(*) FROM chat_index"):Rows("SELECT count(*) FROM turns WHERE chat=?",chat);
        return int.Parse(rows[0][0],CultureInfo.InvariantCulture);
    }
    internal List<string[]> Chats(int offset){
        return Rows("SELECT s.chat,substr(t.q,1,55) FROM chat_index s JOIN turns t ON t.id=s.first_id ORDER BY s.last_id DESC LIMIT 4 OFFSET ?",offset.ToString(CultureInfo.InvariantCulture));
    }
    internal List<string[]> Questions(string id,int offset){
        return Rows("SELECT id,substr(q,1,90) FROM turns WHERE chat=? ORDER BY id DESC LIMIT 4 OFFSET ?",id,offset.ToString(CultureInfo.InvariantCulture));
    }
    internal List<string> Window(out int used){
        used=0;var ids=new List<string>();
        foreach(var row in Rows("SELECT id,units FROM turns WHERE chat=? AND context=1 ORDER BY id DESC LIMIT 10",Current)){
            int size=int.Parse(row[1],CultureInfo.InvariantCulture);
            if(size==0){var legacy=Rows("SELECT substr(q,1,20001),substr(a,1,20001) FROM turns WHERE id=?",row[0])[0];size=legacy[0].Length+legacy[1].Length;}
            if(size>20000-used){
                if(ids.Count==0){ids.Add(row[0]);used=20000;}
                break;
            }
            ids.Add(row[0]);used+=size;
        }
        return ids;
    }
    static string Excerpt(string text,int limit){
        if(text.Length<=limit)return text;
        const string gap="\n〔中间内容已省略〕\n";
        int head=(limit-gap.Length)/2,tail=text.Length-(limit-gap.Length-head);
        if(head>0&&char.IsHighSurrogate(text[head-1]))head--;
        if(tail<text.Length&&char.IsLowSurrogate(text[tail]))tail++;
        return text.Substring(0,head)+gap+text.Substring(tail);
    }
    internal List<string[]> Context(){
        int used;var ids=Window(out used);
        if(ids.Count==0)return new List<string[]>();
        var turns=Rows("SELECT CASE WHEN length(receipt)>0 THEN '本机操作' ELSE q END,coalesce(nullif(receipt,''),a) FROM turns WHERE chat=? AND context=1 AND id>=? AND id<=? ORDER BY id",Current,ids.Last(),ids.First());
        foreach(var turn in turns)if(turn[0].Length+turn[1].Length>20000){
            int askLimit=Math.Min(turn[0].Length,Math.Max(10000,20000-turn[1].Length));
            turn[0]=Excerpt(turn[0],askLimit);turn[1]=Excerpt(turn[1],20000-turn[0].Length);
        }
        return turns;
    }
}
