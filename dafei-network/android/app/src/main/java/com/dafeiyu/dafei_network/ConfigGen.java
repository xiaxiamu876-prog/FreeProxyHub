package com.dafeiyu.dafei_network;
import android.content.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.*;

public class ConfigGen {
    static String asset(Context c,String name) throws Exception{
        InputStream in=c.getAssets().open(name); ByteArrayOutputStream o=new ByteArrayOutputStream();
        byte[] buf=new byte[8192]; int n; while((n=in.read(buf))>0)o.write(buf,0,n);
        return o.toString("UTF-8");
    }
    /** 配置转换层：同一份订阅/节点 -> Mihomo YAML 或 sing-box JSON（分流规则源 v2.1 共用） */
    public static File writeConfig(Context c,String kernel) throws Exception{
        SharedPreferences p=c.getSharedPreferences("dfy",0);
        String subUrl=p.getString("subUrl",""), nodesYaml=p.getString("nodesYaml",""), nodesJson=p.getString("nodesJson","");
        String out; String fname;
        if("singbox".equals(kernel)){
            out=asset(c,"sing-box.json");
            // 注入解析出的节点 outbounds，替换占位
            if(!nodesJson.isEmpty()){
                out=out.replace("\"node-1-placeholder\"", SubParser.jsonTags(nodesJson));
                out=out.replaceFirst("\\{\\s*\"type\": \"direct\"", nodesJson+",\n    {\"type\": \"direct\"");
            }
            out=out.replace("\"listen_port\": 2080","\"listen_port\": 7890");
            out=applyGroupsSingbox(out,p,nodesJson);
            fname="config-singbox.json";
        }else{
            out=asset(c,"clash.yaml");
            if(!subUrl.isEmpty()) out=out.replace("https://REPLACE-WITH-YOUR-SUBSCRIPTION-LINK",subUrl);
            if(!nodesYaml.isEmpty()){
                // 有本地节点时注入 proxies 并让分组可用（保留 provider 占位会被内核忽略失败，故移除 provider 引用）
                out=out.replace("proxy-providers:","proxies:\n"+nodesYaml+"\nproxy-providers-disabled:");
                out=out.replace("use: [dafeiyu]","proxies: ["+SubParser.yamlNames(nodesYaml)+"]");
            }
            if("全局代理".equals(p.getString("scene",""))||"全局".equals(p.getString("scene",""))) out=out.replace("mode: rule","mode: global");
            out=applyGroupsMihomo(out,p,nodesYaml);
            fname="config-mihomo.yaml";
        }
        File f=new File(c.getFilesDir(),fname);
        try(FileOutputStream o=new FileOutputStream(f)){ o.write(out.getBytes(StandardCharsets.UTF_8)); }
        return f;
    }

