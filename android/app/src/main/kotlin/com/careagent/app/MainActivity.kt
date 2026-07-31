package com.careagent.app

import android.content.Context
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Mutes system recognition "ready to speak" beeps around STT start.
class MainActivity : FlutterActivity() {
    private val channelName = "careagent/audio"
    private val handler = Handler(Looper.getMainLooper())
    private var restoreRunnable: Runnable? = null
    private val savedVolumes = mutableMapOf<Int, Int>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "muteRecognitionBeep" -> {
                        val ms = (call.argument<Int>("ms") ?: 900).coerceIn(200, 3000)
                        muteRecognitionStreams(ms)
                        result.success(true)
                    }
                    "restoreAudio" -> {
                        restoreVolumes()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun audioManager(): AudioManager? {
        return getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    }

    private fun muteRecognitionStreams(ms: Int) {
        val am = audioManager() ?: return
        restoreRunnable?.let { handler.removeCallbacks(it) }
        // Google Speech often plays on SYSTEM / NOTIFICATION / MUSIC.
        val streams = intArrayOf(
            AudioManager.STREAM_SYSTEM,
            AudioManager.STREAM_NOTIFICATION,
            AudioManager.STREAM_RING,
        )
        for (stream in streams) {
            try {
                if (!savedVolumes.containsKey(stream)) {
                    savedVolumes[stream] = am.getStreamVolume(stream)
                }
                am.setStreamVolume(stream, 0, 0)
            } catch (_: Exception) {
            }
        }
        val r = Runnable { restoreVolumes() }
        restoreRunnable = r
        handler.postDelayed(r, ms.toLong())
    }

    private fun restoreVolumes() {
        val am = audioManager() ?: return
        for ((stream, vol) in savedVolumes) {
            try {
                am.setStreamVolume(stream, vol, 0)
            } catch (_: Exception) {
            }
        }
        savedVolumes.clear()
        restoreRunnable = null
    }
}
