package com.xinglanzhenke.xl_music

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.service.media.MediaBrowserService
import android.view.WindowManager
import androidx.core.net.toUri
import com.ryanheise.audioservice.AudioService
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.util.concurrent.Executors

internal class MusicHost : FlutterPlugin, ActivityAware, PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener {
    private lateinit var context: Context
    private var binding: ActivityPluginBinding? = null
    private val activity get() = binding?.activity ?: error("activity unavailable")
    private val storage = Executors.newSingleThreadExecutor()
    private val documentsIo = Executors.newSingleThreadExecutor()
    private val channels = mutableListOf<MethodChannel>()
    private lateinit var documents: AndroidDocuments
    private lateinit var playerEvents: EventChannel
    private lateinit var playerUpdates: LinkedPlayerUpdates
    private lateinit var credentials: CredentialStore
    private lateinit var updates: AndroidUpdates
    private lateinit var overlays: LyricsOverlay
    private lateinit var browser: AccountBrowser
    private var permissionResult: MethodChannel.Result? = null
    private val trackHandler = Handler(Looper.getMainLooper())
    private val clearReminder = Runnable {
        context.getSystemService(NotificationManager::class.java).cancel(trackNotice)
    }
    private var qrWindowDefaults: Pair<Float, Boolean>? = null
    private var foreground = true
    private var accountHandoff = false
    private var qrScreens = 0
    // MPV's event callbacks live in the audio engine, not the activity. If the
    // last activity disappears while paused, audio_service normally destroys
    // that engine even though the native player is still alive. Keep the
    // in-process service bound for the engine's lifetime. This never starts
    // foreground playback, acquires a wake lock, or raises process priority.
    private val audioConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, service: IBinder) = Unit
        override fun onServiceDisconnected(name: ComponentName) = Unit
    }
    private var audioBound = false

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        context = engine.applicationContext
        audioBound = context.bindService(
            Intent(context, AudioService::class.java).setAction(MediaBrowserService.SERVICE_INTERFACE),
            audioConnection,
            Context.BIND_AUTO_CREATE or Context.BIND_WAIVE_PRIORITY,
        )
        credentials = CredentialStore(context)
        fun bind(name: String, action: (MethodCall, MethodChannel.Result) -> Unit): MethodChannel {
            val channel = MethodChannel(engine.binaryMessenger, "com.xinglanzhenke.xlmusic/$name")
            channels.add(channel)
            channel.setMethodCallHandler { call, result ->
                try {
                    action(call, result)
                } catch (_: SecurityException) {
                    result.error("forbidden", "请检查应用权限", null)
                } catch (_: IllegalArgumentException) {
                    result.error("invalid_arguments", "请求参数无效", null)
                } catch (_: Exception) {
                    result.error("unavailable", "当前设备无法执行此操作", null)
                }
            }
            return channel
        }
        val library = bind("library") { call, result -> documents.handle(activity, call, result) }
        documents = AndroidDocuments(context, documentsIo, library)
        val accountChannel = bind("accounts", ::accounts)
        browser = AccountBrowser(context, accountChannel::invokeMethod) { activity }
        bind("qq-consent") { call, result -> browser.consent(call, result) }
        val lyrics = bind("desktop-lyrics") { call, result -> overlays.handle(call, result) }
        overlays = LyricsOverlay(context, lyrics)
        updates = AndroidUpdates(context) { binding?.activity }
        bind("updates") { call, result ->
            when (call.method) {
                "available" -> result.success(true)
                "openCredentialPage" -> {
                    val uri = "https://github.com/settings/personal-access-tokens/new?name=XLMusic+Updates&target_name=qylazy&contents=read".toUri()
                    if (open(Intent(Intent.ACTION_VIEW, uri))) result.success(true)
                    else result.error("unavailable", "请检查浏览器", null)
                }
                "readCredential", "writeCredential", "deleteCredential" -> storage.execute {
                    try {
                        result.success(credentials.updateToken(call))
                    } catch (_: Exception) {
                        result.error("storage", "无法读写更新凭据", null)
                    }
                }
                "install" -> updates.install(call, result)
                else -> result.notImplemented()
            }
        }
        bind("mobile", ::mobile)
        playerUpdates = LinkedPlayerUpdates(context)
        playerEvents = EventChannel(engine.binaryMessenger, "com.xinglanzhenke.xlmusic/linked-player")
        playerEvents.setStreamHandler(playerUpdates)
    }

    private fun accounts(call: MethodCall, result: MethodChannel.Result) {
        when {
            call.method.startsWith("secret") || call.method.startsWith("aiSecret") -> {
                storage.execute {
                    try {
                        result.success(credentials.handle(call))
                    } catch (_: Exception) {
                        result.error("storage", "无法读写本机加密存储", null)
                    }
                }
            }
            call.method == "openExternal" || call.method == "aiOpenExternal" -> {
                val uri = requireNotNull(call.argument<String>("url")).toUri()
                require(approvedExternal(uri, call.method == "aiOpenExternal"))
                if (open(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))) {
                    accountHandoff = uri.host == "accounts.spotify.com" || uri.host == "auth.openai.com"
                    result.success(true)
                } else {
                    result.error("unavailable", "未找到可打开授权页的浏览器", null)
                }
            }
            call.method.startsWith("desktop") -> PlayerAccess.handle(context, call, result)
            call.method == "openSodaClient" -> {
                if (launch("com.luna.music")) result.success(true)
                else result.error("not_found", "未找到汽水音乐客户端", null)
            }
            call.method == "appleStatus" -> result.success("unavailable")
            call.method.startsWith("apple") ->
                result.error("unsupported", "可连接 Apple Music 播放器或从官网同步", null)
            else -> browser.handle(call, result)
        }
    }

    internal fun approvedExternal(uri: Uri, ai: Boolean): Boolean {
        if (uri.scheme != "https" || uri.encodedAuthority != uri.host ||
            uri.fragment != null || uri.toString().contains('\\')) return false
        val path = uri.encodedPath
        if (ai && uri.host == "chatgpt.com") return path == "/settings/usage" && uri.query == null
        if (!ai && uri.host == "developer.spotify.com") return path == "/dashboard" && uri.query == null
        if (!ai && uri.host == "www.spotify.com") return path == "/account/apps/" && uri.query == null
        if (if (ai) uri.host != "auth.openai.com" || path != "/api/accounts/authorize"
            else uri.host != "accounts.spotify.com" || path != "/authorize") return false
        val redirect = uri.getQueryParameters("redirect_uri").singleOrNull()?.toUri() ?: return false
        return redirect.scheme == "http" && redirect.encodedAuthority == "127.0.0.1:${redirect.port}" &&
            redirect.port in 1..65535 && redirect.query == null && redirect.fragment == null &&
            redirect.encodedPath == if (ai) "/auth/callback" else "/callback"
    }

    private fun mobile(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "qrScreen" -> {
                // Cover overlapping sheet transitions without restoring a
                // sensitive preview when an older route finishes dismissing.
                val entering = call.argument<Boolean>("enabled") == true
                qrScreens = if (entering) qrScreens + 1 else maxOf(0, qrScreens - 1)
                updateAccountPreview()
                syncOverlayVisibility()
                result.success(true)
            }
            "qrLight" -> result.success(qrLight(call.argument<Boolean>("enabled") == true))
            "workerPath" -> result.success(File(context.applicationInfo.nativeLibraryDir, "libxl_source_worker.so").path)
            "saveQr", "exportLog", "pickPlugin", "loginImageCounts", "cleanLoginImages" ->
                documents.handle(activity, call, result)
            "openCatalogSong" -> {
                val intent = AccountSite.catalogSongIntent(
                    call.argument("provider"), call.argument("id"), call.argument("region"),
                )
                result.success(intent != null && open(intent))
            }
            "openPlayerApp" -> {
                val target = PlayerAccess.target(call.argument("provider"))
                result.success(target != null && launch(target))
            }
            "openAuthApp" -> {
                val intent = AccountSite.scannerIntent(
                    call.argument("provider"), call.argument("method"), context.packageManager::getLaunchIntentForPackage,
                )
                val launched = intent != null && open(intent)
                if (launched) accountHandoff = true
                result.success(launched)
            }
            "mediaAccess" -> result.success(PlayerAccess.granted(context))
            "requestMediaAccess" -> {
                val detail = Build.VERSION.SDK_INT >= 30 && open(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                        .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                            ComponentName(context, PlayerAccess::class.java).flattenToString()),
                )
                result.success(detail || open(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)))
            }
            "overlayAccess" -> result.success(Settings.canDrawOverlays(context))
            "requestOverlayAccess" -> result.success(
                open(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, packageUri())) ||
                    open(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)),
            )
            "resetOverlay" -> { overlays.resetPositions(); result.success(true) }
            "appSettings" -> result.success(open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri())))
            "batteryExempt" -> result.success(
                context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName),
            )
            "batterySettings" -> result.success(
                open(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) ||
                    open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri())),
            )
            "releases" -> result.success(open(Intent(Intent.ACTION_VIEW, "https://github.com/qylazy/XLMusic/releases/latest".toUri())))
            "notifierAccess" -> result.success(trackNotificationsAllowed())
            "notificationSettings" -> result.success(openNotificationSettings())
            "notifier" -> {
                if (Build.VERSION.SDK_INT >= 33 &&
                    context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                    if (permissionResult != null) return result.success(false)
                    permissionResult = result
                    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), notificationCode)
                } else result.success(trackNotificationsAllowed())
            }
            "notifyTrack" -> {
                notifyTrack(call.argument<String>("title").orEmpty(), call.argument<String>("artist").orEmpty())
                result.success(null)
            }
            "proxyPort" -> {
                val proxy = context.getSystemService(ConnectivityManager::class.java).defaultProxy
                val applicable = proxy != null && proxy.host == "127.0.0.1" && proxy.port in 1..65535 &&
                    proxy.pacFileUrl == Uri.EMPTY && proxy.exclusionList.isEmpty()
                result.success(if (applicable) proxy?.port else null)
            }
            else -> result.notImplemented()
        }
    }

    fun protectLogin() = browser.pauseLogin()
    fun resumeLogin() = browser.resumeLogin()

    fun setForeground(visible: Boolean) {
        if (foreground == visible && (!visible || !accountHandoff)) return
        foreground = visible
        playerUpdates.setVisible(visible)
        if (visible) accountHandoff = false
        syncOverlayVisibility()
    }

    // An Android scanner may ignore touches obscured by another window.
    // Suppress our own overlays only for login and explicit app handoffs.
    private fun syncOverlayVisibility() = overlays.setForeground(
        foreground || qrScreens > 0 || accountHandoff || browser.showing,
    )

    private fun updateAccountPreview() {
        if (Build.VERSION.SDK_INT >= 33) {
            binding?.activity?.setRecentsScreenshotEnabled(qrScreens == 0)
        }
    }

    private fun packageUri() = Uri.fromParts("package", context.packageName, null)
    private fun launch(packageName: String): Boolean {
        val intent = runCatching { context.packageManager.getLaunchIntentForPackage(packageName) }
            .getOrNull() ?: return false
        if (intent.component?.packageName != packageName) return false
        return open(intent)
    }
    private fun open(intent: Intent) = runCatching { activity.startActivity(intent); true }.getOrDefault(false)

    private fun trackNotificationsAllowed(): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() && (Build.VERSION.SDK_INT < 26 ||
            manager.getNotificationChannel(trackChannel)?.importance != NotificationManager.IMPORTANCE_NONE)
    }

    private fun openNotificationSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (manager.areNotificationsEnabled() && manager.getNotificationChannel(trackChannel) != null &&
                open(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, trackChannel))) return true
            if (open(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))) return true
        }
        return open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri()))
    }

    @Suppress("DEPRECATION")
    private fun notifyTrack(title: String, artist: String) {
        if (title.isBlank() || !trackNotificationsAllowed()) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val label = if (context.resources.configuration.locales[0].language == "zh") "切歌提醒" else "Track changes"
            val channel = NotificationChannel(trackChannel, label, NotificationManager.IMPORTANCE_LOW)
            channel.setSound(null, null)
            manager.createNotificationChannel(channel)
            Notification.Builder(context, trackChannel).setTimeoutAfter(6000)
        } else Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        val pending = PendingIntent.getActivity(
            context, 1, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(trackNotice, builder.setContentIntent(pending)
            .setSmallIcon(R.drawable.ic_music).setContentTitle(title.take(256)).setContentText(artist.take(256))
            .setVisibility(Notification.VISIBILITY_PRIVATE).setAutoCancel(true).build())
        if (Build.VERSION.SDK_INT < 26) {
            trackHandler.removeCallbacks(clearReminder)
            trackHandler.postDelayed(clearReminder, 6000L)
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        updateAccountPreview()
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
    }
    override fun onActivityResult(code: Int, result: Int, data: Intent?) = documents.documents(code, result, data)
    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray): Boolean {
        if (code == notificationCode) {
            permissionResult?.success(grants.firstOrNull() == PackageManager.PERMISSION_GRANTED &&
                trackNotificationsAllowed())
            permissionResult = null
            return true
        }
        return documents.permission(code, grants)
    }
    // Change only this foreground window. No permission to edit the user's
    // display settings and no wake lock survive the QR sheet.
    private fun qrLight(enabled: Boolean): Boolean {
        val window = binding?.activity?.window ?: return false
        val attributes = window.attributes
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (enabled) {
            if (qrWindowDefaults == null) {
                qrWindowDefaults = attributes.screenBrightness to ((attributes.flags and flag) != 0)
            }
            attributes.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL
            attributes.flags = attributes.flags or flag
        } else {
            val (brightness, keepOn) = qrWindowDefaults ?: return true
            attributes.screenBrightness = brightness
            if (!keepOn) attributes.flags = attributes.flags and flag.inv()
            qrWindowDefaults = null
        }
        window.attributes = attributes
        return true
    }

    private fun detach() {
        qrLight(false)
        browser.detach()
        binding?.removeActivityResultListener(this)
        binding?.removeRequestPermissionsResultListener(this)
        binding = null
    }
    override fun onDetachedFromActivity() {
        detach()
        documents.cancel()
        permissionResult?.success(false)
        permissionResult = null
    }
    override fun onDetachedFromActivityForConfigChanges() = detach()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        if (audioBound) {
            context.unbindService(audioConnection)
            audioBound = false
        }
        overlays.close()
        updates.close()
        playerEvents.setStreamHandler(null)
        playerUpdates.onCancel(null)
        browser.detach()
        documents.cancel()
        channels.forEach { it.setMethodCallHandler(null) }
        channels.clear()
        storage.shutdown()
        documentsIo.shutdown()
    }
    private companion object {
        const val notificationCode = 7135
        const val trackChannel = "xlmusic.track"
        const val trackNotice = 7731
    }
}
