package com.mashify.app

import android.content.Context
import android.content.Intent
import android.media.audiofx.DynamicsProcessing
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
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
        // Network state (online / Wi-Fi / metered) and change notifications for the Dart side
        val net = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sur/net")
        net.setMethodCallHandler { call, result ->
            if (call.method == "get") result.success(NetWatch.info(applicationContext))
            else result.notImplemented()
        }
        NetWatch.start(applicationContext) { mainHandler.post { net.invokeMethod("changed", null) } }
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
                    "powerState" -> {
                        try {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            val bm = getSystemService(Context.BATTERY_SERVICE) as android.os.BatteryManager
                            val lv = bm.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
                            result.success(
                                mapOf(
                                    "saver" to pm.isPowerSaveMode,
                                    "charging" to bm.isCharging,
                                    "level" to (if (lv in 0..100) lv else 100),
                                )
                            )
                        } catch (e: Throwable) {
                            result.success(null)
                        }
                    }
                    "artistPhoto" -> {
                        val n = call.argument<String>("name")
                        if (n == null) result.error("ARG", "name missing", null)
                        else run { NewPipeBridge.artistPhoto(n) }
                    }
                    "stableVolume" -> {
                        val session = call.argument<Int>("session")
                        if (session == null) result.error("ARG", "session missing", null)
                        else result.success(StableVolume.apply(session, call.argument<Boolean>("on") == true))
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

/// "Stable volume": a gentle compressor + limiter on the player's audio, so loud and quiet songs end up
/// closer in loudness (an approximation: there is no per-song loudness data to normalize with).
object StableVolume {
    private var effect: DynamicsProcessing? = null
    private var session = -1

    fun apply(sessionId: Int, on: Boolean): Boolean {
        try {
            if (!on) {
                effect?.release()
                effect = null
                session = -1
                return true
            }
            val cur = effect
            if (cur != null && session == sessionId) {
                cur.setEnabled(true)
                return true
            }
            cur?.release()
            val config = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                2,
                false, 0, // pre-EQ
                true, 1, // one compressor band
                false, 0, // post-EQ
                true // limiter
            ).build()
            val e = DynamicsProcessing(0, sessionId, config)
            // above -24 dB: 3:1 compression, +6 dB make-up gain; the limiter catches peaks at -1 dB
            e.setMbcBandAllChannelsTo(
                0,
                DynamicsProcessing.MbcBand(true, 20000f, 15f, 150f, 3f, -24f, 8f, -90f, 1f, 0f, 6f)
            )
            e.setLimiterAllChannelsTo(DynamicsProcessing.Limiter(true, true, 0, 1f, 60f, 10f, -1f, 0f))
            e.setEnabled(true)
            effect = e
            session = sessionId
            return true
        } catch (t: Throwable) {
            effect = null
            session = -1
            return false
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

/// Reports the connection type and changes. Lives outside the activity so it keeps working
/// while music plays in the background.
object NetWatch {
    private var callback: ConnectivityManager.NetworkCallback? = null

    fun info(ctx: Context): Map<String, Any> {
        return try {
            val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val caps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            val online = caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            val wifi = caps != null && (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
            mapOf("online" to online, "wifi" to wifi, "metered" to cm.isActiveNetworkMetered)
        } catch (e: Throwable) {
            mapOf("online" to true, "wifi" to true, "metered" to false)
        }
    }

    @Synchronized
    fun start(ctx: Context, onChange: () -> Unit) {
        try {
            val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            callback?.let { cm.unregisterNetworkCallback(it) }
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) = onChange()
                override fun onLost(network: Network) = onChange()
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = onChange()
            }
            cm.registerDefaultNetworkCallback(cb)
            callback = cb
        } catch (_: Throwable) {
        }
    }
}
