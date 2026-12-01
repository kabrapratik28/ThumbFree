package io.github.kabrapratik28.thumbfree.audio

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.RawRes
import io.github.kabrapratik28.thumbfree.R
import io.github.kabrapratik28.thumbfree.core.session.SoundCues
import io.github.kabrapratik28.thumbfree.core.session.SoundKind
import io.github.kabrapratik28.thumbfree.core.session.SoundSet

/**
 * Plays the bundled start and stop sounds at the phone's media volume, scaled by the volume in [cues], which is read at
 * every sound so a change in Settings applies at once.
 *
 * - Quiet in silent and vibrate mode, and while a call, a voice chat or a ringing phone has the audio. Do Not Disturb's
 *   priority mode lets the sounds play, as it lets media play, and total silence mutes them.
 * - [prepare] loads the chosen pair ahead of the takes, so a take's sound finds its file ready; with the sounds off,
 *   only a preview loads anything. A sound whose file is still loading waits for it, but a late or overtaken sound
 *   never plays: only the newest sound waits, and it is dropped once another sound has played or it would come more
 *   than [PENDING_MAX_MS] late. When its file is ready, it plays only if its rules (the switch, the ringer, a call)
 *   still allow it.
 * - A new sound stops the one still playing, and [hush] stops it and drops what is still to come, before a take's mic
 *   opens.
 *
 * A sound must never take down a take, so nothing throws out of [play], [prepare] or [preview]: a failure in the pool,
 * the system or Settings is logged by its exception's class, and that one sound is dropped. A sound kept quiet by the
 * ringer or audio mode, or dropped as late or overtaken, logs a code too, so a phone's log tells why it was silent.
 *
 * Main thread only, like the ports and the screens that call it: the pool is built there, so it reports finished loads
 * there too.
 */
class SoundPlayer(private val context: Context, private val cues: () -> SoundCues) {
    private val audioManager = context.getSystemService(AudioManager::class.java)

    // It posts nothing but a preview's stop, so clearing it cancels that stop.
    private val main = Handler(Looper.getMainLooper())

    // A raw resource to the pool's sound id, from its load until a failed decode; and the ids whose decode finished.
    private val soundIds = HashMap<Int, Int>()
    private val loaded = HashSet<Int>()

    // The one sound waiting for its file, and the stream the last sound started (0 before the first).
    private var waiting: Waiting? = null
    private var lastStream = 0

