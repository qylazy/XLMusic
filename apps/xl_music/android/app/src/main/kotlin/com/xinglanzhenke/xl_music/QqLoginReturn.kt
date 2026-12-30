package com.xinglanzhenke.xl_music

import android.net.Uri

/** One instance per isolated login window. Navigation is a hint, never proof
 * of identity. Only a checked code or a verified QQ Music profile can finish. */
internal class QqLoginReturn(private val entry: Uri, private val official: Boolean) {
    private var jumped = false
    private var continued = false
    private var callbackSeen = false
    private var openedProfile = false
    private var away = false

    fun pause() { away = true }
    fun resume(): Boolean = away.also { away = false }

    fun observe(uri: Uri) {
        if (uri.scheme != "https") return
        if (uri.encodedAuthority == "graph.qq.com" && uri.encodedPath == "/oauth2.0/login_jump") {
            jumped = true
        }
        if (official && isCallback(uri)) callbackSeen = true
    }

    fun needsContinuation(current: Uri) = jumped && !continued && isScanPage(current)

    fun next(current: Uri, confirmed: Boolean): Uri? {
        if (away || current.scheme != "https") return null
        val site = AccountSite.sites.getValue("qq")
        if (!site.allows(current)) return null
        if (official && callbackSeen && !openedProfile && current.host == "y.qq.com" &&
            (isCallback(current) || current.encodedPath in setOf("", "/", "/n/ryqq", "/n/ryqq_v2") ||
                AccountSite.qqProfile.matches(current.buildUpon().clearQuery().fragment(null).build().toString()) &&
                    !AccountSite.qqProfile.matches(current.toString()))) {
            openedProfile = true
            return Uri.parse(site.destination("library"))
        }
        if (!isScanPage(current) || (!confirmed && (!jumped || continued))) return null
        continued = true
        // Revisit the original authorization request in the same WebView.
        // Do not replay a POST, issue a new state or clear the session.
        return entry.buildUpon().encodedPath("/oauth2.0/authorize").build()
    }

    companion object {
        fun isCallback(uri: Uri) = uri.scheme == "https" && uri.encodedAuthority in setOf("y.qq.com", "y.qq.com:443") &&
            uri.encodedPath == "/portal/wx_redirect.html"

        fun isScanPage(uri: Uri) = AccountSite.sites.getValue("qq").allows(uri) &&
            (uri.host == "graph.qq.com" && uri.encodedPath in setOf("/oauth2.0/authorize", "/oauth2.0/show") ||
                uri.host.orEmpty().endsWith(".ptlogin2.qq.com") || uri.host == "ptlogin2.qq.com" ||
                uri.host == "ssl.ptlogin2.graph.qq.com")
    }
}
