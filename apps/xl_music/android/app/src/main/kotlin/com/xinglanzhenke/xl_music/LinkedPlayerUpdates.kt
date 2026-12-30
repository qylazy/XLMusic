package com.xinglanzhenke.xl_music

import android.content.Context
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/** Observe only the linked player while its control card is visible. All
 * registration, removal, and callbacks share the main looper. */
internal class LinkedPlayerUpdates(private val context: Context) : EventChannel.StreamHandler {
    private val manager = context.getSystemService(MediaSessionManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var visible = true
    private var target: String? = null
    private var sink: EventChannel.EventSink? = null
    private var registered = false
    private var current: MediaController? = null
    private var previous: Map<String, Any?>? = null
    private var sent = false

    private val changes = MediaSessionManager.OnActiveSessionsChangedListener { sessions ->
        if (registered) select(sessions.orEmpty())
    }
    private val callbacks = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = publish()
        override fun onPlaybackStateChanged(state: PlaybackState?) = publish()
        override fun onSessionDestroyed() {
            if (registered) reload()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val app = PlayerAccess.target(arguments as? String)
            ?: return events.error("unsupported", "不支持该播放器", null)
        observe(app, events)
    }

    internal fun observe(app: String, events: EventChannel.EventSink) {
        stop()
        target = app
        sink = events
        start()
    }

    override fun onCancel(arguments: Any?) {
        stop()
        target = null
        sink = null
    }

    fun setVisible(value: Boolean) {
        if (visible == value) return
        visible = value
        if (value) start() else stop()
    }

    private fun start() {
        if (!visible || target == null || registered) return
        runCatching {
            check(PlayerAccess.granted(context))
            manager.addOnActiveSessionsChangedListener(changes, PlayerAccess.component(context), main)
            registered = true
            reload()
        }.onFailure { unavailable() }
    }

    private fun reload() {
        runCatching { manager.getActiveSessions(PlayerAccess.component(context)) }
            .onSuccess { select(it) }.onFailure { unavailable() }
    }

    private fun select(sessions: List<MediaController>) {
        if (!registered) return
        runCatching {
            val next = sessions.firstOrNull { it.packageName == target }
            if (next?.sessionToken != current?.sessionToken) {
                current?.unregisterCallback(callbacks)
                current = next
                next?.registerCallback(callbacks, main)
            }
            publish()
        }.onFailure { unavailable() }
    }

    private fun publish() {
        if (!registered || !visible) return
        runCatching {
            check(PlayerAccess.granted(context))
            val value = current?.let(PlayerAccess::snapshot)
            // Some players emit playback position every second. The account
            // card only needs real title, album and transport state changes.
            if (!sent || previous != value) {
                previous = value
                sent = true
                sink?.success(value)
            }
        }.onFailure { unavailable() }
    }

    private fun unavailable() {
        stop()
        sink?.success(null)
    }

    private fun stop() {
        if (registered) {
            registered = false
            runCatching { manager.removeOnActiveSessionsChangedListener(changes) }
        }
        runCatching { current?.unregisterCallback(callbacks) }
        current = null
        sent = false
        previous = null
    }
}