    // The assistant usage, not sonification: Do Not Disturb's priority mode mutes system sounds by default but lets
    // this usage play, as it lets media play, and total silence still mutes it. With the sonification content type it
    // plays at the media volume; with speech, a phone could give it an assistant volume of its own. Internal for tests.
    internal val attributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANT)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    // Built at the first need: at start-up when the sounds are on (prepare), else when Settings turns them on or
    // plays them. Internal so the test can read what it played. Two streams, though one plays at a time: a new sound
    // stops the last.
    internal val pool: SoundPool by lazy {
        SoundPool.Builder()
            .setMaxStreams(2)
            .setAudioAttributes(attributes)
            .build()
            .also { it.setOnLoadCompleteListener { _, id, status -> onLoaded(id, status) } }
    }

    /** Plays [kind] from the saved set at the saved volume, when the switch is on. */
    fun play(kind: SoundKind) = quietly {
        val saved = cues()
        if (saved.on) sound(saved.set, kind, saved.volume, wanted = { cues().on })
    }

    /**
     * Loads both files of the set in [cues] when they are on, and nothing when off: at start-up, and when Settings
     * turns the sounds on or picks a set, so a take never waits for a decode. A file loading or loaded is left alone.
     */
    fun prepare(cues: SoundCues) = quietly {
        if (cues.on) SoundKind.entries.forEach { idOf(soundRes(cues.set, it)) }
    }

    /**
     * Settings' "Play the sounds": the start sound now and the stop sound [PREVIEW_GAP_MS] after the start played, from
     * the set and at the volume in [cues], which are what the screen shows and may not be saved yet. The switch does
     * not matter here. A start that does not play brings no stop, and a new preview or a take's sound cancels a stop
     * still to come.
     */
    fun preview(cues: SoundCues) = quietly {
        sound(cues.set, SoundKind.START, cues.volume) {
            main.postDelayed({ quietly { sound(cues.set, SoundKind.STOP, cues.volume) } }, PREVIEW_GAP_MS)
        }
    }

    /**
     * Silences what plays or is still to come: a preview's stop, the sound waiting for its file and the last stream. A
     * take calls it before its mic opens, so a preview or the last take's stop sound does not play into the new take;
     * Settings calls it when the switch turns off. The pool is not built for it.
     */
    fun hush() = quietly {
        waiting = null
        main.removeCallbacksAndMessages(null)
        if (lastStream != 0) pool.stop(lastStream)
        lastStream = 0
    }

    // [wanted] is the sound's own rule besides the phone's, checked again if it waits; [then] runs once it played.
    private fun sound(
        set: SoundSet, kind: SoundKind, percent: Int, wanted: () -> Boolean = { true }, then: () -> Unit = {},
    ) {
        // The newest sound replaces what was still to come: the sound waiting for its file and a preview's stop.
        if (waiting != null) Log.i(TAG, "sound_overtaken")
        waiting = null
        main.removeCallbacksAndMessages(null)
        // Before the load: a sound the phone keeps quiet loads no file either.
        if (!phoneAllows()) return
        val id = idOf(soundRes(set, kind)) ?: return
        val volume = percent / 100f
        if (id in loaded) {
            start(id, volume, then)
        } else {
            waiting = Waiting(id, volume, SystemClock.uptimeMillis(), wanted, then)
        }
    }

    private fun onLoaded(id: Int, status: Int) = quietly {
        val due = waiting?.takeIf { it.id == id }
        if (due != null) waiting = null
        if (status == 0) {
            loaded += id
            // Still in time and still allowed, or dropped: never played late.
            when {
                due == null -> Unit
                SystemClock.uptimeMillis() - due.at > PENDING_MAX_MS -> Log.i(TAG, "sound_late")
                phoneAllows() && due.wanted() -> start(id, due.volume, due.then)
            }
        } else {
            // Forgotten, so the next sound asks for the file again: one failed decode must not mute the app until it
            // restarts. The sound that waited for it is dropped.
            soundIds.values.remove(id)
            Log.w(TAG, "sound_load_failed $status")
        }
    }

    // The pool's id for a file, loading it at the first ask. A 0 is the pool refusing the file: not kept, so the next
    // sound asks again rather than waiting for a decode that never comes.
    private fun idOf(@RawRes res: Int): Int? {
        soundIds[res]?.let { return it }
        val id = pool.load(context, res, 1)
        if (id == 0) {
            Log.w(TAG, "sound_load_failed id=0")
            return null
        }
        soundIds[res] = id
        return id
    }

    // Stops the last stream first, then plays once (no loop) at normal speed, the same volume in both ears. Only a
    // sound that played brings what follows it (a preview's stop).
    private fun start(id: Int, volume: Float, then: () -> Unit) {
        if (lastStream != 0) pool.stop(lastStream)
        val stream = pool.play(id, volume, volume, 1, 0, 1f)
        if (stream == 0) {
            Log.w(TAG, "sound_play_failed")
            return
        }
        lastStream = stream
        then()
    }

    // Silent or vibrate mode, a call, a voice chat or a ringing phone keep every sound quiet. Do Not Disturb is not
    // checked here: the system applies it to the usage. A quiet sound logs both modes by number.
    private fun phoneAllows(): Boolean {
        val ringer = audioManager.ringerMode
        val mode = audioManager.mode
        if (ringer == AudioManager.RINGER_MODE_NORMAL && mode == AudioManager.MODE_NORMAL) return true
        Log.i(TAG, "sound_quiet ringer=$ringer mode=$mode")
        return false
    }

    // A sound is a nicety: whatever the pool, the system or Settings throws stays here, never in a take or a screen.
    private fun quietly(block: () -> Unit) {
        try {
            block()
        } catch (e: RuntimeException) {
            Log.w(TAG, "sound_failed ${e.javaClass.name}") // the class only: a message can carry text
        }
    }

    /** A sound whose file was still loading when it was asked for, at [at] (uptime, ms). */
    private class Waiting(val id: Int, val volume: Float, val at: Long, val wanted: () -> Boolean, val then: () -> Unit)

    companion object {
        /**
         * How late a sound that waits for its file may still play, in ms. Later, it no longer marks its moment (the
         * owner is already talking, or the take has moved on), so it is dropped.
         */
        const val PENDING_MAX_MS = 300L

        private const val TAG = "ThumbFree"

        // The start sounds last under 0.4 s, so the stop comes a moment after one has ended, as in a short take.
        private const val PREVIEW_GAP_MS = 700L
    }
}

/** The bundled file of one sound in one set. The four files are ThumbFree's own, made by tools/make-sounds.py. */
@RawRes
internal fun soundRes(set: SoundSet, kind: SoundKind): Int = when (set) {
    SoundSet.DROP -> when (kind) {
        SoundKind.START -> R.raw.sound_drop_start
        SoundKind.STOP -> R.raw.sound_drop_stop
    }
    SoundSet.TICK -> when (kind) {
        SoundKind.START -> R.raw.sound_tick_start
        SoundKind.STOP -> R.raw.sound_tick_stop
    }
}
