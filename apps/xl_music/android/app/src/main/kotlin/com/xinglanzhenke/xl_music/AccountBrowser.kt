package com.xinglanzhenke.xl_music

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.WindowInsets
import android.view.WindowManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.net.toUri
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import org.json.JSONArray
import org.json.JSONTokener

/** One isolated official page at a time. Page content can never invoke native
 * methods. The app initiates bounded reads only for the expected origin. */
internal class AccountBrowser(
    private val context: Context,
    private val notifyDart: (String, Map<String, String>) -> Unit,
    private val createWebView: (Activity) -> WebView = { WebView(it) },
    private val activity: () -> Activity,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val reader by lazy { asset("xl_reader.js") }
    private val qqScript by lazy { asset("xl_qq.js") }
    private val verification by lazy { asset("xl_verify.html") }
    private fun asset(name: String) = context.assets.open(name).bufferedReader().use { it.readText() }
    private fun profile(name: String) = "XL_$name"
    private fun multiProfile() = WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
    private var active: Page? = null
    val showing: Boolean get() = active?.visible == true
    private enum class Kind { WEBSITE, QQ_SIGN_IN, QQ_APPROVAL, NETEASE_CHECK }
    private val chinese get() = context.resources.configuration.locales[0].language == "zh"
    private fun t(zh: String, en: String) = if (chinese) zh else en

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val key = requireNotNull(call.argument<String>("provider"))
        val site = AccountSite.sites[key]
        val existing = active?.takeIf { it.provider == key }
        when (call.method) {
            "webClose", "webClear" -> {
                existing?.close()
                if (call.method == "webClear" && site != null && multiProfile()) {
                    // Never delete a different provider's profile.
                    val store = ProfileStore.getInstance()
                    val name = profile(key)
                    try {
                        store.deleteProfile(name)
                    } catch (_: IllegalStateException) {
                        val data = store.getProfile(name)
                        data?.webStorage?.deleteAllData()
                        if (data != null) {
                            data.cookieManager.removeAllCookies { result.success(true) }
                            return
                        }
                    }
                }
                result.success(true)
            }
            "qqWebSignInCancel", "neteaseVerifyCancel" -> {
                if (existing?.attempt != null && existing.attempt == call.argument<String>("attempt")) existing.close()
                result.success(null)
            }
            "webSnapshot" -> {
                if (existing == null) return result.error("web_closed", "请重新打开官网", null)
                existing.snapshot(result)
            }
            "qqLibraryPage", "qqStreamUri", "qqSetFavorite" -> {
                if (key != "qq" || existing == null || existing.owner.isBlank()) {
                    return result.error("web_changed", "请重新连接 QQ 音乐", null)
                }
                existing.query(call, result)
            }
            "webOpen", "webNavigate", "qqWebSignIn", "neteaseVerify" -> {
                if (site == null) return result.error("unsupported", "此平台请使用应用内授权", null)
                val kind = when (call.method) {
                    "qqWebSignIn" -> Kind.QQ_SIGN_IN
                    "neteaseVerify" -> Kind.NETEASE_CHECK
                    else -> Kind.WEBSITE
                }
                if (kind != Kind.WEBSITE) {
                    require(key == (if (kind == Kind.QQ_SIGN_IN) "qq" else "netease"))
                }
                val destination = if (kind == Kind.QQ_SIGN_IN) "login" else call.argument<String>("destination").orEmpty()
                val url = site.destination(destination)
                val next = create(key, site, kind, call, result) ?: return
                if (kind == Kind.NETEASE_CHECK) next.verify()
                else {
                    if (destination.startsWith("https:")) next.selected = url
                    if (kind == Kind.QQ_SIGN_IN) next.login = QqLoginReturn(url.toUri(), true)
                    next.web.loadUrl(url)
                    if (kind == Kind.WEBSITE) result.success(true)
                    else next.waitForProfile()
                }
            }
            else -> result.notImplemented()
        }
    }

    fun consent(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "cancel") {
            val pending = active
            if (pending?.kind == Kind.QQ_APPROVAL && pending.attempt == call.argument<String>("attempt")) {
                pending.close()
            }
            return result.success(null)
        }
        if (call.method != "authorize") return result.notImplemented()
        val data = QqApproval(call)
        val page = create("qq", AccountSite.sites.getValue("qq"), Kind.QQ_APPROVAL, call, result) ?: return
        page.approve(data)
    }

    private fun create(
        key: String, site: AccountSite, kind: Kind, call: MethodCall, result: MethodChannel.Result,
    ): Page? {
        if (!multiProfile()) {
            result.error("web_runtime_missing", "请更新 Android 系统 WebView 以使用独立官网会话", null)
            return null
        }
        if (active?.provider != key) active?.close(notify = true) else active?.close()
        try {
            val page = Page(key, site, kind, call.argument<String>("attempt"))
            active = page
            page.show()
            if (kind != Kind.WEBSITE) {
                page.pending = result
                page.schedule(if (kind == Kind.QQ_SIGN_IN) 176000L else 90000L) {
                    if (page.pending != null) page.close(code = "timeout")
                }
            }
            return page
        } catch (_: Exception) {
            active?.close()
            result.error("web_runtime_failed", "请检查 Android 系统 WebView", null)
            return null
        }
    }

    fun pauseLogin() { active?.pauseLogin() }
    fun resumeLogin() { active?.resumeLogin() }

    fun detach() { active?.close(notify = true) }

    @SuppressLint("SetJavaScriptEnabled")
    private inner class Page(
        val provider: String, val site: AccountSite, val kind: Kind, val attempt: String?,
    ) {
        private val temporary = kind == Kind.QQ_APPROVAL || kind == Kind.NETEASE_CHECK
        private val profileName = profile(if (temporary) "prompt_" + kind.name else provider)
        private val host = activity()
        val web = createWebView(host)
        private val dialog = Dialog(host, android.R.style.Theme_Material_Light_NoActionBar)
        private var sessionCookies: android.webkit.CookieManager? = null
        private var temporaryStorage: android.webkit.WebStorage? = null
        val visible: Boolean get() = dialog.isShowing && dialog.window?.decorView?.visibility == android.view.View.VISIBLE
        private var scanBar: QqScanBar? = null
        fun protectLogin() { scanBar?.protect() }
        var login: QqLoginReturn? = null
        private var checkVersion = 0
        private var lastContinue = -5000L

        fun pauseLogin() {
            protectLogin()
            checkVersion++
            login?.pause()
        }

        fun resumeLogin() {
            if (pending == null || login?.resume() != true) return
            web.onResume()
            checkLogin(false)
        }

        private fun checkLogin(confirmed: Boolean) {
            val flow = login ?: return
            if (!live || pending == null || !visible) return
            val uri = web.url?.toUri() ?: return
            if (finishApproval(uri)) return
            flow.observe(uri)
            val ticket = ++checkVersion
            title.text = t("正在检查授权…", "Checking sign-in…")
            schedule(if (confirmed) 250L else 2200L) {
                if (ticket != checkVersion || pending == null || !visible) return@schedule
                val current = web.url?.toUri() ?: return@schedule
                if (finishApproval(current)) return@schedule
                val now = SystemClock.elapsedRealtime()
                val target = if (!QqLoginReturn.isScanPage(current) || now - lastContinue >= 3000) {
                    flow.next(current, confirmed)
                } else null
                if (target != null) {
                    lastContinue = now
                    protectLogin()
                    web.loadUrl(target.toString())
                } else if (QqLoginReturn.isScanPage(current)) {
                    title.text = t("手机已同意？点右侧已确认", "Approved? Tap Check")
                } else title.text = current.host
            }
        }

        private val title = TextView(host)
        private val views = LinearLayout(host)
        var pending: MethodChannel.Result? = null
        var owner = ""
        var selected = ""
        private var revision = 0
        private var approval: QqApproval? = null
        private var reading = false
        private var response: MethodChannel.Result? = null
        private val live get() = active === this
        private val density = host.resources.displayMetrics.density
        private fun dp(value: Int) = (density * value).toInt()
        private fun button(label: String, clicked: () -> Unit) = TextView(host).apply {
            text = label
            textSize = 15f
            setTextColor(0xff206fdf.toInt())
            gravity = Gravity.CENTER
            minWidth = dp(62)
            setPadding(dp(12), 0, dp(12), 0)
            setOnClickListener { clicked() }
        }
        fun schedule(delay: Long, action: () -> Unit) {
            handler.postAtTime({ if (live) action() }, this, SystemClock.uptimeMillis() + delay)
        }
        fun show() {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
                WebViewCompat.setProfile(web, profileName)
                // Capture only a successfully attached profile. If WebView fails
                // while opening, cleanup must never target the default cookie jar.
                val profile = WebViewCompat.getProfile(web)
                check(profile.name == profileName)
                sessionCookies = profile.cookieManager.also { it.setAcceptThirdPartyCookies(web, true) }
                if (temporary) temporaryStorage = profile.webStorage
            } else {
                throw IllegalStateException("Isolated profiles unavailable")
            }
            web.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowContentAccess = false
                allowFileAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                javaScriptCanOpenWindowsAutomatically = false
                mediaPlaybackRequiresUserGesture = true
                setGeolocationEnabled(false)
                builtInZoomControls = true
                displayZoomControls = false
                useWideViewPort = true
                loadWithOverviewMode = true
                if (!temporary) {
                    // The desktop catalog exposes library rows and keeps the
                    // authentication flow on the reviewed web origins.
                    userAgentString = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 " +
                        "(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
                }
            }
            web.webViewClient = client()
            val bar = LinearLayout(host).apply {
                gravity = Gravity.CENTER_VERTICAL
                setBackgroundColor(0xfff6f8fb.toInt())
                addView(button(t("关闭", "Close")) { close(notify = true) }, -2, -1)
                title.apply {
                    text = site.host
                    setTextColor(0xff171c25.toInt())
                    gravity = Gravity.CENTER
                    textSize = 14f
                    typeface = Typeface.DEFAULT_BOLD
                    maxLines = 1
                    ellipsize = android.text.TextUtils.TruncateAt.MIDDLE
                }
                addView(title, LinearLayout.LayoutParams(0, -1, 1f))
                if (kind == Kind.WEBSITE) {
                    addView(button(t("完成", "Done")) { dialog.hide() }, -2, -1)
                } else if (kind == Kind.QQ_SIGN_IN || kind == Kind.QQ_APPROVAL) {
                    addView(button(t("已确认", "Check")) { checkLogin(true) }, -2, -1)
                } else addView(button(t("重试", "Retry")) { web.reload() }, -2, -1)
            }
            views.orientation = LinearLayout.VERTICAL
            views.setBackgroundColor(Color.WHITE)
            views.addView(bar, -1, dp(52))
            views.addView(web, LinearLayout.LayoutParams(-1, 0, 1f))
            if (kind == Kind.QQ_APPROVAL || kind == Kind.QQ_SIGN_IN) {
                scanBar = QqScanBar(requireNotNull(dialog.window), chinese, {
                    if (live && pending != null && visible) web.url?.toUri() else null
                }) {
                    val intent = AccountSite.scannerIntent("qq", "qq", host.packageManager::getLaunchIntentForPackage)
                    intent != null && runCatching { host.startActivity(intent); true }.getOrDefault(false)
                }.also { views.addView(it, -1, -2) }
            }
            if (Build.VERSION.SDK_INT >= 30) {
                views.setOnApplyWindowInsetsListener { view, insets ->
                    val safe = insets.getInsets(WindowInsets.Type.systemBars() or
                        WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
                    view.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                    WindowInsets.CONSUMED
                }
                dialog.window?.setDecorFitsSystemWindows(false)
            }
            dialog.setContentView(views)
            dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            dialog.setOnCancelListener { close(notify = true) }
            dialog.show()
        }

        // WebView can skip shouldOverrideUrlLoading for POST navigations.
        private fun finishApproval(uri: android.net.Uri): Boolean {
            val request = approval ?: return false
            if (!request.isCallback(uri)) return false
            val error = request.callbackError(uri)
            close(value = if (error == null) uri.toString() else null, code = error)
            return true
        }

        private fun client() = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val uri = request.url
                if (!live) return true
                if (kind == Kind.NETEASE_CHECK) return uri.toString() !in setOf("about:blank", "about:srcdoc")
                if (request.isForMainFrame) protectLogin()
                // QQ Connect can deliver a callback inside its login frame.
                // Ignore unrelated subframes and stale/cross-attempt replies.
                if (!request.isForMainFrame && approval?.isCallback(uri) == true &&
                    view.url?.toUri()?.let(QqLoginReturn::isScanPage) == true) {
                    if (approval?.callbackError(uri) == null) finishApproval(uri)
                    return true
                }
                if (request.isForMainFrame && finishApproval(uri)) return true
                if (!request.isForMainFrame && uri.toString() in setOf("about:blank", "about:srcdoc")) return false
                if (site.allows(uri)) return false
                if (request.isForMainFrame) title.text = t("已阻止站外跳转", "Off-site link blocked")
                return true
            }
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                if (request.isForMainFrame && kind != Kind.NETEASE_CHECK && !site.allows(request.url)) {
                    return WebResourceResponse("text/plain", "UTF-8", ByteArrayInputStream(byteArrayOf()))
                }
                return null
            }
            override fun onLoadResource(view: WebView, url: String) {
                if (!live || login == null || pending == null ||
                    !url.startsWith("https://graph.qq.com/oauth2.0/login_jump")) return
                login?.observe(url.toUri())
                checkLogin(false)
            }
            override fun onPageStarted(view: WebView, url: String, icon: Bitmap?) {
                if (!live) return
                val uri = url.toUri()
                if (finishApproval(uri)) return
                checkVersion++
                login?.observe(uri)
                scanBar?.navigate(uri)
                if (kind != Kind.NETEASE_CHECK && !site.allows(uri)) {
                    view.stopLoading()
                    close(code = "navigation_blocked", notify = true)
                    return
                }
                title.text = if (kind == Kind.NETEASE_CHECK) t("网易云安全验证", "NetEase verification") else uri.host
                invalidate()
            }
            override fun doUpdateVisitedHistory(view: WebView, url: String, reload: Boolean) {
                if (!live) return
                if (view.url == url) {
                    val uri = url.toUri()
                    if (finishApproval(uri)) return
                    login?.observe(uri)
                    scanBar?.syncPage(uri)
                }
                if (temporary) return
                if (lastUrl != url) { lastUrl = url; invalidate() }
            }
            override fun onPageFinished(view: WebView, url: String) {
                if (!live || view.url != url) return
                val uri = url.toUri()
                if (finishApproval(uri)) return
                scanBar?.syncPage(uri)
                login?.observe(uri)
                if (kind == Kind.QQ_SIGN_IN && uri.host == "y.qq.com" &&
                    !AccountSite.qqProfile.matches(url)) checkLogin(false)
                else if (login?.needsContinuation(uri) == true) checkLogin(false)
            }
            override fun onRenderProcessGone(view: WebView, detail: android.webkit.RenderProcessGoneDetail): Boolean {
                if (live) close(code = "web_runtime_failed", notify = true)
                return true
            }
        }
        private var lastUrl = ""
        private fun invalidate() {
            revision++
            owner = ""
            if (!temporary && kind == Kind.WEBSITE || kind == Kind.QQ_SIGN_IN && pending == null) {
                notifyDart("webInvalidated", mapOf("provider" to provider))
            }
        }

        fun close(notify: Boolean = false, value: Any? = null, code: String? = null) {
            if (!live) return
            active = null
            handler.removeCallbacksAndMessages(this)
            scanBar?.navigate(null)
            dialog.dismiss()
            views.removeView(web)
            if (temporary) {
                runCatching { sessionCookies?.removeAllCookies(null) }
                runCatching { temporaryStorage?.deleteAllData() }
            }
            sessionCookies = null
            temporaryStorage = null
            runCatching { web.stopLoading(); web.destroy() }
            response?.error("web_changed", "官网会话已变更", null)
            response = null
            val callback = pending
            pending = null
            if (code == null && (kind != Kind.QQ_SIGN_IN || value != null)) callback?.success(value)
            else callback?.error(code ?: "cancelled", "官网授权已结束", null)
            if (notify && !temporary) notifyDart("webClosed", mapOf("provider" to provider))
        }

        fun approve(data: QqApproval) {
            approval = data
            login = QqLoginReturn(data.page, false)
            val cookies = sessionCookies ?: return close(code = "load_failed")
            fun applyNext(index: Int) {
                if (!live) return
                if (index == data.cookies.size) {
                    web.loadUrl(data.page.toString())
                    return
                }
                cookies.setCookie("https://graph.qq.com/", data.cookies[index]) { ok ->
                    if (ok) applyNext(index + 1) else close(code = "load_failed")
                }
            }
            cookies.removeAllCookies { applyNext(0) }
        }

        fun verify() {
            val ticket = AccountSite.ticket()
            val html = verification.replace("__XL_NONCE__", ticket)
            web.loadDataWithBaseURL("https://xl-verify.invalid/", html, "text/html", "UTF-8", null)
            val deadline = SystemClock.uptimeMillis() + 15000L
            var ready = false
            fun poll() {
                if (!live) return
                web.evaluateJavascript("window['$ticket'] || null") { json ->
                    if (!live) return@evaluateJavascript
                    val data = stringValue(json)
                    when {
                        data == "$ticket|ready" -> ready = true
                        data == "$ticket|unavailable" -> return@evaluateJavascript close(code = "verification_unavailable")
                        data.startsWith("$ticket|verified|") -> {
                            val answer = data.removePrefix("$ticket|verified|")
                            if (answer.length in 1..4096) return@evaluateJavascript close(value = answer)
                        }
                    }
                    if (!ready && SystemClock.uptimeMillis() > deadline) close(code = "verification_unavailable")
                    else schedule(350) { poll() }
                }
            }
            schedule(350) { poll() }
        }

        fun snapshot(result: MethodChannel.Result) {
            val current = web.url.orEmpty()
            if (temporary || !current.startsWith(site.origin + "/")) {
                return result.success(mapOf("xlWebsiteEvidence" to "{\"loading\":true}"))
            }
            val rev = revision
            val args = JSONArray(listOf(provider, current, false, selected)).toString()
            web.evaluateJavascript(
                "(function(site, expected, personalQQ, selectedPlaylist){\n$reader\n}).apply(null, $args)",
            ) { raw ->
                if (!live || rev != revision || web.url != current) {
                    result.error("web_changed", "请在当前官网页面重新同步", null)
                } else if (raw == null || raw.length > 512000 || !raw.startsWith("{")) {
                    result.error("web_snapshot_failed", "无法读取官网页面，请稍后重试", null)
                } else {
                    result.success(mapOf("xlWebsiteEvidence" to raw, "selectedPlaylist" to selected))
                }
            }
        }

        fun waitForProfile() {
            if (!live || pending == null) return
            if (AccountSite.qqProfile.matches(web.url.orEmpty()) && !reading) {
                request("verify", 0, 1, "") { status, key, body ->
                    if (pending == null) return@request
                    if (status == "ok" && key.matches(ownerPattern)) {
                        owner = key
                        dialog.hide()
                        val result = pending
                        pending = null
                        result?.success(mapOf("xlWebsiteEvidence" to body, "verifiedAccountKey" to key))
                    } else {
                        schedule(1250, ::waitForProfile)
                    }
                }
            } else schedule(1100, ::waitForProfile)
        }

        fun query(call: MethodCall, result: MethodChannel.Result) {
            if (reading) return result.error("busy", "正在读取官网曲库", null)
            val section = when (call.method) {
                "qqStreamUri" -> "stream"
                "qqSetFavorite" -> if (requireNotNull(call.argument<Boolean>("favorite"))) "favoriteAdd" else "favoriteRemove"
                else -> requireNotNull(call.argument<String>("section")).also {
                    require(it in setOf("favorites", "playlists", "tracks", "daily"))
                }
            }
            val offset = call.argument<Int>("offset") ?: 0
            val limit = call.argument<Int>("limit") ?: 1
            require(limit in 1..100 && offset in 0..(Int.MAX_VALUE - limit))
            val item = when (section) {
                "tracks" -> {
                    val url = requireNotNull(call.argument<String>("playlistId"))
                    require(url.matches(Regex("https://y[.]qq[.]com/n/ryqq_v2/playlist/[1-9][0-9]{0,19}")))
                    url.substringAfterLast('/')
                }
                "stream", "favoriteAdd", "favoriteRemove" -> {
                    val id = requireNotNull(call.argument<String>("trackId"))
                        .removePrefix("https://y.qq.com/n/ryqq_v2/songDetail/")
                    require(id.matches(Regex("[A-Za-z0-9]{1,32}")))
                    id
                }
                else -> ""
            }
            response = result
            request(section, offset, limit, item) { status, key, body ->
                response = null
                if (status != "ok" || key != owner || !key.matches(ownerPattern)) {
                    val code = if (status in failures) status else "web_changed"
                    result.error(code, "QQ 音乐官网内容暂不可用，请稍后重试", null)
                    if (code == "web_changed") invalidate()
                } else when (section) {
                    "stream" -> result.success(mapOf("xlQqPlayback" to body))
                    "favoriteAdd", "favoriteRemove" -> result.success(null)
                    else -> result.success(mapOf("xlQqPage" to body))
                }
            }
        }

        private fun request(
            section: String, offset: Int, limit: Int, item: String,
            complete: (String, String, String) -> Unit,
        ) {
            val url = web.url.orEmpty()
            if (!AccountSite.qqProfile.matches(url)) return complete("web_changed", "", "")
            val ticket = AccountSite.ticket()
            val expected = revision
            val args = JSONArray(listOf(ticket, url, section, offset, limit, item, owner)).toString()
            val end = SystemClock.uptimeMillis() + if (section == "verify") 4200L else 19000L
            reading = true
            fun finish(status: String, key: String = "", body: String = "") {
                if (!live) return
                reading = false
                complete(status, key, body)
            }
            fun poll() {
                if (revision != expected || web.url != url) return finish("web_changed")
                if (SystemClock.uptimeMillis() > end) return finish("unavailable")
                web.evaluateJavascript(
                    "(()=>{const v=window['$ticket']; if(v) delete window['$ticket']; return v||null;})()",
                ) { raw ->
                    if (!live) return@evaluateJavascript
                    if (revision != expected || web.url != url) return@evaluateJavascript finish("web_changed")
                    val reply = stringValue(raw)
                    if (reply.isEmpty()) return@evaluateJavascript schedule(180, ::poll)
                    val parts = reply.split('|', limit = 4)
                    if (parts.size != 4 || parts[0] != ticket || parts[3].length > 512000) finish("unavailable")
                    else finish(parts[1], parts[2], parts[3])
                }
            }
            web.evaluateJavascript("$qqScript\n.apply(null, $args);void 0", null)
            schedule(110, ::poll)
        }
    }

    private fun stringValue(raw: String?): String {
        if (raw.isNullOrBlank() || raw.length > 1024000 || !raw.startsWith('"')) return ""
        return runCatching { JSONTokener(raw).nextValue() as? String }.getOrNull().orEmpty()
    }

    private companion object {
        val ownerPattern = Regex("[ue]:[a-f0-9]{64}")
        val failures = setOf("unsupported", "forbidden", "not_found", "unavailable", "web_changed",
            "stream_not_authorized", "stream_missing", "stream_unsafe", "stream_invalid")
    }
}
