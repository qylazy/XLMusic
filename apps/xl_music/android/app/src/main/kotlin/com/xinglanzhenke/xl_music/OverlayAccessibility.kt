package com.xinglanzhenke.xl_music

import android.os.Bundle
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction

/** The two canvas windows have no child views. Expose their controls without
 * requiring a timed double tap, or precise touches on the painted icons. */
internal class OverlayAccessibility(
    private val island: Boolean,
    private val state: () -> State,
    private val activate: () -> Unit,
    private val control: (String) -> Unit,
) : View.AccessibilityDelegate() {
    data class State(
        val title: String,
        val artist: String,
        val line: String?,
        val expanded: Boolean,
        val playing: Boolean,
        val enabled: Boolean,
    )

    override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(host, info)
        val current = state()
        if (!current.enabled) return
        val name = host.context.getString(if (island) R.string.overlay_island else R.string.overlay_lyrics)
        info.className = "android.widget.Button"
        info.isClickable = true
        info.contentDescription = listOfNotNull(name, current.title, current.artist, current.line)
            .filter { it.isNotBlank() }.distinct().joinToString(" · ")
        fun action(id: Int, label: Int) {
            info.addAction(AccessibilityAction(id, host.context.getString(label)))
        }
        val toggle = if (current.playing) R.string.overlay_pause else R.string.overlay_play
        if (!island) {
            action(AccessibilityNodeInfo.ACTION_CLICK, toggle)
            return
        }
        action(AccessibilityNodeInfo.ACTION_CLICK,
            if (current.expanded) R.string.overlay_collapse else R.string.overlay_expand)
        action(R.id.overlay_track_previous, R.string.overlay_previous)
        action(R.id.overlay_toggle_playback, toggle)
        action(R.id.overlay_track_next, R.string.overlay_next)
    }

    override fun performAccessibilityAction(host: View, action: Int, args: Bundle?): Boolean {
        if (!state().enabled) return false
        when {
            action == AccessibilityNodeInfo.ACTION_CLICK -> if (island) activate() else control("toggle")
            island && action == R.id.overlay_toggle_playback -> control("toggle")
            island && action == R.id.overlay_track_previous -> control("previous")
            island && action == R.id.overlay_track_next -> control("next")
            else -> return super.performAccessibilityAction(host, action, args)
        }
        return true
    }
}
