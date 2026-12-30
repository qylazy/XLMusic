package com.xinglanzhenke.xl_music

import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.Window
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/** A user-controlled, temporary screenshot permission for this dialog only.
 * No page script, QR payload, screenshot or cookie is passed to the launcher. */
internal class QqScanBar(
    private val window: Window,
    private val chinese: Boolean,
    private val currentPage: () -> Uri?,
    private val launchQq: () -> Boolean,
) : LinearLayout(window.context) {
    private val timer = Handler(Looper.getMainLooper())
    private val status = TextView(context)
    private var deadline = 0L
    private var page: Uri? = null
    private fun dp(n: Int) = (resources.displayMetrics.density * n + .5f).toInt()
    private fun t(zh: String, en: String) = if (chinese) zh else en
    private fun action(primary: Boolean, click: () -> Unit) = TextView(context).apply {
        gravity = Gravity.CENTER
        textSize = 14f
        minHeight = dp(44)
        setTextColor(if (primary) Color.WHITE else 0xff135d9b.toInt())
        background = GradientDrawable().apply {
            cornerRadius = dp(12).toFloat()
            setColor(if (primary) 0xff1467ae.toInt() else Color.WHITE)
            if (!primary) setStroke(dp(1), 0xffcedbe9.toInt())
        }
        filterTouchesWhenObscured = true
        setOnClickListener { click() }
    }
    private val toggle = action(false) {
        if (deadline != 0L) protect() else if (page != null && currentPage() == page) {
            deadline = SystemClock.elapsedRealtime() + 30_000
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            update()
        }
    }
    private val open = action(true) {
        protect()
        if (page != null && currentPage() == page && !launchQq()) {
            Toast.makeText(context, t("无法打开手机 QQ", "Could not open QQ"), Toast.LENGTH_SHORT).show()
        }
    }

    init {
        visibility = GONE
        orientation = VERTICAL
        setPadding(dp(12), dp(6), dp(12), dp(8))
        setBackgroundColor(0xfff6f8fb.toInt())
        status.gravity = Gravity.CENTER
        status.textSize = 12f
        status.setPadding(0, 0, 0, dp(6))
        addView(status, -1, -2)
        open.text = t("打开 QQ", "Open QQ")
        addView(LinearLayout(context).apply {
            addView(toggle, LayoutParams(0, -2, 1f).apply { marginEnd = dp(8) })
            addView(open, LayoutParams(0, -2, 1f))
        }, -1, -2)
        protect()
    }

    fun syncPage(uri: Uri) {
        if (uri != page) navigate(uri)
    }

    fun navigate(uri: Uri?) {
        protect()
        page = uri?.takeIf(QqLoginReturn::isScanPage)
        visibility = if (page == null) GONE else VISIBLE
    }

    private fun update() {
        val remaining = deadline - SystemClock.elapsedRealtime()
        if (remaining <= 0 || page == null || currentPage() != page) return protect()
        val seconds = (remaining + 999) / 1000
        status.setTextColor(0xff945100.toInt())
        status.text = t("可截屏 ${seconds} 秒 · 请勿分享，扫码后删除", "Capture on (${seconds}s) · Delete after scanning")
        toggle.text = t("立即恢复保护", "Lock now")
        timer.postDelayed({ update() }, minOf(1000L, remaining))
    }

    fun protect() {
        timer.removeCallbacksAndMessages(null)
        deadline = 0
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        status.setTextColor(0xff52647a.toInt())
        status.text = t("同机扫码可临时允许截屏 30 秒", "Allow screenshots for 30s to scan on this phone")
        toggle.text = t("临时允许截屏", "Allow capture")
    }

    override fun onDetachedFromWindow() {
        navigate(null)
        super.onDetachedFromWindow()
    }
}
