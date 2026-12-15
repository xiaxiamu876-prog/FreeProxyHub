package com.dafeiyu.dafei_network;
import android.content.*;
public class BootReceiver extends BroadcastReceiver {
    public void onReceive(Context c, Intent i) {
        // 开机自启需用户在系统里授予自启动权限；这里仅记录，不擅自拉起 VPN（系统要求用户确认）。
        c.getSharedPreferences("dfy",0).edit().putBoolean("booted",true).apply();
    }
}
