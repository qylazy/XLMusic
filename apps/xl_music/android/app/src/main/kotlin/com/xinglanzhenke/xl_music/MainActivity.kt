package com.xinglanzhenke.xl_music

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

open class MainActivity : AudioServiceActivity() {
    private var music: MusicHost? = null

    override fun onStart() {
        super.onStart()
        music?.setForeground(true)
    }

    override fun onResume() {
        super.onResume()
        // A cancelled chooser or split-screen browser may return without
        // stopping and starting this activity.
        music?.setForeground(true)
        music?.resumeLogin()
    }

    override fun onPause() {
        music?.protectLogin()
        super.onPause()
    }

    override fun onStop() {
        if (!isChangingConfigurations) music?.setForeground(false)
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        music = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // AudioService keeps its engine when the activity leaves the foreground.
        if (!flutterEngine.plugins.has(MusicHost::class.java)) {
            flutterEngine.plugins.add(MusicHost())
        }
        music = flutterEngine.plugins.get(MusicHost::class.java) as? MusicHost
    }
}
