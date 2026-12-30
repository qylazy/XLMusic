package com.xinglanzhenke.xl_music

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ContentUris
import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.AdaptiveIconDrawable
import android.graphics.drawable.Drawable
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.KeyEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.filters.SdkSuppress
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewFeature
import com.ryanheise.audioservice.AudioService
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.ByteArrayOutputStream
import java.lang.reflect.Proxy
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Runs only against the disposable .probe application. All fixtures are
 * synthetic. Never connect to an installed streaming app or use an account. */
@RunWith(AndroidJUnit4::class)
class AndroidIntegrationTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context: Context get() = instrumentation.targetContext

    @Test fun qqResumeKeepsTheSameAttemptWithoutRefreshingAnUnscannedCode() {
        val entry = Uri.parse(AccountSite.sites.getValue("qq").destination("login"))
        val page = entry.buildUpon().encodedPath("/oauth2.0/show").build()
        val flow = QqLoginReturn(entry, true)
        assertFalse(flow.resume())
        flow.pause()
        assertNull(flow.next(page, true))
        assertTrue(flow.resume())
        assertFalse(flow.resume())
        for (url in listOf("https://example.org/oauth2.0/login_jump",
            "http://graph.qq.com/oauth2.0/login_jump", "https://graph.qq.com/oauth2.0/login_jump_more")) {
            flow.observe(Uri.parse(url))
            assertNull(flow.next(page, false))
        }
        flow.pause()
        flow.observe(Uri.parse("https://graph.qq.com/oauth2.0/login_jump?from_ptlogin=1"))
        assertNull(flow.next(page, false))
        assertTrue(flow.resume())
        assertEquals(entry, flow.next(page, false))
        assertNull(flow.next(page, false))
        assertNull(flow.next(Uri.parse("https://example.org/oauth2.0/show"), true))
        assertEquals(entry, flow.next(page, true))
    }

    @Test fun qqOfficialCallbackRecoversLandingAndVerifiesOnlyCanonicalProfile() {
        val site = AccountSite.sites.getValue("qq")
        val entry = Uri.parse(site.destination("login"))
        val flow = QqLoginReturn(entry, true)
        val root = Uri.parse("https://y.qq.com/")
        val profile = Uri.parse(site.destination("library"))
        flow.observe(Uri.parse("https://y.qq.com/portal/wx_redirect.html.extra"))
        assertNull(flow.next(root, false))
        flow.observe(Uri.parse("https://y.qq.com/portal/wx_redirect.html?login_type=1"))
        assertNull(flow.next(profile, false))
        assertEquals(profile, flow.next(Uri.parse(profile.toString() + "?from=login"), false))
        assertNull(flow.next(root, true))
    }

    @Test fun qqContinuationKeepsStateAndRejectsAnUnrelatedReply() {
        val state = "1".repeat(32)
        val redirect = "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F"
        val page = Uri.parse("https://graph.qq.com/oauth2.0/show").buildUpon()
            .appendQueryParameter("client_id", "100497308").appendQueryParameter("scope", "get_user_info")
            .appendQueryParameter("response_type", "code").appendQueryParameter("state", state)
            .appendQueryParameter("redirect_uri", redirect).build()
        val approval = QqApproval(MethodCall("authorize", mapOf("state" to state, "attempt" to "2".repeat(32),
            "page" to page.toString(), "cookies" to emptyList<Any>(), "ui" to "00000000-0000-4000-8000-000000000000")))
        val flow = QqLoginReturn(page, false)
        val next = requireNotNull(flow.next(page, true))
        assertEquals("/oauth2.0/authorize", next.path)
        assertEquals(page.encodedQuery, next.encodedQuery)
        val callback = Uri.parse(redirect + "&state=" + state + "&code=" + "a".repeat(32))
        assertTrue(approval.isCallback(callback))
        assertNull(approval.callbackError(callback))
        assertEquals("invalid_callback", approval.callbackError(Uri.parse(callback.toString() + "&state=" + state)))
        assertEquals("invalid_callback", approval.callbackError(Uri.parse(redirect + "&state=other&code=" + "a".repeat(32))))
        assertNull(flow.next(callback, true))
    }

    @Test fun qqResumeReceivesValidatedCallbackAndDismissesTheActualDialog() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) return
        val activity = instrumentation.startActivitySync(
            requireNotNull(context.packageManager.getLaunchIntentForPackage(context.packageName))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        val state = "1".repeat(32)
        val redirect = "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F"
        val page = Uri.parse("https://graph.qq.com/oauth2.0/show").buildUpon()
            .appendQueryParameter("client_id", "100497308").appendQueryParameter("scope", "get_user_info")
            .appendQueryParameter("response_type", "code").appendQueryParameter("state", state)
            .appendQueryParameter("redirect_uri", redirect).build()
        val callback = redirect + "&state=" + state + "&code=" + "a".repeat(32)
        val ready = java.util.concurrent.CountDownLatch(1)
        val replies = LinkedBlockingQueue<String>()
        lateinit var browser: AccountBrowser
        lateinit var web: android.webkit.WebView
        try {
            instrumentation.runOnMainSync {
                browser = AccountBrowser(context, { _, _ -> }, { host ->
                    object : android.webkit.WebView(host) {
                        override fun loadUrl(url: String) {
                            settings.blockNetworkLoads = true
                            loadDataWithBaseURL(url, "<html><body>Offline QQ test</body></html>", "text/html", "utf-8", null)
                            postVisualStateCallback(1, object : VisualStateCallback() {
                                override fun onComplete(requestId: Long) { ready.countDown() }
                            })
                        }
                    }.also { web = it }
                }) { activity }
                browser.consent(MethodCall("authorize", mapOf("state" to state, "attempt" to "2".repeat(32),
                    "page" to page.toString(), "cookies" to emptyList<Any>(), "ui" to "00000000-0000-4000-8000-000000000000")),
                    object : MethodChannel.Result {
                        override fun success(value: Any?) { replies.offer(value?.toString() ?: "closed") }
                        override fun error(code: String, message: String?, details: Any?) { replies.offer(code) }
                        override fun notImplemented() { replies.offer("unsupported") }
                    })
            }
            assertTrue(ready.await(8, TimeUnit.SECONDS))
            instrumentation.runOnMainSync {
                assertTrue(browser.showing)
                browser.pauseLogin()
                browser.resumeLogin()
                web.evaluateJavascript("location.replace(" + org.json.JSONObject.quote(callback) + ")", null)
            }
            assertEquals(callback, replies.poll(8, TimeUnit.SECONDS))
            instrumentation.runOnMainSync {
                assertFalse(browser.showing)
                browser.resumeLogin()
                assertTrue(replies.isEmpty())
            }
        } finally {
            instrumentation.runOnMainSync { browser.detach(); activity.finish() }
        }
    }

    @Test fun qqCaptureIsExplicitTemporaryAndBoundToTheCurrentLoginPage() {
        lateinit var window: android.view.Window
        lateinit var bar: QqScanBar
        fun isProtected() = window.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_SECURE != 0
        instrumentation.runOnMainSync {
            window = requireNotNull(android.app.Dialog(context, android.R.style.Theme_Material_Light_NoActionBar).window)
            var current = Uri.parse("https://graph.qq.com/oauth2.0/show?test=1")
            var launches = 0
            bar = QqScanBar(window, true, { current }) {
                assertTrue(isProtected())
                launches++
                true
            }
            val actions = bar.getChildAt(1) as android.widget.LinearLayout
            val toggle = actions.getChildAt(0)
            assertTrue(isProtected())
            for (bad in listOf("https://example.org/", "http://graph.qq.com/oauth2.0/show",
                "https://y.qq.com/portal/wx_redirect.html", "https://y.qq.com/n/ryqq_v2/profile")) {
                bar.navigate(Uri.parse(bad))
                assertEquals(View.GONE, bar.visibility)
                toggle.performClick()
                assertTrue(isProtected())
            }
            bar.navigate(current)
            assertEquals(View.VISIBLE, bar.visibility)
            toggle.performClick()
            assertFalse(isProtected())
            bar.syncPage(current)
            assertFalse(isProtected())
            current = Uri.parse("https://graph.qq.com/oauth2.0/show?test=2")
            bar.syncPage(current)
            assertTrue(isProtected())
            toggle.performClick()
            actions.getChildAt(1).performClick()
            assertEquals(1, launches)
            assertTrue(isProtected())
            toggle.performClick()
            bar.protect()
            assertTrue(isProtected())
            current = Uri.parse("https://graph.qq.com/oauth2.0/authorize")
            toggle.performClick()
            assertTrue(isProtected())
            bar.navigate(current)
            toggle.performClick()
            assertFalse(isProtected())
            bar.navigate(null)
            assertTrue(isProtected())
            bar.navigate(current)
            toggle.performClick()
            assertFalse(isProtected())
        }
        // Exercise the real main-thread timer with no active account or WebView.
        android.os.SystemClock.sleep(31_000)
        instrumentation.runOnMainSync { assertTrue(isProtected()) }
    }

    @Before fun isolated() {
        assertEquals("com.xinglanzhenke.xl_music.probe", context.packageName)
    }

    @Test fun separateTransportKeysDoNotTogglePlayback() {
        val actions = mutableListOf<String>()
        val type = AudioService.ServiceListener::class.java
        val listener = Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { _, method, args ->
            actions.add(if (method.name == "onClick") args[0].toString() else method.name)
            null
        } as AudioService.ServiceListener
        var failure: Throwable? = null
        instrumentation.runOnMainSync {
            failure = runCatching {
                val callback = AudioService().MediaSessionCallback()
                AudioService.init(listener)
                try {
                    for (key in listOf(
                        KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PLAY,
                        KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.KEYCODE_MEDIA_PAUSE,
                        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_HEADSETHOOK,
                        KeyEvent.KEYCODE_MEDIA_NEXT, KeyEvent.KEYCODE_MEDIA_PREVIOUS,
                        AudioService.KEYCODE_BYPASS_PLAY, AudioService.KEYCODE_BYPASS_PAUSE,
                    )) {
                        for (action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
                            callback.onMediaButtonEvent(Intent(Intent.ACTION_MEDIA_BUTTON)
                                .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(action, key)))
                        }
                    }
                } finally {
                    AudioService.init(null)
                }
            }.exceptionOrNull()
        }
        failure?.let { throw it }
        assertEquals(listOf("onPlay", "onPlay", "onPause", "onPause",
            "media", "media", "next", "previous", "onPlay", "onPause"), actions)
    }

    @Test fun launcherIconAndSplashInflateAtTheDeviceApiLevel() {
        fun checkImage(drawable: Drawable) {
            val bitmap = Bitmap.createBitmap(160, 160, Bitmap.Config.ARGB_8888)
            try {
                drawable.setBounds(0, 0, 160, 160)
                drawable.draw(Canvas(bitmap))
                val pixels = IntArray(160 * 160)
                bitmap.getPixels(pixels, 0, 160, 0, 0, 160, 160)
                assertTrue(pixels.any { it ushr 24 != 0 })
                assertTrue(pixels.any { it != pixels.first() })
            } finally {
                bitmap.recycle()
            }
        }
        val icon = context.packageManager.getApplicationIcon(context.packageName)
        checkImage(icon)
        if (Build.VERSION.SDK_INT >= 26) {
            assertTrue(icon is AdaptiveIconDrawable)
            if (Build.VERSION.SDK_INT >= 33) checkImage(requireNotNull((icon as AdaptiveIconDrawable).monochrome))
        }
        checkImage(requireNotNull(context.getDrawable(R.drawable.launch_background)))
    }

    @Test fun rescanRetainsReadableFoldersAndReportsInterruptedOnes() {
        val trees = linkedSetOf("revoked", "music", "sd", "cloud", "podcasts")
        val seen = mutableListOf<String>()
        val failed = scanMusicFolders(trees) {
            when (it) {
                "revoked" -> throw SecurityException()
                "sd" -> throw java.io.IOException()
                "cloud" -> throw IllegalArgumentException()
                else -> seen.add(it)
            }
        }
        assertEquals(setOf("revoked", "sd", "cloud"), failed)
        assertEquals(listOf("music", "podcasts"), seen)
        assertTrue(scanMusicFolders(trees) {}.isEmpty())
        assertTrue(runCatching { scanMusicFolders(trees) { throw IllegalStateException() } }
            .exceptionOrNull() is IllegalStateException)
    }

    @Test fun tokenSpacesAreIndependent() {
        val store = CredentialStore(context)
        fun call(type: String, op: String, data: String? = null) =
            store.handle(MethodCall(type + op, mapOf(
                "provider" to if (type == "secret") "spotify" else "openai",
                "value" to data,
            )))
        val token = "github_pat_" + "M".repeat(34)
        fun update(op: String) = store.updateToken(MethodCall(op + "Credential", mapOf("token" to token)))
        try {
            call("secret", "Write", "fake-music")
            call("aiSecret", "Write", "fake-ai")
            update("write")
            assertEquals(token, update("read"))
            assertEquals("fake-music", call("secret", "Read"))
            assertEquals("fake-ai", call("aiSecret", "Read"))
            update("delete")
            assertNull(update("read"))
            assertEquals("fake-ai", call("aiSecret", "Read"))
        } finally {
            update("delete")
            call("secret", "Delete")
            call("aiSecret", "Delete")
        }
    }

    @Test @SdkSuppress(minSdkVersion = 29)
    fun loginImageRemovalKeepsEditedAndRenamedPhotos() {
        val images = LoginImages(context)
        val store = context.getSharedPreferences("login-images", Context.MODE_PRIVATE)
        val resolver = context.contentResolver
        val volume = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val bitmap = Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888)
        val bytes = ByteArrayOutputStream().use {
            bitmap.eraseColor(android.graphics.Color.BLUE)
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
            it.toByteArray() + byteArrayOf(0)
        }
        bitmap.recycle()
        val own = mutableMapOf<String, Uri>()
        fun exists(uri: Uri): Boolean {
            val key = arrayOf(ContentUris.parseId(uri).toString())
            return resolver.query(volume, arrayOf("_id"), "_id = ?", key, null)!!.use { it.count > 0 }
        }
        fun add(): Uri {
            val before = store.all.keys.toSet()
            assertTrue(images.save("kugou", bytes))
            val receipt = (store.all.keys - before).single()
            val uri = ContentUris.withAppendedId(volume, receipt.substringAfter('/').toLong())
            own[receipt] = uri
            return uri
        }
        try {
            val edited = add()
            val renamed = add()
            val original = add()
            val alreadyRemoved = add()
            assertEquals(1, resolver.delete(alreadyRemoved, null, null))
            val changed = bytes.copyOf().apply { set(lastIndex, 1) }
            resolver.openOutputStream(edited, "wt")!!.use { it.write(changed) }
            val fields = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "moved-${System.nanoTime()}.png")
            }
            assertEquals(1, resolver.update(renamed, fields, null, null))
            assertEquals(1, images.clean("kugou"))
            assertArrayEquals(changed, resolver.openInputStream(edited)!!.use { it.readBytes() })
            assertArrayEquals(bytes, resolver.openInputStream(renamed)!!.use { it.readBytes() })
            assertFalse(exists(original))
            assertFalse(exists(alreadyRemoved))
            assertFalse(images.counts().containsKey("kugou"))
            assertEquals(0, images.clean("kugou"))
        } finally {
            for ((receipt, uri) in own) {
                if (exists(uri)) resolver.delete(uri, null, null)
                store.edit().remove(receipt).commit()
            }
        }
    }

    @Test fun qrHandoffIsScopedToTheFiveSupportedScanners() {
        val targets = mapOf(
            ("netease" to "app") to "com.netease.cloudmusic",
            ("qq" to "qq") to "com.tencent.mobileqq",
            ("qq" to "wechat") to "com.tencent.mm",
            ("soda" to "douyin") to "com.ss.android.ugc.aweme",
            ("kugou" to "kugou") to "com.kugou.android",
        )
        for ((pair, target) in targets) {
            // Exercise resolution without touching or impersonating an installed app.
            val intent = requireNotNull(AccountSite.scannerIntent(pair.first, pair.second) {
                assertEquals(target, it)
                Intent(Intent.ACTION_MAIN, Uri.parse("https://example.invalid/fixture"))
                    .setComponent(ComponentName(it, "$it.Launcher"))
                    .putExtra("fixture", "omit").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            assertEquals(target, intent.component?.packageName)
            assertEquals(Intent.ACTION_MAIN, intent.action)
            assertTrue(intent.hasCategory(Intent.CATEGORY_LAUNCHER))
            assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK, intent.flags)
            assertNull(intent.data)
            assertNull(intent.extras)
            assertNull(intent.clipData)
            assertNull(AccountSite.scannerIntent(pair.first, pair.second) { null })
            assertNull(AccountSite.scannerIntent(pair.first, pair.second) {
                Intent().setComponent(ComponentName(context, MainActivity::class.java))
            })
        }
        var attempted = false
        for ((provider, method) in listOf("qq" to "douyin", "other" to "app", "qq" to null)) {
            assertNull(AccountSite.scannerIntent(provider, method) { attempted = true; null })
        }
        assertFalse(attempted)
    }

    @Test fun publicSongsAreScopedToOfficialMusicApps() {
        val song = requireNotNull(AccountSite.catalogSongIntent("apple", "12345", "cn"))
        assertEquals("com.apple.android.music", song.`package`)
        assertEquals("https://music.apple.com/cn/song/12345", song.dataString)
        assertNull(song.extras)
        for ((provider, pkg) in mapOf("qq" to "com.tencent.qqmusic",
                "kugou" to "com.kugou.android", "netease" to "com.netease.cloudmusic")) {
            val launch = requireNotNull(AccountSite.catalogSongIntent(provider, "123", null))
            assertEquals(pkg, launch.`package`)
            assertEquals("https", launch.data?.scheme)
            assertEquals(launch.dataString, AccountSite.sites.getValue(provider).destination(launch.dataString!!))
            assertNull(AccountSite.catalogSongIntent(provider, "123?ref=login", null))
            assertNull(AccountSite.catalogSongIntent(provider, "123", "us"))
        }
        assertNull(AccountSite.catalogSongIntent("apple", "123", "en/../cn"))
        assertNull(AccountSite.catalogSongIntent("apple", "p.1234", "cn"))
        assertNull(AccountSite.catalogSongIntent("apple", "0", "cn"))
        assertNull(AccountSite.catalogSongIntent("apple", "1", null))
        assertNull(AccountSite.catalogSongIntent("other", "123", null))
    }

    @Test fun externalLoginsAndWebProfilesStaySeparated() {
        val host = MusicHost()
        fun spotify(redirect: String) = Uri.parse("https://accounts.spotify.com/authorize")
            .buildUpon().appendQueryParameter("redirect_uri", redirect).build()
        val valid = spotify("http://127.0.0.1:43491/callback")
        assertTrue(host.approvedExternal(valid, false))
        assertFalse(host.approvedExternal(valid, true))
        assertFalse(host.approvedExternal(spotify("http://example.org:43491/callback"), false))
        assertFalse(host.approvedExternal(spotify("http://127.0.0.1:43491/callback/other"), false))
        assertTrue(host.approvedExternal(Uri.parse("https://auth.openai.com/api/accounts/authorize")
            .buildUpon().appendQueryParameter("redirect_uri", "http://127.0.0.1:1455/auth/callback").build(), true))
        for ((provider, site) in AccountSite.sites) {
            assertTrue(provider.isNotBlank())
            assertTrue(site.allows(Uri.parse(site.destination("login"))))
            assertTrue(site.allows(Uri.parse(site.destination("library"))))
            assertFalse(site.allows(Uri.parse("https://example.org/")))
        }
        instrumentation.runOnMainSync {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
                val store = ProfileStore.getInstance()
                val first = store.getOrCreateProfile("XL_first_test")
                val other = store.getOrCreateProfile("XL_second_test")
                val origin = "https://example.invalid/"
                first.cookieManager.setCookie(origin, "xl_fixture=first; Secure; Path=/")
                assertTrue(first.cookieManager.getCookie(origin).orEmpty().contains("xl_fixture=first"))
                assertFalse(other.cookieManager.getCookie(origin).orEmpty().contains("xl_fixture=first"))
                first.cookieManager.removeAllCookies(null)
            } else {
                val browser = AccountBrowser(context, { _, _ -> fail("unexpected event") }) {
                    error("Old WebView must not open a shared page")
                }
                for (provider in AccountSite.sites.keys) {
                    val result = Reply()
                    browser.handle(MethodCall("webOpen", mapOf("provider" to provider,
                        "destination" to "login")), result)
                    assertEquals("web_runtime_missing", result.failure)
                    assertFalse(browser.showing)
                }
            }
        }
    }

    @Test fun updateProviderSharesOnlyTheUpdateDirectory() {
        val authority = context.packageName + ".updates"
        val apk = File(context.cacheDir, "signed-updates/candidate.apk")
        val file = FileProvider.getUriForFile(context, authority, apk)
        assertEquals("content", file.scheme)
        assertEquals(authority, file.authority)
        assertThrows(IllegalArgumentException::class.java) {
            FileProvider.getUriForFile(context, authority, File(context.noBackupFilesDir, "private"))
        }
        assertThrows(IllegalArgumentException::class.java) {
            FileProvider.getUriForFile(context, authority, File(context.cacheDir, "covers/local"))
        }
    }

    @Test fun onlyAnAuthenticatedUpgradeHasInstallableIdentity() {
        val update = File(context.filesDir, "upgrade-test.apk")
        assertTrue("Missing next-version fixture", update.isFile)
        AndroidUpdates.verifyPackage(context, update, "0.6.0", 20)
        assertThrows(IllegalArgumentException::class.java) {
            AndroidUpdates.verifyPackage(context, update, "0.6.1", 20)
        }
        assertThrows(IllegalArgumentException::class.java) {
            AndroidUpdates.verifyPackage(context, update, "0.6.0", 21)
        }
        // The installed package has the same signer but is not newer.
        val running = File(context.applicationInfo.sourceDir)
        assertThrows(IllegalArgumentException::class.java) {
            AndroidUpdates.verifyPackage(context, running, "0.5.1", 19)
        }
        // The instrumentation APK is a different package.
        val other = File(instrumentation.context.applicationInfo.sourceDir)
        assertThrows(IllegalArgumentException::class.java) {
            AndroidUpdates.verifyPackage(context, other, "0.6.0", 20)
        }
    }

    private class Reply : MethodChannel.Result {
        var data: Any? = null
        var failure: String? = null
        override fun success(value: Any?) { data = value }
        override fun error(code: String, message: String?, details: Any?) { failure = code }
        override fun notImplemented() { failure = "unimplemented" }
    }

    @Test fun overlayReaderActionsRespectStateAndTouchThrough() {
        // No overlay permission or accessibility service is needed to exercise
        // Android's actual accessibility node and action dispatch.
        val actions = mutableListOf<String>()
        var failure: Throwable? = null
        instrumentation.runOnMainSync {
            failure = runCatching {
                val host = View(context)
                var state = OverlayAccessibility.State("Fixture", "Artist", "Verse", false, true, true)
                fun setup(island: Boolean) {
                    host.accessibilityDelegate = OverlayAccessibility(
                        island, { state }, { actions.add("expand") }, { actions.add(it) },
                    )
                }
                setup(true)
                val info = host.createAccessibilityNodeInfo()
                assertTrue(info.contentDescription.toString().contains("Verse"))
                assertTrue(info.actionList.any { it.id == R.id.overlay_toggle_playback &&
                    it.label == context.getString(R.string.overlay_pause) })
                for (id in listOf(AccessibilityNodeInfo.ACTION_CLICK, R.id.overlay_track_previous,
                    R.id.overlay_toggle_playback, R.id.overlay_track_next)) {
                    assertTrue(host.performAccessibilityAction(id, null))
                }
                state = state.copy(playing = false)
                setup(false)
                val lyrics = host.createAccessibilityNodeInfo()
                assertTrue(lyrics.actionList.any { it.id == AccessibilityNodeInfo.ACTION_CLICK &&
                    it.label == context.getString(R.string.overlay_play) })
                assertTrue(host.performAccessibilityAction(AccessibilityNodeInfo.ACTION_CLICK, null))
                assertFalse(host.performAccessibilityAction(R.id.overlay_track_next, null))
                state = state.copy(enabled = false)
                assertFalse(host.performAccessibilityAction(AccessibilityNodeInfo.ACTION_CLICK, null))
            }.exceptionOrNull()
        }
        failure?.let { throw it }
        assertEquals(listOf("expand", "previous", "toggle", "next", "toggle"), actions)
    }

    @Test fun linkedPlayerUpdatesFollowSessionChangesOnlyWhileVisible() {
        assertEquals("com.apple.android.music", PlayerAccess.target("apple"))
        assertEquals("com.spotify.music", PlayerAccess.target("spotify"))
        assertNull(PlayerAccess.target("com.spotify.music"))
        assertNull(PlayerAccess.target("netease"))
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val events = LinkedBlockingQueue<String>()
        val updates = LinkedPlayerUpdates(context)
        val output = object : EventChannel.EventSink {
            override fun success(value: Any?) {
                val fields = value as? Map<*, *>
                val track = fields?.get("track") as? Map<*, *>
                events.add(if (fields == null) "none" else "${fields["state"]} ${track?.get("name")}")
            }
            override fun error(code: String, message: String?, details: Any?) { events.add(code) }
            override fun endOfStream() { events.add("end") }
        }
        val player = MediaSession(context, "XLTestLive")
        fun track(title: String) = player.setMetadata(MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title).build())
        fun state(code: Int, position: Long) = player.setPlaybackState(
            PlaybackState.Builder().setState(code, position, 1f).build(),
        )
        try {
            track("A")
            state(PlaybackState.STATE_PLAYING, 10)
            player.isActive = true
            instrumentation.runOnMainSync { updates.onListen("other", output) }
            assertEquals("unsupported", events.poll(3, TimeUnit.SECONDS))
            instrumentation.runOnMainSync { updates.observe(context.packageName, output) }
            assertEquals("playing A", events.poll(3, TimeUnit.SECONDS))
            state(PlaybackState.STATE_PLAYING, 900)
            track("B")
            assertEquals("playing B", events.poll(3, TimeUnit.SECONDS))
            state(PlaybackState.STATE_PAUSED, 920)
            assertEquals("paused B", events.poll(3, TimeUnit.SECONDS))
            instrumentation.runOnMainSync { updates.setVisible(false) }
            track("C")
            assertNull(events.poll(150, TimeUnit.MILLISECONDS))
            instrumentation.runOnMainSync { updates.setVisible(true) }
            assertEquals("paused C", events.poll(3, TimeUnit.SECONDS))
            player.isActive = false
            assertEquals("none", events.poll(3, TimeUnit.SECONDS))
            player.isActive = true
            assertEquals("paused C", events.poll(3, TimeUnit.SECONDS))
            instrumentation.runOnMainSync { updates.onCancel(null) }
            track("D")
            assertNull(events.poll(150, TimeUnit.MILLISECONDS))
        } finally {
            instrumentation.runOnMainSync { updates.onCancel(null) }
            player.release()
        }
    }

    @Test fun mediaControlsUseTheSelectedSession() {
        assertTrue(PlayerAccess.granted(context))
        val actions = LinkedBlockingQueue<String>()
        val media = MediaSession(context, "XLTest")
        try {
            media.setCallback(object : MediaSession.Callback() {
                override fun onPlay() { actions.add("play") }
                override fun onPause() { actions.add("pause") }
                override fun onSkipToNext() { actions.add("next") }
                override fun onSkipToPrevious() { actions.add("previous") }
            }, Handler(Looper.getMainLooper()))
            media.setMetadata(MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, "Test tone")
                .putString(MediaMetadata.METADATA_KEY_ARTIST, "XLMusic")
                .putLong(MediaMetadata.METADATA_KEY_DURATION, 120000L).build())
            media.setPlaybackState(PlaybackState.Builder().setState(PlaybackState.STATE_PLAYING, 0L, 1f)
                .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                    PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS).build())
            media.isActive = true
            val controller = requireNotNull(PlayerAccess.activePlayer(context, context.packageName))
            val answer = Reply()
            PlayerAccess.command(controller, "desktopStatus", answer)
            val snapshot = answer.data as Map<*, *>
            assertEquals("playing", snapshot["state"])
            assertEquals(false, snapshot["library"])
            val track = snapshot["track"] as Map<*, *>
            assertEquals("Test tone", track["name"])
            assertEquals("XLMusic", track["subtitle"])
            assertEquals(120000L, track["durationMs"])
            for ((command, event) in listOf("Pause" to "pause", "Resume" to "play",
                "Next" to "next", "Previous" to "previous")) {
                val result = Reply()
                PlayerAccess.command(controller, "desktop$command", result)
                assertEquals(true, result.data)
                assertEquals(event, actions.poll(3, TimeUnit.SECONDS))
            }
            val denied = Reply()
            PlayerAccess.handle(context, MethodCall("desktopStatus", mapOf("provider" to "test")), denied)
            assertEquals("unsupported", denied.failure)
        } finally {
            media.release()
        }
    }
}
