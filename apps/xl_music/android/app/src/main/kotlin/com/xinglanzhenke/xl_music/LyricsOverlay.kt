package com.xinglanzhenke.xl_music

import android.content.ComponentCallbacks
import android.content.Context
import android.content.res.Configuration
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.provider.Settings
import android.text.TextPaint
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import androidx.core.content.edit
import androidx.core.graphics.withClip
import androidx.core.graphics.withTranslation
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A single timeline feeds two application-owned, non-focusable windows. Clock
 * updates are anchors; only the visible active line requests animation frames. */
internal class LyricsOverlay(private val context: Context, private val channel: MethodChannel) {
    private data class Word(val start: Long, val end: Long, val text: String)
    private data class Line(val start: Long, val end: Long, val text: String, val extra: List<String>, val words: List<Word>)
    private val manager = context.getSystemService(WindowManager::class.java)
    private val positions = context.getSharedPreferences("floating-position", Context.MODE_PRIVATE)
    private val scale get() = context.resources.displayMetrics.density
    private fun dp(value: Number) = (value.toFloat() * scale).roundToInt()
    private val width get() = context.resources.displayMetrics.widthPixels
    private val height get() = context.resources.displayMetrics.heightPixels
    private val lyricPanel = Panel(false)
    private val mini = Panel(true)
    private var title = ""
    private var artist = ""
    private var info = ""
    private var extraRows = 0
    private var duration = 0L
    private var anchor = 0L
    private var sampled = 0L
    private var playing = false
    private var lines: List<Line> = emptyList()
    private var style: Map<*, *> = emptyMap<Any, Any>()
    private var cover: Bitmap? = null
    private var current = -1
    private var drawWords = true
    private var foreground = true
    private var watchingRotation = false
    private var watchingMotion = false
    private val motionObserver = object : ContentObserver(Handler(context.mainLooper)) {
        override fun onChange(selfChange: Boolean) {
            if (watchingMotion) {
                val enable = !reduced
                mini.motion(enable)
                lyricPanel.motion(enable)
            }
        }
    }

