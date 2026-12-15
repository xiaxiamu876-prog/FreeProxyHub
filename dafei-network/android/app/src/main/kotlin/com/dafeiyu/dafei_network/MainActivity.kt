package com.dafeiyu.dafei_network

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.net.VpnService
import com.google.zxing.BinaryBitmap
import com.google.zxing.MultiFormatReader
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingResult: MethodChannel.Result? = null
    private var pendingQr: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dafei/kernel")
            .setMethodCallHandler { call, result ->
                val prefs = getSharedPreferences("dfy", 0)
                when (call.method) {
                    "saveNodes" -> {
                        prefs.edit()
                            .putString("nodesYaml", call.argument<String>("yaml") ?: "")
                            .putString("nodesJson", call.argument<String>("json") ?: "")
                            .putString("subUrl", call.argument<String>("subUrl") ?: "")
                            .apply()
                        result.success(true)
                    }
                    "setKernel" -> {
                        prefs.edit().putString("kernel", call.argument<String>("kernel") ?: "mihomo").apply()
                        result.success(true)
                    }
                    "setScene" -> {
                        prefs.edit().putString("scene", call.argument<String>("scene") ?: "").apply()
                        result.success(true)
                    }
                    "setGroups" -> {
                        prefs.edit().putString("groupSel", call.argument<String>("groups") ?: "")
                            .putString("selectedNode", call.argument<String>("selectedNode") ?: "").apply()
                        result.success(true)
                    }
                    "getState" -> result.success(
                        mapOf(
                            "running" to DafeiyuVpnService.running,
                            "state" to DafeiyuVpnService.state,
                            "kernel" to (prefs.getString("kernel", "mihomo") ?: "mihomo"),
                            "lastError" to (prefs.getString("lastError", "") ?: "")
                        )
                    )
                    "version" -> {
                        val kernel = call.argument<String>("kernel") ?: "mihomo"
                        val lib = applicationInfo.nativeLibraryDir +
                            if (kernel == "singbox") "/libsingbox.so" else "/libclash.so"
                        Thread {
                            val v = try { NativeBridge.version(lib) } catch (e: Throwable) { "" }
                            runOnUiThread { result.success(v ?: "") }
                        }.start()
                    }
                    "delay" -> {
                        val kernel = prefs.getString("kernel", "mihomo") ?: "mihomo"
                        val lib = applicationInfo.nativeLibraryDir +
                            if (kernel == "singbox") "/libsingbox.so" else "/libclash.so"
                        Thread {
                            val ms = try {
                                NativeBridge.delay(lib, "🚀 节点选择", "https://www.gstatic.com/generate_204")
                            } catch (e: Throwable) { -1 }
                            runOnUiThread { result.success(ms) }
                        }.start()
                    }
                    "start" -> {
                        val intent = VpnService.prepare(this)
                        if (intent != null) {
                            pendingResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, 1001)
                        } else {
                            startVpn()
                            result.success(true)
                        }
                    }
                    "stop" -> {
                        val i = Intent(this, DafeiyuVpnService::class.java)
                        i.action = "stop"
                        startService(i)
                        result.success(true)
                    }
                    "scanQr" -> {
                        pendingQr = result
                        val i = Intent(Intent.ACTION_GET_CONTENT)
                        i.type = "image/*"
                        @Suppress("DEPRECATION")
                        startActivityForResult(i, 1002)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startVpn() {
        val i = Intent(this, DafeiyuVpnService::class.java)
        startForegroundService(i)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 1002) {
            val uri: Uri? = data?.data
            Thread {
                var text = ""
                try {
                    if (uri != null) {
                        val bmp = contentResolver.openInputStream(uri).use { BitmapFactory.decodeStream(it) }
                        if (bmp != null) {
                            val px = IntArray(bmp.width * bmp.height)
                            bmp.getPixels(px, 0, bmp.width, 0, 0, bmp.width, bmp.height)
                            val src = RGBLuminanceSource(bmp.width, bmp.height, px)
                            text = MultiFormatReader().decode(BinaryBitmap(HybridBinarizer(src))).text ?: ""
                        }
                    }
                } catch (e: Throwable) { text = "" }
                runOnUiThread { pendingQr?.success(text); pendingQr = null }
            }.start()
        }
        if (requestCode == 1001) {
            if (resultCode == Activity.RESULT_OK) {
                startVpn()
                pendingResult?.success(true)
            } else {
                pendingResult?.success(false)
            }
            pendingResult = null
        }
    }
}
