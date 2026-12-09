using System;
using System.Collections.Generic;
using System.Globalization;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

static class CityWeather {
    static async Task<Dictionary<string,object>> ReadJson(HttpClient http,string url,CancellationToken token){
        using(var res=await http.GetAsync(url,token).ConfigureAwait(false)){
            res.EnsureSuccessStatusCode();
            return new JavaScriptSerializer().Deserialize<Dictionary<string,object>>(await res.Content.ReadAsStringAsync().ConfigureAwait(false));
        }
    }
    static string Number(object n){
        if(n==null)throw new FormatException();
        return Convert.ToDecimal(n,CultureInfo.InvariantCulture).ToString("0.#",CultureInfo.InvariantCulture);
    }
    internal static async Task<string> Read(string city,CancellationToken token){
        using(var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false})){
            http.Timeout=TimeSpan.FromSeconds(10);http.MaxResponseContentBufferSize=65536;
            var geo=await ReadJson(http,"https://geocoding-api.open-meteo.com/v1/search?count=1&language=zh&name="+Uri.EscapeDataString(city),token).ConfigureAwait(false);
            var loc=(Dictionary<string,object>)((System.Collections.IList)geo["results"])[0];
            string lat=Convert.ToString(loc["latitude"],CultureInfo.InvariantCulture),lon=Convert.ToString(loc["longitude"],CultureInfo.InvariantCulture);
            var forecast=await ReadJson(http,"https://api.open-meteo.com/v1/forecast?current=temperature_2m,relative_humidity_2m&daily=temperature_2m_min,temperature_2m_max,precipitation_probability_max&timezone=auto&forecast_days=2&latitude="+Uri.EscapeDataString(lat)+"&longitude="+Uri.EscapeDataString(lon),token).ConfigureAwait(false);
            var current=(Dictionary<string,object>)forecast["current"];var daily=(Dictionary<string,object>)forecast["daily"];
            var lines=new List<string>{loc["name"]+" · "+loc["country"]+"\n当前 "+Number(current["temperature_2m"])+" °C，湿度 "+Number(current["relative_humidity_2m"])+"%"};
            for(int i=0;i<2;i++){
                var lo=(System.Collections.IList)daily["temperature_2m_min"];var hi=(System.Collections.IList)daily["temperature_2m_max"];var rain=(System.Collections.IList)daily["precipitation_probability_max"];
                lines.Add((i==0?"今天":"明天")+" "+Number(lo[i])+"～"+Number(hi[i])+" °C，最高降水概率 "+Number(rain[i])+"%");
            }
            lines.Add("天气数据：Open-Meteo");return string.Join("\n",lines);
        }
    }
}