    static Map<String,String> groupSel(SharedPreferences p){
        Map<String,String> m=new LinkedHashMap<>();
        String s=p.getString("groupSel","");
        if(s!=null) for(String line:s.split("\n")){ String[] kv=line.split("\t",2); if(kv.length==2&&!kv[1].isEmpty()) m.put(kv[0],kv[1]); }
        String sel=p.getString("selectedNode","");
        if(sel!=null&&!sel.isEmpty()&&!m.containsKey("🚀 节点选择")) m.put("🚀 节点选择",sel);
        // 场景模式真生效：场景覆盖对应分组（写入 selector）
        String scene=p.getString("scene","");
        if(scene==null) scene="";
        switch(scene){
            case "游戏": // 低延迟优先 + 国内直连
                m.put("🎮 游戏平台","自动"); m.put("🇨🇳 国内直连","直连"); break;
            case "AI 工作": // AI 分组固定选中节点（没选则自动）
                m.put("🤖 AI 平台",(sel!=null&&!sel.isEmpty())?sel:"自动"); break;
            case "流媒体":
                m.put("🎬 流媒体","自动"); m.put("📹 YouTube","自动"); break;
            case "省流": // 国内/流媒体直连 + 广告强拦截
                m.put("🇨🇳 国内直连","直连"); m.put("🎬 流媒体","直连");
                m.put("🛑 广告拦截","直连"); break;
            default: break; // 日常智能=默认分流；全局代理走 mode:global
        }
        return m;
    }
    static String q(String s){ return "\""+s.replace("\\","\\\\").replace("\"","\\\"")+"\""; }
    /** 分组选择写入 Mihomo：每组改 select，选中项放 proxies 第一位（selector 默认值）。 */
    static String applyGroupsMihomo(String out,SharedPreferences p,String nodesYaml){
        Map<String,String> sel=groupSel(p); if(sel.isEmpty()) return out;
        List<String> names=new ArrayList<>();
        if(nodesYaml!=null){ Matcher mm=Pattern.compile("name:\\s*\"([^\"]+)\"").matcher(nodesYaml);
            while(mm.find()) if(!names.contains(mm.group(1))) names.add(mm.group(1)); }
        for(Map.Entry<String,String> e:sel.entrySet()){
            String choice=e.getValue();
            String first="直连".equals(choice)?"DIRECT":("自动".equals(choice)?"♻️ 自动选择":choice);
            List<String> list=new ArrayList<>(); list.add(first);
            if(!"♻️ 自动选择".equals(e.getKey())&&!list.contains("♻️ 自动选择")) list.add("♻️ 自动选择");
            for(String n:names) if(!list.contains(n)) list.add(n);
            if(!list.contains("DIRECT")) list.add("DIRECT");
            StringBuilder sb=new StringBuilder();
            for(String x:list){ if(sb.length()>0)sb.append(", "); sb.append(q(x)); }
            Pattern pat=Pattern.compile("(- name: "+Pattern.quote(q(e.getKey()))+"\\n    type: )\\w+\\n(?:    proxies: \\[[^\\]]*\\]\\n)?(?:    use: \\[[^\\]]*\\]\\n)?");
            Matcher m=pat.matcher(out);
            if(m.find()) out=m.replaceFirst(Matcher.quoteReplacement(m.group(1)+"select\n    proxies: ["+sb+"]\n"));
        }
        return out;
    }
    /** 分组选择写入 sing-box：selector 的 default + outbounds 补齐节点 tag。 */
    static String applyGroupsSingbox(String out,SharedPreferences p,String nodesJson){
        Map<String,String> sel=groupSel(p); if(sel.isEmpty()) return out;
        Map<String,String> tag=new HashMap<>();
        String[][] pairs={{"🚀 节点选择","proxy"},{"🤖 AI 平台","ai"},{"📹 YouTube","youtube"},{"🎬 流媒体","streaming"},
          {"📲 Telegram","telegram"},{"🐦 社交媒体","social"},{"📢 Google","google"},{"🐱 GitHub","dev"},
          {"🎮 游戏平台","game"},{"💰 加密货币","crypto"},{"🍎 苹果服务","apple"},{"Ⓜ️ 微软服务","microsoft"},
          {"🛒 国外购物","shopping"},{"🌍 国外网站","world"},{"🇨🇳 国内直连","cn"}};
        for(String[] pr:pairs) tag.put(pr[0],pr[1]);
        List<String> tags=new ArrayList<>();
        if(nodesJson!=null){ Matcher mm=Pattern.compile("\"tag\"\\s*:\\s*\"([^\"]+)\"").matcher(nodesJson);
            while(mm.find()) if(!tags.contains(mm.group(1))) tags.add(mm.group(1)); }
        for(Map.Entry<String,String> e:sel.entrySet()){
            String choice=e.getValue();
            String def="直连".equals(choice)?"direct":("自动".equals(choice)?"auto":choice);
            if("♻️ 自动选择".equals(e.getKey())){
                // urltest 组：指定节点/直连时只保留该出站，自动则不动
                if(!"自动".equals(choice)){
                    Pattern pat=Pattern.compile("(\"tag\": \"auto\",\\s*\"outbounds\": \\[)[^\\]]*(\\])");
                    Matcher m=pat.matcher(out);
                    if(m.find()) out=m.replaceFirst(Matcher.quoteReplacement(m.group(1)+"\n        "+q(def)+"\n      "+m.group(2)));
                }
                continue;
            }
            String tg=tag.get(e.getKey()); if(tg==null) continue; // 广告拦截/漏网之鱼 sing-box 由规则固定
            StringBuilder sb=new StringBuilder("\"auto\", \"direct\"");
            for(String x:tags) sb.append(", ").append(q(x));
            Pattern pat=Pattern.compile("(\"tag\": "+Pattern.quote(q(tg))+",\\s*\"outbounds\": \\[)[^\\]]*(\\],\\s*\"default\": )\"[^\"]*\"");
            Matcher m=pat.matcher(out);
            if(m.find()) out=m.replaceFirst(Matcher.quoteReplacement(m.group(1)+sb+m.group(2)+q(def)));
        }
        return out;
    }
}
