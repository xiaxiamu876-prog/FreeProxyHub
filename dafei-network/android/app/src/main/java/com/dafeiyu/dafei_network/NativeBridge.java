package com.dafeiyu.dafei_network;
public class NativeBridge {
    static { System.loadLibrary("dfybridge"); }
    public static native int start(String libPath, String configPath, int tunFd, String homeDir);
    public static native int stop(String libPath);
    public static native int delay(String libPath, String name, String url);
    public static native String version(String libPath);
    public static native String lastError(String libPath);
}
