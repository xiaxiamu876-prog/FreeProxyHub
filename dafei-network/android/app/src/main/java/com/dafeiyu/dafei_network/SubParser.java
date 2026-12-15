package com.dafeiyu.dafei_network;
import android.util.Base64;
import org.json.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.*;

/** 订阅自适应解析：Clash YAML / Base64 / vmess|vless|trojan|ss 链接 / 订阅URL */
public class SubParser {
    public static class Result{ public String yaml="",json="",summary=""; public List<String> names=new ArrayList<>(); }
    public static Result parse(String input) throws Exception{
        String s=input.trim(); Result r=new Result();
        if(s.startsWith("http://")||s.startsWith("https://")){ r.summary="订阅链接"; return r; }
        if(!s.contains("://") && s.matches("[A-Za-z0-9+/=_\\-\\s]+") && s.length()>40){
            try{ s=new String(Base64.decode(s.replaceAll("\\s",""),Base64.DEFAULT),StandardCharsets.UTF_8); }catch(Exception ignored){}
        }
        if(s.contains("proxies:") && !s.contains("://")){
            Matcher m=Pattern.compile("(?m)^\\s*-\\s*name:\\s*[\"']?([^\"'\\n]+)").matcher(s);
            while(m.find()) r.names.add(m.group(1).trim());
            int i=s.indexOf("proxies:");
            r.yaml=s.substring(i+8).split("(?m)^proxy-groups:")[0].trim();
            r.summary="Clash YAML · "+r.names.size()+" 个节点"; return r;
        }
        StringBuilder yaml=new StringBuilder(), json=new StringBuilder();
        for(String line: s.split("\\s+")){
            try{ parseLink(line.trim(),yaml,json,r); }catch(Exception ignored){}
        }
        r.yaml=yaml.toString(); r.json=json.toString();
        r.summary=r.names.size()+" 个节点"; return r;
    }
    static String q(String v){ return "\""+v.replace("\\","\\\\").replace("\"","\\\"")+"\""; }
    static void add(Result r,StringBuilder yaml,StringBuilder json,String name,String y,String j){
        r.names.add(name); yaml.append(y);
        if(json.length()>0)json.append(",\n"); json.append(j);
    }
    static void parseLink(String link,StringBuilder yaml,StringBuilder json,Result r) throws Exception{
        if(link.startsWith("vmess://")){
            JSONObject o=new JSONObject(new String(Base64.decode(link.substring(8),Base64.DEFAULT),StandardCharsets.UTF_8));
            String name=o.optString("ps","vmess"),add=o.getString("add"),port=o.optString("port","443"),id=o.getString("id");
            String net=o.optString("net","tcp"),host=o.optString("host",""),path=o.optString("path","/"),tls=o.optString("tls","");
            String y="  - {name: "+q(name)+", type: vmess, server: "+q(add)+", port: "+port+", uuid: "+q(id)+", alterId: "+o.optInt("aid",0)+", cipher: auto, udp: true, tls: "+("tls".equals(tls))+", network: "+net+", ws-opts: {path: "+q(path)+", headers: {Host: "+q(host)+"}}}\n";
            String j="{\"type\":\"vmess\",\"tag\":"+q(name)+",\"server\":"+q(add)+",\"server_port\":"+port+",\"uuid\":"+q(id)+",\"security\":\"auto\""+("tls".equals(tls)?",\"tls\":{\"enabled\":true,\"server_name\":"+q(host.isEmpty()?add:host)+"}":"")+("ws".equals(net)?",\"transport\":{\"type\":\"ws\",\"path\":"+q(path)+",\"headers\":{\"Host\":"+q(host)+"}}":"")+"}";
            add(r,yaml,json,name,y,j);
        }else if(link.startsWith("vless://")||link.startsWith("trojan://")){
            boolean vless=link.startsWith("vless://");
            URI u=new URI(link); String name=URLDecoder.decode(u.getFragment()==null?(vless?"vless":"trojan"):u.getFragment(),"UTF-8");
            Map<String,String> qs=new HashMap<>();
            if(u.getQuery()!=null) for(String kv:u.getQuery().split("&")){String[] a=kv.split("=",2);qs.put(a[0],a.length>1?URLDecoder.decode(a[1],"UTF-8"):"");}
            String type=qs.getOrDefault("type","tcp"),host=qs.getOrDefault("host",qs.getOrDefault("sni",u.getHost())),path=qs.getOrDefault("path","/");
            boolean tls="tls".equals(qs.get("security"))||"reality".equals(qs.get("security"))||!vless;
            String y="  - {name: "+q(name)+", type: "+(vless?"vless":"trojan")+", server: "+q(u.getHost())+", port: "+u.getPort()
                +(vless?", uuid: "+q(u.getUserInfo()):", password: "+q(URLDecoder.decode(u.getUserInfo(),"UTF-8")))
                +", udp: true, tls: "+tls+", servername: "+q(host)+", network: "+type
                +", ws-opts: {path: "+q(path)+", headers: {Host: "+q(host)+"}}"
                +(qs.containsKey("pbk")?", reality-opts: {public-key: "+q(qs.get("pbk"))+", short-id: "+q(qs.getOrDefault("sid",""))+"}":"")+"}\n";
            String j="{\"type\":\""+(vless?"vless":"trojan")+"\",\"tag\":"+q(name)+",\"server\":"+q(u.getHost())+",\"server_port\":"+u.getPort()
                +(vless?",\"uuid\":"+q(u.getUserInfo()):",\"password\":"+q(URLDecoder.decode(u.getUserInfo(),"UTF-8")))
                +(tls?",\"tls\":{\"enabled\":true,\"server_name\":"+q(host)+(qs.containsKey("pbk")?",\"reality\":{\"enabled\":true,\"public_key\":"+q(qs.get("pbk"))+",\"short_id\":"+q(qs.getOrDefault("sid",""))+"}":"")+"}":"")
                +("ws".equals(type)?",\"transport\":{\"type\":\"ws\",\"path\":"+q(path)+",\"headers\":{\"Host\":"+q(host)+"}}":"")+"}";
            add(r,yaml,json,name,y,j);
        }else if(link.startsWith("ss://")){
            String body=link.substring(5); String name="ss";
            int h=body.indexOf('#'); if(h>=0){name=URLDecoder.decode(body.substring(h+1),"UTF-8");body=body.substring(0,h);}
            int at=body.lastIndexOf('@'); String userinfo,hostport;
            if(at>=0){ userinfo=new String(Base64.decode(body.substring(0,at),Base64.URL_SAFE),StandardCharsets.UTF_8); hostport=body.substring(at+1); }
            else{ String dec=new String(Base64.decode(body,Base64.URL_SAFE),StandardCharsets.UTF_8); int a2=dec.lastIndexOf('@'); userinfo=dec.substring(0,a2); hostport=dec.substring(a2+1); }
            String[] mp=userinfo.split(":",2), hp=hostport.split(":");
            String y="  - {name: "+q(name)+", type: ss, server: "+q(hp[0])+", port: "+hp[1]+", cipher: "+q(mp[0])+", password: "+q(mp[1])+", udp: true}\n";
            String j="{\"type\":\"shadowsocks\",\"tag\":"+q(name)+",\"server\":"+q(hp[0])+",\"server_port\":"+hp[1]+",\"method\":"+q(mp[0])+",\"password\":"+q(mp[1])+"}";
            add(r,yaml,json,name,y,j);
        }
    }
    public static String yamlNames(String yaml){
        List<String> n=new ArrayList<>(); Matcher m=Pattern.compile("name:\\s*\"([^\"]+)\"").matcher(yaml);
        while(m.find())n.add(q(m.group(1))); return String.join(",",n);
    }
    public static String jsonTags(String json){
        List<String> n=new ArrayList<>(); Matcher m=Pattern.compile("\"tag\":\"([^\"]+)\"").matcher(json);
        while(m.find())n.add(q(m.group(1))); return String.join(",",n);
    }
}
