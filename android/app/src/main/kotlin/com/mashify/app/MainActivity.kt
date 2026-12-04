package com.mashify.app

import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sur/newpipe")
            .setMethodCallHandler { call, result ->
                fun run(block: () -> Any?) {
                    // Network kaj background thread e
                    executor.execute {
                        try {
                            val r = block()
                            mainHandler.post { result.success(r) }
                        } catch (e: Throwable) {
                            mainHandler.post { result.error("EXTRACT", e.toString(), null) }
                        }
                    }
                }
                when (call.method) {
                    "audioStreams" -> {
                        val id = call.argument<String>("id")
                        if (id == null) result.error("ARG", "id missing", null)
                        else run { NewPipeBridge.audioStreams(id) }
                    }
                    "pinShortcut" -> {
                        // Home screen e Mashify icon add korar system dialog dekhay
                        try {
                            val ctx = applicationContext
                            if (ShortcutManagerCompat.isRequestPinShortcutSupported(ctx)) {
                                val launch = packageManager.getLaunchIntentForPackage(packageName)
                                    ?.setAction(Intent.ACTION_MAIN)
                                if (launch != null) {
                                    val info = ShortcutInfoCompat.Builder(ctx, "mashify_home")
                                        .setShortLabel("Mashify")
                                        .setIcon(IconCompat.createWithResource(ctx, R.mipmap.ic_launcher))
                                        .setIntent(launch)
                                        .build()
                                    ShortcutManagerCompat.requestPinShortcut(ctx, info, null)
                                }
                            }
                            result.success(true)
                        } catch (e: Throwable) {
                            result.success(false)
                        }
                    }
                    "search" -> {
                        val q = call.argument<String>("q")
                        if (q == null) result.error("ARG", "q missing", null)
                        else run { NewPipeBridge.search(q) }
                    }
                    "searchMore" -> {
                        val t = call.argument<String>("token")
                        if (t == null) result.error("ARG", "token missing", null)
                        else run { NewPipeBridge.searchMore(t) }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
