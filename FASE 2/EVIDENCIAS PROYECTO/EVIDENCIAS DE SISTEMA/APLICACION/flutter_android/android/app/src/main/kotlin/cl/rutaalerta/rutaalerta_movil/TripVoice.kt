package cl.rutaalerta.rutaalerta_movil

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper

/** Recorded navigation announcements remain available offline. */
internal class TripVoice(private val context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        .setAudioAttributes(attributes)
        .setOnAudioFocusChangeListener({ change -> if (change < 0) close() }, Handler(Looper.getMainLooper()))
        .build()
    private var player: MediaPlayer? = null

    fun play(clip: Int): Boolean {
        if (player != null || audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        return try {
            val next = requireNotNull(MediaPlayer.create(context, clip, attributes, 0))
            player = next
            next.setOnCompletionListener { if (it === player) close() }
            next.setOnErrorListener { failed, _, _ ->
                if (failed === player) close()
                true
            }
            next.start()
            true
        } catch (_: RuntimeException) {
            close()
            false
        }
    }

    fun close() {
        player?.release()
        player = null
        audio.abandonAudioFocusRequest(focus)
    }
}
