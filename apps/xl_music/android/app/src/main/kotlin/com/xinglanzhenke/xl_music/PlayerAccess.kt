package com.xinglanzhenke.xl_music

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Android requires an enabled listener to address another app's MediaSession.
 * No notification callbacks or notification contents are used.
 */
class PlayerAccess : NotificationListenerService() {
    companion object {
        internal fun component(context: Context) = ComponentName(context, PlayerAccess::class.java)
        fun granted(context: Context): Boolean {
            val name = component(context)
            return if (Build.VERSION.SDK_INT >= 27) {
                context.getSystemService(NotificationManager::class.java)
                    .isNotificationListenerAccessGranted(name)
            } else {
                Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
                    ?.split(':')?.any { ComponentName.unflattenFromString(it) == name } == true
            }
        }

        internal fun target(provider: String?) = when (provider) {
            "apple" -> "com.apple.android.music"
            "spotify" -> "com.spotify.music"
            else -> null
        }

        fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
            val target = target(call.argument("provider"))
                ?: return result.error("unsupported", "不支持该播放器", null)
            if (!granted(context)) return result.error("forbidden", "请先授权本机播放器联动", null)
            val controller = activePlayer(context, target)
                ?: return result.error("no_device", "请先在对应的音乐应用内播放一首歌", null)
            command(controller, call.method, result)
        }

        internal fun activePlayer(context: Context, target: String): MediaController? =
            context.getSystemService(MediaSessionManager::class.java)
                .getActiveSessions(component(context)).firstOrNull { it.packageName == target }

        internal fun snapshot(controller: MediaController): Map<String, Any?> {
            val state = when (controller.playbackState?.state) {
                PlaybackState.STATE_PLAYING, PlaybackState.STATE_BUFFERING -> "playing"
                PlaybackState.STATE_PAUSED -> "paused"
                else -> "stopped"
            }
            val item = controller.metadata?.let { meta ->
                fun field(key: String) = meta.getText(key)?.toString()?.trim()?.take(512).orEmpty()
                val title = field(MediaMetadata.METADATA_KEY_TITLE)
                    .ifBlank { field(MediaMetadata.METADATA_KEY_DISPLAY_TITLE) }
                if (title.isBlank()) null else mapOf(
                    "id" to "desktop:now", "name" to title,
                    "subtitle" to field(MediaMetadata.METADATA_KEY_ARTIST)
                        .ifBlank { field(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE) },
                    "album" to field(MediaMetadata.METADATA_KEY_ALBUM),
                    "durationMs" to meta.getLong(MediaMetadata.METADATA_KEY_DURATION),
                )
            }
            return mapOf("state" to state, "track" to item, "library" to false)
        }

        internal fun command(controller: MediaController, method: String, result: MethodChannel.Result) {
            val controls = controller.transportControls
            when (method) {
                "desktopPlay", "desktopResume" -> controls.play()
                "desktopPause" -> controls.pause()
                "desktopPrevious" -> controls.skipToPrevious()
                "desktopNext" -> controls.skipToNext()
                "desktopConnect", "desktopStatus" -> return result.success(snapshot(controller))
                else -> return result.error("unsupported", "此播放器仅开放媒体控制", null)
            }
            result.success(true)
        }
    }
}
