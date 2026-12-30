package com.xinglanzhenke.xl_music

import android.content.Intent
import android.net.Uri
import androidx.core.net.toUri
import io.flutter.plugin.common.MethodCall
import java.util.UUID

/** Native counterpart of the account catalog. URLs supplied by WebView content
 * are never forwarded to an external application or used as a generic reader. */
internal class AccountSite(
    val host: String,
    val library: String,
    val hosts: Set<String>,
    private val item: Regex,
) {
    val origin get() = "https://$host"
    fun allows(uri: Uri): Boolean = uri.scheme == "https" &&
        (uri.encodedAuthority == uri.host || uri.encodedAuthority == "${uri.host}:443") &&
        (uri.host == host || uri.host in hosts) && uri.toString().length <= 16384 &&
        !uri.toString().contains('\\')

    fun destination(value: String): String = when (value) {
        "" -> "$origin/"
        "library" -> origin + library
        "login" -> when (host) {
            "music.163.com" -> "$origin/#/login"
            "y.qq.com" -> "https://graph.qq.com/oauth2.0/authorize".toUri().buildUpon()
                .appendQueryParameter("client_id", "100497308")
                .appendQueryParameter("response_type", "code")
                .appendQueryParameter("scope", "get_user_info")
                .appendQueryParameter("display", "pc")
                .appendQueryParameter("state", UUID.randomUUID().toString())
                .appendQueryParameter("redirect_uri", "$origin/portal/wx_redirect.html?login_type=1&surl=" +
                    Uri.encode(origin + library)).build().toString()
            else -> "$origin/"
        }
        else -> {
            require(value.length <= 2048 && value.startsWith("$origin/") &&
                item.matches(value.substring(origin.length)))
            value
        }
    }

    companion object {
        val sites = mapOf(
            "apple" to AccountSite("music.apple.com", "/library/recently-added",
                setOf("account.apple.com", "appleid.apple.com", "idmsa.apple.com"),
                Regex("/(?:library/playlist/p[.][A-Za-z0-9_-]{1,96}|[a-z]{2}/(?:playlist/pl[.][A-Za-z0-9_-]{1,90}|song/[1-9][0-9]{0,19}))")),
            "netease" to AccountSite("music.163.com", "/#/my", setOf("y.music.163.com", "reg.163.com",
                "dl.reg.163.com", "dl2.reg.163.com", "passport.163.com", "ac.dun.163.com"),
                Regex("/#/(?:playlist|song)[?]id=[1-9][0-9]{0,19}")),
            "kugou" to AccountSite("www.kugou.com", "/newuc/user/uc/type=edit",
                setOf("kugou.com", "m.kugou.com", "login.kugou.com", "login-user.kugou.com", "user.kugou.com"),
                Regex("/(?:songlist/gcid_[a-z0-9]{1,48}/|mixsong/[a-z0-9]{1,32}[.]html)")),
            "qq" to AccountSite("y.qq.com", "/n/ryqq_v2/profile", setOf(
                "i.y.qq.com", "u.y.qq.com", "graph.qq.com", "ptlogin2.qq.com", "ui.ptlogin2.qq.com",
                "xui.ptlogin2.qq.com", "ssl.xui.ptlogin2.qq.com", "x.ptlogin2.qq.com", "ssl.ptlogin2.qq.com",
                "ssl.ptlogin2.graph.qq.com", "captcha.qq.com", "t.captcha.qq.com", "open.weixin.qq.com", "login.weixin.qq.com"),
                Regex("/n/ryqq_v2/(?:playlist/[1-9][0-9]{0,19}|songDetail/[A-Za-z0-9]{1,32})")),
        )
        val qqProfile = Regex("https://y[.]qq[.]com/n/ryqq(?:_v2)?/profile(?:/create|/like/song|/like/playlist)?/?")
        val nonce = Regex("[a-f0-9]{32}")
        fun ticket() = UUID.randomUUID().toString().replace("-", "")

        /** Launch the installed scanner itself. Its launcher never needs
         * login data, an external URI, extras, or read access to the gallery. */
        fun scannerIntent(
            provider: String?, method: String?, resolve: (String) -> Intent?,
        ): Intent? {
            val target = when (provider to method) {
                "netease" to "app" -> "com.netease.cloudmusic"
                "qq" to "qq" -> "com.tencent.mobileqq"
                "qq" to "wechat" -> "com.tencent.mm"
                "soda" to "douyin" -> "com.ss.android.ugc.aweme"
                "kugou" to "kugou" -> "com.kugou.android"
                else -> return null
            }
            val launcher = runCatching { resolve(target) }.getOrNull() ?: return null
            val component = launcher.component?.takeIf { it.packageName == target } ?: return null
            val category = if (launcher.hasCategory(Intent.CATEGORY_INFO)) Intent.CATEGORY_INFO
                else Intent.CATEGORY_LAUNCHER
            return Intent(Intent.ACTION_MAIN).setComponent(component).addCategory(category)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        /** Explicit song action only. Build a public link from validated fields,
         * never relay a page URI, login callback, cookies or private playlist. */
        fun catalogSongIntent(provider: String?, id: String?, region: String?): Intent? {
            if (id == null || id.length !in 1..32 || (provider != "apple" && region != null)) return null
            val (pkg, link) = when (provider) {
                "apple" -> {
                    if (region == null || !region.matches(Regex("[a-z]{2}")) ||
                        !id.matches(Regex("[1-9][0-9]{0,19}"))) return null
                    "com.apple.android.music" to "https://music.apple.com/$region/song/$id"
                }
                "netease" -> {
                    if (!id.matches(Regex("[1-9][0-9]{0,19}"))) return null
                    "com.netease.cloudmusic" to "https://music.163.com/#/song?id=$id"
                }
                "qq" -> {
                    if (!id.matches(Regex("[A-Za-z0-9]+"))) return null
                    "com.tencent.qqmusic" to "https://y.qq.com/n/ryqq_v2/songDetail/$id"
                }
                "kugou" -> {
                    if (!id.matches(Regex("[a-z0-9]+"))) return null
                    "com.kugou.android" to "https://www.kugou.com/mixsong/$id.html"
                }
                else -> return null
            }
            return Intent(Intent.ACTION_VIEW, link.toUri()).setPackage(pkg).addCategory(Intent.CATEGORY_BROWSABLE)
        }
    }
}

internal class QqApproval(call: MethodCall) {
    val page = requireNotNull(call.argument<String>("page")).toUri()
    val state = requireNotNull(call.argument<String>("state"))
    val attempt = requireNotNull(call.argument<String>("attempt"))
    val cookies: List<String>
    init {
        require(AccountSite.nonce.matches(attempt) && AccountSite.nonce.matches(state) && state != attempt)
        require(page.scheme == "https" && page.encodedAuthority == "graph.qq.com" && page.fragment == null &&
            page.encodedPath in setOf("/oauth2.0/authorize", "/oauth2.0/show") && page.toString().length <= 4096)
        fun field(name: String) = page.getQueryParameters(name).singleOrNull()
        require(field("state") == state && field("client_id") == "100497308" &&
            field("scope") == "get_user_info" && field("response_type") == "code")
        val callback = requireNotNull(field("redirect_uri")).toUri()
        require(isCallback(callback) && callback.fragment == null &&
            callback.getQueryParameters("login_type").singleOrNull() == "1" &&
            callback.getQueryParameters("surl").singleOrNull() in setOf("https://y.qq.com/", "https://y.qq.com"))
        val values = requireNotNull(call.argument<List<Map<String, Any>>>("cookies"))
        val ui = requireNotNull(call.argument<String>("ui"))
        require(ui.matches(Regex("[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}")))
        val seen = hashSetOf<String>()
        require(values.size <= 18)
        cookies = values.map { cookie ->
            val name = cookie["name"] as String
            val path = cookie["path"] as String
            val value = cookie["value"] as String
            val hidden = cookie["httpOnly"] as Boolean
            require(name in setOf("p_skey", "p_uin", "pt_oauth_token") && (name == "p_skey" || hidden))
            require(path in setOf("/", "/oauth2.0", "/oauth2.0/", "/oauth2.0/authorize", "/oauth2.0/login_jump", "/oauth2.0/show"))
            require(seen.add("$name:$path") && value.length in 1..2048 &&
                value.all { it.code in 33..126 && it !in listOf('"', ',', ';', '\\') })
            "$name=$value; Secure; Path=$path" + if (hidden) "; HttpOnly" else ""
        } + "ui=$ui; Secure; Path=/"
    }

    fun isCallback(uri: Uri) = QqLoginReturn.isCallback(uri)

    fun callbackError(uri: Uri): String? {
        val fragment = ("https://y.qq.com/?" + uri.encodedFragment.orEmpty()).toUri()
        fun all(key: String) = uri.getQueryParameters(key) + fragment.getQueryParameters(key)
        if (uri.toString().length > 8192 || all("state").singleOrNull() != state) return "invalid_callback"
        if (all("error").isNotEmpty()) return if (all("error").singleOrNull() == "login_required")
            "reauthentication_required" else "authorization_denied"
        if (all("code").singleOrNull()?.lowercase()?.matches(AccountSite.nonce) != true) return "invalid_callback"
        return null // Dart performs the complete validation before exchanging the code.
    }
}
