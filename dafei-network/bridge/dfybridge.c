#include <jni.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
typedef int (*start_fn)(const char*, int, const char*);
typedef int (*stop_fn)(void);
typedef int (*delay_fn)(const char*, const char*);
typedef char* (*str_fn)(void);
typedef void (*free_fn)(char*);
static void* handle_for(const char* path){
    void* h = dlopen(path, RTLD_NOW|RTLD_LOCAL);
    return h;
}
JNIEXPORT jint JNICALL Java_com_dafeiyu_dafei_1network_NativeBridge_start(JNIEnv* env, jclass c, jstring lib, jstring cfg, jint fd, jstring home){
    const char* lp=(*env)->GetStringUTFChars(env,lib,0);
    const char* cp=(*env)->GetStringUTFChars(env,cfg,0);
    const char* hp=(*env)->GetStringUTFChars(env,home,0);
    void* h=handle_for(lp); jint r=-2;
    if(h){ start_fn f=(start_fn)dlsym(h,"DfyStart"); if(f) r=f(cp,fd,hp); }
    (*env)->ReleaseStringUTFChars(env,lib,lp);(*env)->ReleaseStringUTFChars(env,cfg,cp);(*env)->ReleaseStringUTFChars(env,home,hp);
    return r;
}
JNIEXPORT jint JNICALL Java_com_dafeiyu_dafei_1network_NativeBridge_stop(JNIEnv* env, jclass c, jstring lib){
    const char* lp=(*env)->GetStringUTFChars(env,lib,0); void* h=handle_for(lp); jint r=-2;
    if(h){ stop_fn f=(stop_fn)dlsym(h,"DfyStop"); if(f) r=f(); }
    (*env)->ReleaseStringUTFChars(env,lib,lp); return r;
}
JNIEXPORT jint JNICALL Java_com_dafeiyu_dafei_1network_NativeBridge_delay(JNIEnv* env, jclass c, jstring lib, jstring name, jstring url){
    const char* lp=(*env)->GetStringUTFChars(env,lib,0);
    const char* np=(*env)->GetStringUTFChars(env,name,0);
    const char* up=(*env)->GetStringUTFChars(env,url,0);
    void* h=handle_for(lp); jint r=-2;
    if(h){ delay_fn f=(delay_fn)dlsym(h,"DfyDelay"); if(f) r=f(np,up); }
    (*env)->ReleaseStringUTFChars(env,lib,lp);(*env)->ReleaseStringUTFChars(env,name,np);(*env)->ReleaseStringUTFChars(env,url,up);
    return r;
}
static jstring call_str(JNIEnv* env, jstring lib, const char* sym){
    const char* lp=(*env)->GetStringUTFChars(env,lib,0); void* h=handle_for(lp); jstring r=(*env)->NewStringUTF(env,"");
    if(h){ str_fn f=(str_fn)dlsym(h,sym); free_fn fr=(free_fn)dlsym(h,"DfyFree");
        if(f){ char* s=f(); if(s){ r=(*env)->NewStringUTF(env,s); if(fr) fr(s);} } }
    (*env)->ReleaseStringUTFChars(env,lib,lp); return r;
}
JNIEXPORT jstring JNICALL Java_com_dafeiyu_dafei_1network_NativeBridge_version(JNIEnv* env, jclass c, jstring lib){ return call_str(env,lib,"DfyVersion"); }
JNIEXPORT jstring JNICALL Java_com_dafeiyu_dafei_1network_NativeBridge_lastError(JNIEnv* env, jclass c, jstring lib){ return call_str(env,lib,"DfyLastError"); }
