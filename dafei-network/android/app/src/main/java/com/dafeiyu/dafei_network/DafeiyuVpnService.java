package com.dafeiyu.dafei_network;
import android.app.*;
import android.content.*;
import android.net.*;
import android.os.*;
import java.io.*;

public class DafeiyuVpnService extends VpnService {
    public static volatile boolean running=false;
    public static volatile String state="未连接"; // 未连接/正在连接/已连接/连接失败
    private ParcelFileDescriptor tun;
    private String libPath;

    public int onStartCommand(Intent intent, int flags, int startId){
        if(intent!=null && "stop".equals(intent.getAction())){ stopVpn(); return START_NOT_STICKY; }
        String kernel=getSharedPreferences("dfy",0).getString("kernel","mihomo");
        libPath=getApplicationInfo().nativeLibraryDir+("singbox".equals(kernel)?"/libsingbox.so":"/libclash.so");
        startForeground(1, notification("正在连接…"));
        state="正在连接";
        new Thread(()->{
            try{
                File cfg=ConfigGen.writeConfig(this,kernel);
                Builder b=new Builder();
                b.setSession("大肥网络").setMtu(9000)
                 .addAddress("172.19.0.1",30)
                 .addRoute("0.0.0.0",0)
                 .addDnsServer("172.19.0.2");
                try{ b.addAddress("fdfe:dcba:9876::1",126); b.addRoute("::",0); }catch(Exception ignored){}
                // 本 App 自身流量不进隧道，避免内核出站回环（protect 回调的等价做法）
                try{ b.addDisallowedApplication(getPackageName()); }catch(Exception ignored){}
                b.setBlocking(false);
                tun=b.establish();
                if(tun==null) throw new IOException("VPN 建立失败（可能被其他 VPN 占用）");
                int fd=tun.detachFd();
                int r=NativeBridge.start(libPath,cfg.getAbsolutePath(),fd,getFilesDir().getAbsolutePath());
                if(r!=0) throw new IOException("内核启动失败: "+NativeBridge.lastError(libPath));
                running=true; state="已连接";
                startWatchdog(libPath);
                NotificationManager nm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
                nm.notify(1,notification("已连接 · "+kernel));
                sendBroadcast(new Intent("com.dafeiyu.STATE"));
            }catch(Exception e){
                state="连接失败"; running=false;
                getSharedPreferences("dfy",0).edit().putString("lastError",String.valueOf(e.getMessage())).apply();
                sendBroadcast(new Intent("com.dafeiyu.STATE"));
                stopSelf();
            }
        }).start();
        return START_STICKY;
    }
    // 节点自愈：每60秒测速，连续3次失败自动重启内核重连
    private void startWatchdog(String lib){
        new Thread(()->{ int fail=0;
            while(running){ try{ Thread.sleep(60000); }catch(Exception e){return;}
                if(!running)break;
                int ms=NativeBridge.delay(lib,"🚀 节点选择","https://www.gstatic.com/generate_204");
                if(ms<0){ fail++; if(fail>=3){ fail=0;
                    try{ NativeBridge.stop(lib); Thread.sleep(1000);
                        String kernel=getSharedPreferences("dfy",0).getString("kernel","mihomo");
                        java.io.File cfg=ConfigGen.writeConfig(this,kernel);
                        Builder b=new Builder(); b.setSession("大肥网络").setMtu(9000)
                            .addAddress("172.19.0.1",30).addRoute("0.0.0.0",0).addDnsServer("172.19.0.2");
                        try{b.addDisallowedApplication(getPackageName());}catch(Exception ignored){}
                        ParcelFileDescriptor t2=b.establish();
                        if(t2!=null) NativeBridge.start(lib,cfg.getAbsolutePath(),t2.detachFd(),getFilesDir().getAbsolutePath());
                    }catch(Exception ignored){}
                } } else fail=0;
            } }).start();
    }
    private Notification notification(String text){
        NotificationManager nm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
        nm.createNotificationChannel(new NotificationChannel("dfy","大肥网络",NotificationManager.IMPORTANCE_LOW));
        return new Notification.Builder(this,"dfy").setContentTitle("大肥网络").setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info).setOngoing(true).build();
    }
    private void stopVpn(){
        try{ if(libPath!=null) NativeBridge.stop(libPath); }catch(Exception ignored){}
        try{ if(tun!=null) tun.close(); }catch(Exception ignored){}
        running=false; state="未连接";
        sendBroadcast(new Intent("com.dafeiyu.STATE"));
        stopForeground(true); stopSelf();
    }
    public void onDestroy(){ if(running) stopVpn(); super.onDestroy(); }
    public void onRevoke(){ stopVpn(); }
}