    private fun watchMotion(enabled: Boolean) {
        if (watchingMotion == enabled) return
        if (enabled) context.contentResolver.registerContentObserver(
            Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE), false, motionObserver,
        ) else context.contentResolver.unregisterContentObserver(motionObserver)
        watchingMotion = enabled
    }
    // The mini view is detached when hidden. Observe the application so that
    // a return to portrait also works with the separate lyric panel disabled.
    private val rotation = object : ComponentCallbacks {
        override fun onConfigurationChanged(newConfig: Configuration) {
            if (watchingRotation) runCatching { syncWindows() }.onFailure { close() }
        }
        @Deprecated("Android 14 and earlier")
        override fun onLowMemory() = Unit
    }

    private fun watchRotation(enabled: Boolean) {
        if (enabled == watchingRotation) return
        if (enabled) context.registerComponentCallbacks(rotation)
        else context.unregisterComponentCallbacks(rotation)
        watchingRotation = enabled
    }

    // The app has an inline preview and full lyrics. Floating windows should
    // never cover its controls, QR codes, permission explanations or WebView.
    fun setForeground(value: Boolean) {
        foreground = value
        runCatching { syncWindows() }.onFailure { close() }
    }

    private fun syncWindows() {
        val show = !foreground && title.isNotBlank() && Settings.canDrawOverlays(context)
        val island = show && style["island"] == true
        watchRotation(island && style["hideIslandLandscape"] == true)
        val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val showLyrics = show && style["desktop"] == true
        val showMini = island && !(watchingRotation && landscape)
        watchMotion(showLyrics || showMini)
        lyricPanel.display(showLyrics)
        mini.display(showMini)
    }

    private val now get() = (anchor + if (playing) SystemClock.elapsedRealtime() - sampled else 0L)
        .coerceIn(0L, if (duration > 0) duration else Int.MAX_VALUE.toLong())
    private val ink get() = (style["color"] as? Number)?.toInt()?.or(-0x1000000) ?: Color.WHITE
    private val locked get() = style["locked"] == true
    private val size get() = ((style["size"] as? Number)?.toInt() ?: 22).coerceIn(14, 64)
    private fun Map<*, *>.millis(key: String) = ((this[key] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
    private val reduced get() = Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "close" || call.method == "clear") {
            close()
            return result.success(null)
        }
        if (!Settings.canDrawOverlays(context)) {
            close()
            return result.error("overlay_denied", "请先允许在其他应用上层显示", null)
        }
        val data = call.arguments as? Map<*, *> ?: return result.error("invalid_arguments", null, null)
        if (call.method == "snapshot") {
            title = data["title"] as? String ?: ""
            artist = data["artist"] as? String ?: ""
            info = if (artist.isBlank()) title else "$title  ·  $artist"
            duration = data.millis("durationMs")
            drawWords = data["showWords"] == true
            style = data["appearance"] as? Map<*, *> ?: emptyMap<Any, Any>()
            lines = (data["lines"] as? List<*>)?.mapNotNull { raw ->
                val line = raw as? Map<*, *> ?: return@mapNotNull null
                val words = (line["words"] as? List<*>)?.filterIsInstance<Map<*, *>>()?.map {
                    Word(it.millis("startMs"), it.millis("endMs"), it["text"] as? String ?: "")
                }.orEmpty()
                val extra = (line["translation"] as? String)?.takeUnless { it.isBlank() }
                    ?.split('\n', limit = 2).orEmpty()
                Line(line.millis("startMs"), line.millis("endMs"), line["text"] as? String ?: "",
                    extra, words)
            }.orEmpty()
            extraRows = lines.maxOfOrNull { it.extra.size } ?: 0
            current = -1
            val bytes = data["cover"] as? ByteArray
            cover = if (bytes != null && bytes.size in 1..524288) {
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                options.inSampleSize = max(1, max(options.outWidth, options.outHeight) / 120)
                options.inJustDecodeBounds = false
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
            } else null
            syncWindows()
        } else if (call.method != "hello" && call.method != "clock") return result.notImplemented()
        if (call.method != "hello") {
            val next = data.millis("positionMs")
            val resume = data["playing"] == true
            if (call.method == "clock" && !resume && !playing && next == anchor) {
                return result.success(null)
            }
            val changed = call.method == "snapshot" || playing != resume
            if (call.method == "snapshot" || playing != resume || !resume || abs(now - next) > 150) {
                anchor = next
                sampled = SystemClock.elapsedRealtime()
            }
            playing = resume
            if (!foreground) {
                val line = lineAt(now)
                lyricPanel.clock(line, changed)
                mini.clock(line, changed)
            }
        }
        result.success(null)
    }

    fun close() {
        watchRotation(false)
        watchMotion(false)
        lyricPanel.display(false)
        mini.display(false)
        cover = null
        title = ""
        artist = ""
        info = ""
        extraRows = 0
        lines = emptyList()
        current = -1
        playing = false
    }

    fun resetPositions() {
        positions.edit { clear() }
        lyricPanel.place()
        mini.place()
    }

    private fun lineAt(position: Long): Line? {
        if (lines.isEmpty()) return null
        val previous = lines.getOrNull(current)
        if (previous != null && position >= previous.start &&
            (current == lines.lastIndex || position < lines[current + 1].start)) return previous
        var low = 0
        var high = lines.size
        while (low < high) {
            val middle = (low + high) ushr 1
            if (lines[middle].start <= position) low = middle + 1 else high = middle
        }
        current = low - 1
        return lines.getOrNull(current)
    }

    private fun command(action: String, time: Long? = null) {
        channel.invokeMethod("control", mapOf("action" to action, "positionMs" to time))
    }

    // The mini EQ and karaoke wipe update every vsync. Their labels are
    // stable for a whole line, including the measured ellipsis and baseline.
    private class Label(
        val text: String, val width: Float, val size: Float, val face: Typeface?,
        val clipped: CharSequence, val advance: Float, val baseline: Float,
    )

    private inner class Panel(private val island: Boolean) : View(context) {
        private val key = if (island) "mini" else "lyrics"
        private val brush = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        private val labels = mutableListOf<Label>()
        private var labelIndex = 0
        private val shape = RectF()
        private val path = Path()
        private var expanded = false
        private var visibleWindow = false
        private var animated = false
        private var initialX = 0
        private var initialY = 0
        private var startX = 0f
        private var startY = 0f
        private var drag = false
        private var seeking = false
        private var seekTime = 0L
        private var lastTap = 0L
        private var contentLine: Line? = null
        private var drawnLine: Line? = null
        private var wordWidths = FloatArray(0)
        private var prefixWidths = FloatArray(0)
        private var lineWidth = 0f
        private var cachedSize = 0f
        private val collapse = Runnable {
            if (expanded && !seeking && !isAccessibilityFocused) expand(false)
        }
        private val gap = ViewConfiguration.get(context).scaledTouchSlop
        @Suppress("DEPRECATION")
        private val window = WindowManager.LayoutParams(
            -2, -2, if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                else WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.TRANSLUCENT,
        ).apply {
            // Window coordinates and raw pointer deltas use physical pixels from the left.
            gravity = Gravity.TOP or Gravity.getAbsoluteGravity(Gravity.START, LAYOUT_DIRECTION_LTR)
            setTitle(if (island) "XLMusic Mini" else "XLMusic Lyrics")
            if (Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }

        init {
            accessibilityDelegate = OverlayAccessibility(
                island,
                state = {
                    OverlayAccessibility.State(
                        title, artist, lineAt(now)?.text, expanded, playing,
                        visibleWindow && (island || !locked),
                    )
                },
                activate = { performClick() },
                control = { command(it) },
            )
        }

        fun display(show: Boolean) {
            if (!show) {
                if (visibleWindow) {
                    animate().cancel()
                    scaleX = 1f
                    scaleY = 1f
                    removeCallbacks(collapse)
                    runCatching { manager.removeViewImmediate(this) }
                }
                visibleWindow = false
                expanded = false
                seeking = false
                contentLine = null
                drawnLine = null
                labels.clear()
                return
            }
            animated = !reduced
            importantForAccessibility = if (island || !locked) IMPORTANT_FOR_ACCESSIBILITY_YES
                else IMPORTANT_FOR_ACCESSIBILITY_NO
            place()
            if (!visibleWindow) {
                manager.addView(this, window)
                visibleWindow = true
            }
            refresh()
        }

        fun place() {
            val screenWidth = this@LyricsOverlay.width
            val screenHeight = this@LyricsOverlay.height
            val attached = island && style["attachToNotch"] == true
            window.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                (if (attached) WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN else 0) or
                (if (island && expanded) WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH else 0) or
                (if (!island && locked) WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE else 0)
            // On Android 12+ a locked overlay must be below the obscuring opacity ceiling.
            window.alpha = if (!island && locked) 0.78f else 1f
            window.width = min(screenWidth - dp(16), dp(if (!island) 520 else if (expanded) 342 else 186))
            val primary = min(size, if (screenHeight < dp(450)) 32 else 56)
            window.height = min(screenHeight - dp(60), dp(if (island) {
                if (expanded) 158 else 38
            } else 26 + (if (style["info"] != false) 22 else 0) + primary * 1.38 + extraRows * min(25.0, primary * .84)))
            val x = positions.getFloat("$key-x", .5f)
            val y = positions.getFloat("$key-y", if (island) .015f else .72f)
            window.x = ((screenWidth - window.width) * if (attached) .5f else x).roundToInt()
            val travel = max(0, screenHeight - window.height - dp(48))
            val top = ((style["islandTop"] as? Number)?.toInt() ?: 5).coerceIn(0, 96)
            window.y = if (attached) min(dp(top), travel) else (travel * y).roundToInt()
            if (visibleWindow) runCatching { manager.updateViewLayout(this, window) }
        }

        override fun onConfigurationChanged(configuration: Configuration) {
            super.onConfigurationChanged(configuration)
            labels.clear()
            contentLine = null
            post { if (visibleWindow) place() }
        }

        fun refresh() { if (visibleWindow) postInvalidateOnAnimation() }

        fun motion(enable: Boolean) {
            if (animated == enable) return
            animated = enable
            if (visibleWindow && !enable) {
                animate().cancel()
                scaleX = 1f
                scaleY = 1f
            }
            refresh()
        }

        fun clock(line: Line?, changed: Boolean) {
            // Only the expanded scrubber and timed words depend on a clock
            // within one line. The compact EQ has its own vsync loop.
            if (changed || line !== drawnLine || expanded ||
                (!island && drawWords && !line?.words.isNullOrEmpty())) refresh()
        }

        private fun expand(value: Boolean) {
            expanded = value
            removeCallbacks(collapse)
            if (expanded) postDelayed(collapse, 5200)
            place()
            if (animated) {
                scaleX = .95f
                scaleY = .95f
                animate().scaleX(1f).scaleY(1f).setDuration(175).start()
            }
            refresh()
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (!island && locked) return false
            when (event.actionMasked) {
                MotionEvent.ACTION_OUTSIDE -> { if (expanded) expand(false); return false }
                MotionEvent.ACTION_DOWN -> {
                    startX = event.rawX
                    startY = event.rawY
                    initialX = window.x
                    initialY = window.y
                    drag = false
                    seeking = expanded && event.y in dp(66).toFloat()..dp(96).toFloat() && duration > 0
                    if (seeking) setSeek(event.x)
                    removeCallbacks(collapse)
                }
                MotionEvent.ACTION_MOVE -> {
                    if (seeking) { setSeek(event.x); return true }
                    val dx = event.rawX - startX
                    val dy = event.rawY - startY
                    if (!drag && max(abs(dx), abs(dy)) > gap) drag = true
                    if (drag && !(island && style["attachToNotch"] == true)) {
                        window.x = (initialX + dx).roundToInt().coerceIn(0, max(0, this@LyricsOverlay.width - width))
                        window.y = (initialY + dy).roundToInt().coerceIn(0, max(0, this@LyricsOverlay.height - height - dp(48)))
                        runCatching { manager.updateViewLayout(this, window) }
                    }
                }
                MotionEvent.ACTION_UP -> {
                    when {
                        seeking -> { seeking = false; command("seek", seekTime) }
                        drag && island && style["attachToNotch"] == true -> Unit
                        drag -> positions.edit {
                            putFloat("$key-x", window.x.toFloat() / max(1, this@LyricsOverlay.width - width))
                            putFloat("$key-y", window.y.toFloat() / max(1, this@LyricsOverlay.height - height - dp(48)))
                        }
                        expanded && event.y > dp(94) -> {
                            command(when { event.x < width / 3f -> "previous"; event.x > width * 2 / 3f -> "next"; else -> "toggle" })
                        }
                        else -> performClick()
                    }
                    if (expanded) { removeCallbacks(collapse); postDelayed(collapse, 5200) }
                }
                MotionEvent.ACTION_CANCEL -> {
                    seeking = false
                    if (expanded) postDelayed(collapse, 5200)
                }
            }
            return true
        }

        private fun setSeek(x: Float) {
            seekTime = (duration * ((x - dp(20)) / max(1f, width - dp(40).toFloat())).coerceIn(0f, 1f)).toLong()
            refresh()
        }

        override fun performClick(): Boolean {
            super.performClick()
            if (island) expand(!expanded)
            else {
                val time = SystemClock.uptimeMillis()
                if (time - lastTap < 340) command("toggle")
                lastTap = time
            }
            return true
        }

        private fun paint(color: Int, sp: Float, bold: Boolean = false) {
            brush.color = color
            brush.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            brush.textSize = sp * scale
            brush.textAlign = Paint.Align.LEFT
        }
        private fun label(canvas: Canvas, text: String, left: Float, right: Float, y: Float,
                          alignment: String = "left") {
            val textWidth = max(0f, right - left)
            val slot = labelIndex++
            var label = labels.getOrNull(slot)
            if (label == null || label.width != textWidth || label.text != text ||
                label.size != brush.textSize || label.face != brush.typeface) {
                val clipped = TextUtils.ellipsize(text, brush, textWidth, TextUtils.TruncateAt.END)
                label = Label(text, textWidth, brush.textSize, brush.typeface, clipped,
                    brush.measureText(clipped, 0, clipped.length), (brush.ascent() + brush.descent()) / 2)
                if (slot == labels.size) labels.add(label) else labels[slot] = label
            }
            val x = when (alignment) {
                "center" -> (left + right - label.advance) / 2f
                "right" -> right - label.advance
                else -> left
            }
            canvas.drawText(label.clipped, 0, label.clipped.length, x, y - label.baseline, brush)
        }
        override fun onDraw(canvas: Canvas) {
            labelIndex = 0
            val position = if (seeking) seekTime else now
            val line = lineAt(position)
            drawnLine = line
            shape.set(0f, 0f, width.toFloat(), height.toFloat())
            val alpha = if (island) 246 else ((style["opacity"] as? Int ?: 72) * 255 / 100).coerceIn(0, 255)
            brush.color = Color.argb(alpha, 12, 13, 18)
            val radius = if (island && !expanded) height / 2f else dp(if (island) 26 else 20).toFloat()
            canvas.drawRoundRect(shape, radius, radius, brush)
            if (island) drawIsland(canvas, position, line) else drawLyrics(canvas, position, line)
        }

        private fun drawLyrics(canvas: Canvas, time: Long, line: Line?) {
            val align = style["alignment"] as? String ?: "left"
            val left = dp(16).toFloat()
            val right = width - left
            val size = min(this@LyricsOverlay.size, if (this@LyricsOverlay.height < dp(450)) 32 else 56).toFloat()
            brush.setShadowLayer(scale * 3, 0f, scale, 0xb0000000.toInt())
            var y = dp(12).toFloat()
            if (style["info"] != false && line != null) {
                paint(0xbaffffff.toInt(), 12f)
                label(canvas, info, left, right, y + dp(8), align)
                y += dp(22)
            }
            paint(ink, size, true)
            val text = line?.text?.takeIf { it.isNotBlank() } ?: title
            val center = y + dp(size * .67f)
            if (line == null || !drawWords || line.words.isEmpty() || text != line.text) {
                label(canvas, text, left, right, if (line == null) height / 2f else center, align)
            } else {
                if (contentLine !== line || cachedSize != brush.textSize) {
                    contentLine = line
                    cachedSize = brush.textSize
                    lineWidth = brush.measureText(line.text)
                    var p = 0
                    prefixWidths = FloatArray(line.words.size)
                    wordWidths = FloatArray(line.words.size)
                    line.words.forEachIndexed { i, word ->
                        val start = text.indexOf(word.text, p).coerceAtLeast(p).coerceAtMost(text.length)
                        p = (start + word.text.length).coerceAtMost(text.length)
                        prefixWidths[i] = brush.measureText(text, 0, start)
                        wordWidths[i] = brush.measureText(text, start, p)
                    }
                }
                val rowWidth = right - left
                var progress = 0f
                var moving = false
                for (i in line.words.indices) {
                    val word = line.words[i]
                    if (word.start > time) break
                    val ratio = if (time >= word.end || !animated) 1f
                        else (time - word.start).toFloat() / max(1L, word.end - word.start)
                    progress = prefixWidths[i] + ratio * wordWidths[i]
                    if (ratio < 1f) { moving = true; break }
                }
                val x = if (lineWidth > rowWidth) left - (progress - rowWidth * .59f).coerceIn(0f, lineWidth - rowWidth)
                    else when (align) { "center" -> (width - lineWidth) / 2f; "right" -> right - lineWidth; else -> left }
                val baseline = center - (brush.ascent() + brush.descent()) / 2
                canvas.withClip(left, 0f, right, height.toFloat()) {
                    brush.alpha = 124
                    drawText(text, x, baseline, brush)
                    clipRect(left, 0f, x + progress, height.toFloat())
                    brush.alpha = 255
                    drawText(text, x, baseline, brush)
                }
                if (playing && animated && moving) postInvalidateOnAnimation()
            }
            if (line != null && line.extra.isNotEmpty()) {
                val secondary = min(18f, size * .60f)
                paint(0xe0ffffff.toInt(), secondary)
                y += dp(size * 1.36f)
                for (part in line.extra) {
                    val spacing = dp(min(25f, size * .84f))
                    label(canvas, part, left, right, y + spacing / 2f, align)
                    y += spacing
                }
            }
            brush.clearShadowLayer()
        }

        private fun drawIsland(canvas: Canvas, position: Long, line: Line?) {
            val pad = dp(if (expanded) 17 else 7).toFloat()
            val edge = dp(if (expanded) 43 else 24).toFloat()
            shape.set(pad, pad, pad + edge, pad + edge)
            val art = cover
            if (art != null) {
                path.rewind()
                path.addRoundRect(shape, dp(9).toFloat(), dp(9).toFloat(), Path.Direction.CW)
                canvas.withClip(path) {
                    brush.alpha = 255
                    drawBitmap(art, null, shape, brush)
                }
            } else {
                brush.color = 0xff30333d.toInt()
                canvas.drawRoundRect(shape, edge / 2f, edge / 2f, brush)
                paint(ink, 15f, true)
                label(canvas, "♪", pad, pad + edge, pad + edge / 2, "center")
            }
            val left = shape.right + dp(10)
            val right = width - dp(15).toFloat()
            val mid = height / 2f
            if (!expanded) {
                paint(Color.WHITE, 13f, true)
                label(canvas, line?.text?.ifBlank { null } ?: title, left, right - dp(21), mid)
                brush.color = ink
                for (i in 0..2) {
                    val bar = if (playing && animated) 3f + 4f * abs(kotlin.math.sin((position * .006 + i * 1.7))).toFloat()
                    else if (playing) 4f + (i % 2) * 3f else 2f
                    val x = right - dp(12) + dp(5) * i
                    canvas.drawRoundRect(x, mid - bar * scale, x + 2.6f * scale, mid + bar * scale, 2f * scale, 2f * scale, brush)
                }
                if (playing && animated) postInvalidateOnAnimation()
                return
            }
            paint(Color.WHITE, 15f, true)
            label(canvas, title, left, right, dp(26).toFloat())
            paint(ink, 13f)
            label(canvas, line?.text?.ifBlank { null } ?: artist, left, right, dp(49).toFloat())
            val x0 = dp(20).toFloat()
            val x1 = width - x0
            val y = dp(81).toFloat()
            val fraction = position.toFloat() / max(1L, duration)
            brush.color = 0x37ffffff
            canvas.drawRoundRect(x0, y - 2 * scale, x1, y + 2 * scale, 2 * scale, 2 * scale, brush)
            brush.color = ink
            val cursor = x0 + (x1 - x0) * fraction.coerceIn(0f, 1f)
            canvas.drawRoundRect(x0, y - 2 * scale, cursor, y + 2 * scale, 2 * scale, 2 * scale, brush)
            canvas.drawCircle(cursor, y, (if (seeking) 7 else 4) * scale, brush)
            if (playing && animated && !seeking && duration > 0) postInvalidateOnAnimation()
            brush.color = Color.WHITE
            val cy = dp(120).toFloat()
            for (i in -1..1) {
                val cx = width * (.5f + i * .305f)
                canvas.withTranslation(cx, cy) {
                    if (i == 0 && playing) {
                        for (k in -1..1 step 2) drawRoundRect(
                            (k * 5 - 2.5f) * scale, -9f * scale, (k * 5 + 2.5f) * scale, 9f * scale, scale, scale, brush,
                        )
                    } else {
                        if (i < 0) scale(-1f, 1f)
                        if (i != 0) scale(.8f, .8f)
                        path.rewind()
                        path.moveTo(-7f * scale, -10f * scale)
                        path.lineTo(8f * scale, 0f)
                        path.lineTo(-7f * scale, 10f * scale)
                        path.close()
                        drawPath(path, brush)
                        if (i != 0) drawRoundRect(7f * scale, -9f * scale, 10f * scale, 9f * scale, scale, scale, brush)
                    }
                }
            }
        }
    }
}
