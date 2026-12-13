package com.mashify.app

import android.content.Context
import android.content.Intent
import android.os.PowerManager
import android.net.wifi.WifiManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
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
                    // Network work runs on a background thread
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
                    "appVersion" -> {
                        try {
                            result.success(packageManager.getPackageInfo(packageName, 0).versionName ?: "0.0.0")
                        } catch (e: Throwable) {
                            result.success("0.0.0")
                        }
                    }
                    "isIgnoringBattery" -> result.success(
                        (getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(packageName)
                    )
                    "requestIgnoreBattery" -> {
                        // System dialog for "always allow" so playback isn't stopped in the background
                        try {
                            startActivity(
                                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        } catch (e: Throwable) {
                            result.success(false)
                        }
                    }
                    "setKeepAwake" -> {
                        // Keeps CPU and Wi-Fi awake during playback (prevents background sleep)
                        KeepAlive.set(applicationContext, call.argument<Boolean>("on") == true)
                        result.success(true)
                    }
                    "cacheDir" -> result.success(cacheDir.absolutePath)
                    "canInstall" -> result.success(
                        if (android.os.Build.VERSION.SDK_INT >= 26) packageManager.canRequestPackageInstalls() else true
                    )
                    "openInstallSettings" -> {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("SETTINGS", e.toString(), null)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        try {
                            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", File(path!!))
                            val i = Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("INSTALL", e.toString(), null)
                        }
                    }
                    "pinShortcut" -> {
                        // Shows the system dialog to add the Mashify icon to the home screen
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
                    "captions" -> {
                        val id = call.argument<String>("id")
                        if (id == null) result.error("ARG", "id missing", null)
                        else run { NewPipeBridge.captions(id) }
                    }
                    "search" -> {
                        val q = call.argument<String>("q")
                        if (q == null) result.error("ARG", "q missing", null)
                        else run { NewPipeBridge.search(q, call.argument<Boolean>("music") == true) }
                    }
                    "artistPhoto" -> {
                        val n = call.argument<String>("name")
                        if (n == null) result.error("ARG", "name missing", null)
                        else run { NewPipeBridge.artistPhoto(n) }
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

/// Keeps the CPU and Wi-Fi awake while music plays in the background.
object KeepAlive {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    @Synchronized
    fun set(ctx: Context, on: Boolean) {
        try {
            if (on) {
                if (wake == null) {
                    val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
                    wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Mashify:playback").apply {
                        setReferenceCounted(false)
                    }
                }
                if (wifi == null) {
                    val wm = ctx.getSystemService(Context.WIFI_SERVICE) as WifiManager
                    val mode = if (android.os.Build.VERSION.SDK_INT >= 29)
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
                    wifi = wm.createWifiLock(mode, "Mashify:wifi").apply { setReferenceCounted(false) }
                }
                if (wake?.isHeld != true) wake?.acquire()
                if (wifi?.isHeld != true) wifi?.acquire()
            } else {
                if (wake?.isHeld == true) wake?.release()
                if (wifi?.isHeld == true) wifi?.release()
            }
        } catch (_: Throwable) {
        }
    }
}
