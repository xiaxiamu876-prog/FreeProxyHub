package com.dafeiyu.dafei_network;
import android.content.*;
import java.io.*;
import java.nio.charset.StandardCharsets;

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
            fname="config-singbox.json";
        }else{
            out=asset(c,"clash.yaml");
            if(!subUrl.isEmpty()) out=out.replace("https://REPLACE-WITH-YOUR-SUBSCRIPTION-LINK",subUrl);
            if(!nodesYaml.isEmpty()){
                // 有本地节点时注入 proxies 并让分组可用（保留 provider 占位会被内核忽略失败，故移除 provider 引用）
                out=out.replace("proxy-providers:","proxies:\n"+nodesYaml+"\nproxy-providers-disabled:");
                out=out.replace("use: [dafeiyu]","proxies: ["+SubParser.yamlNames(nodesYaml)+"]");
            }
            if("全局".equals(p.getString("scene",""))) out=out.replace("mode: rule","mode: global");
            fname="config-mihomo.yaml";
        }
        File f=new File(c.getFilesDir(),fname);
        try(FileOutputStream o=new FileOutputStream(f)){ o.write(out.getBytes(StandardCharsets.UTF_8)); }
        return f;
    }
}
