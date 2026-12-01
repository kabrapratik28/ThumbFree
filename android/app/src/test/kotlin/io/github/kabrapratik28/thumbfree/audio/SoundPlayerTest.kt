package io.github.kabrapratik28.thumbfree.audio

import android.content.Context
import android.content.res.Resources
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.util.Log
import com.google.common.truth.Truth.assertThat
import com.google.common.truth.Truth.assertWithMessage
import io.github.kabrapratik28.thumbfree.R
import io.github.kabrapratik28.thumbfree.core.session.SoundCues
import io.github.kabrapratik28.thumbfree.core.session.SoundKind
import io.github.kabrapratik28.thumbfree.core.session.SoundSet
import java.util.concurrent.TimeUnit.MILLISECONDS
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowLooper
import org.robolectric.shadows.ShadowSoundPool

/**
 * Robolectric's SoundPool records each play by resource id, and a test ends a load by hand, as the real pool does on
 * its own thread. These tests check the rules: what plays, when and how loud. They cannot hear the speaker.
 */
@RunWith(RobolectricTestRunner::class)
class SoundPlayerTest {
    private val context = RuntimeEnvironment.getApplication()
    private val audioManager = context.getSystemService(AudioManager::class.java)

    // What Settings holds: on, half volume, Drop, until a test changes it.
    private var cues = SoundCues(on = true, volume = 50, set = SoundSet.DROP)
    private val player = SoundPlayer(context) { cues }
    private val pool get() = shadowOf(player.pool)

    private val files = listOf(
        R.raw.sound_drop_start, R.raw.sound_drop_stop, R.raw.sound_tick_start, R.raw.sound_tick_stop,
    )

    // The files that have played, by name: a resource id is only a number in a failure message.
    private fun played() = files.filter { pool.wasResourcePlayed(it) }.map(context.resources::getResourceEntryName)

    // The pool finishing a decode on its own thread, then calling back. False when the player never asked for the file.
    private fun finishLoading(res: Int, ok: Boolean = true) = try {
        pool.notifyResourceLoaded(res, ok)
        true
    } catch (e: IllegalArgumentException) {
        false
    }

    // What the player logged at warning level, in order: one line per failure.
    private fun soundWarnings() = ShadowLog.getLogsForTag("ThumbFree").filter { it.type == Log.WARN }

    // Plays once and ends the load, so the file is ready for the next sound.
    private fun playOnceLoaded(kind: SoundKind, res: Int) {
        player.play(kind)
        finishLoading(res)
    }

    // Both files of a set loaded through prepare, as Settings and start-up do, so its sounds play at once.
    private fun ready(set: SoundSet) {
        player.prepare(SoundCues(on = true, set = set))
        for (kind in SoundKind.entries) finishLoading(soundRes(set, kind))
    }

    // Do Not Disturb's priority mode mutes system sounds by default, and the sonification usage is one, so the sounds
    // were silent there. The assistant usage plays in that mode, as media does; total silence still mutes it. With the
    // sonification content type it plays at the media volume; speech could give it an assistant volume of its own.
    @Test
    fun playsOnTheAssistantUsageSoDoNotDisturbLetsItPlay() {
        assertThat(player.attributes.usage).isEqualTo(AudioAttributes.USAGE_ASSISTANT)
        assertThat(player.attributes.contentType).isEqualTo(AudioAttributes.CONTENT_TYPE_SONIFICATION)
    }

    @Test
    fun offPlaysNothing() {
        cues = SoundCues(on = false, volume = 50, set = SoundSet.DROP)

        player.play(SoundKind.START)

        // Off never asks the pool for the file, so a phone with the sounds off decodes nothing.
        assertThat(finishLoading(R.raw.sound_drop_start)).isFalse()
        assertThat(played()).isEmpty()
    }

    @Test
    fun playsTheSetsFileAtTheChosenVolume() {
        cues = SoundCues(on = true, volume = 80, set = SoundSet.TICK)

        player.play(SoundKind.STOP)
        finishLoading(R.raw.sound_tick_stop)

        val playback = pool.getResourcePlaybacks(R.raw.sound_tick_stop).single()
        assertThat(playback.leftVolume).isEqualTo(0.8f)
        assertThat(playback.rightVolume).isEqualTo(0.8f)
        // Once, at normal speed: a loop count of -1 would never stop.
        assertThat(playback.loop).isEqualTo(0)
        assertThat(playback.rate).isEqualTo(1f)
        assertThat(played()).containsExactly("sound_tick_stop")
    }

    @Test
    fun volumeIsThePercentOverOneHundred() {
        playOnceLoaded(SoundKind.START, R.raw.sound_drop_start)

        for (volume in listOf(10, 100)) {
            cues = cues.copy(volume = volume)
            player.play(SoundKind.START)
        }

        val volumes = pool.getResourcePlaybacks(R.raw.sound_drop_start).map { it.leftVolume }
        assertThat(volumes).containsExactly(0.5f, 0.1f, 1f).inOrder()
    }

    @Test
    fun playsOnceLoaded() {
        player.play(SoundKind.START)
        // The file is still decoding, so nothing sounds yet.
        assertThat(played()).isEmpty()

        finishLoading(R.raw.sound_drop_start)

        assertThat(pool.getResourcePlaybacks(R.raw.sound_drop_start)).hasSize(1)
    }

    @Test
    fun aLoadedFilePlaysAtOnceEveryTime() {
        playOnceLoaded(SoundKind.START, R.raw.sound_drop_start)

        player.play(SoundKind.START)
        player.play(SoundKind.START)

        assertThat(pool.getResourcePlaybacks(R.raw.sound_drop_start)).hasSize(3)
    }

    // Asks that come while a file is still decoding make one sound at the newest volume, not a pile of them.
    @Test
    fun requestsWhileLoadingPlayOnceWithTheNewestVolume() {
        player.play(SoundKind.START)
        cues = cues.copy(volume = 80)
        player.play(SoundKind.START)

        finishLoading(R.raw.sound_drop_start)

        val playback = pool.getResourcePlaybacks(R.raw.sound_drop_start).single()
        assertThat(playback.leftVolume).isEqualTo(0.8f)
    }

    // A take's start and stop can both come before their files are decoded. Only one sound waits, the newest: the start
    // it replaced never plays, so it can't come after its own stop sound.
    @Test
    fun aNewerWaitingSoundReplacesTheEarlierOne() {
        player.play(SoundKind.START)
        player.play(SoundKind.STOP)

        finishLoading(R.raw.sound_drop_start)
        assertThat(played()).isEmpty()

        finishLoading(R.raw.sound_drop_stop)
        assertThat(played()).containsExactly("sound_drop_stop")
    }

    // A sound that played since another was asked for makes the waiting one stale: a take's start sound must not come
    // after its own stop sound.
    @Test
    fun aLaterSoundDropsAnEarlierPending() {
        playOnceLoaded(SoundKind.STOP, R.raw.sound_drop_stop)
        pool.clearPlayed()

        player.play(SoundKind.START) // its file still decoding
        player.play(SoundKind.STOP) // its file ready: it plays at once
        finishLoading(R.raw.sound_drop_start)

        assertThat(played()).containsExactly("sound_drop_stop")
    }

    // A sound more than 300 ms late no longer marks its moment (the owner is talking by then): it is dropped, not late.
    @Test
    fun aStalePendingSoundIsDropped() {
        player.play(SoundKind.START)
        ShadowLooper.idleMainLooper(300, MILLISECONDS)
        finishLoading(R.raw.sound_drop_start)
        assertThat(played()).containsExactly("sound_drop_start") // 300 ms is still in time

        player.play(SoundKind.STOP)
        ShadowLooper.idleMainLooper(301, MILLISECONDS)
        finishLoading(R.raw.sound_drop_stop)
        assertThat(played()).containsExactly("sound_drop_start")
    }

    // What changed while a file loaded counts: a sound plays only if it still may when its file is ready.
    @Test
    fun aPendingSoundChecksItsRulesAgain() {
        player.play(SoundKind.START)
        audioManager.ringerMode = AudioManager.RINGER_MODE_VIBRATE
        finishLoading(R.raw.sound_drop_start)
        assertWithMessage("vibrate").that(played()).isEmpty()

        audioManager.ringerMode = AudioManager.RINGER_MODE_NORMAL
        player.play(SoundKind.STOP)
        cues = cues.copy(on = false)
        finishLoading(R.raw.sound_drop_stop)
        assertWithMessage("switched off").that(played()).isEmpty()

        // A preview ignores the switch, but not a call.
        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.TICK))
        audioManager.mode = AudioManager.MODE_IN_CALL
        finishLoading(R.raw.sound_tick_start)
        ShadowLooper.idleMainLooper(700, MILLISECONDS)
        assertWithMessage("a call").that(played()).isEmpty()
    }

    @Test
    fun silentAndVibrateKeepItQuiet() {
        // One file that is loaded (it plays in normal mode) and two that are not (a preview would load them and play
        // them when ready): a quiet ringer must silence both.
        playOnceLoaded(SoundKind.START, R.raw.sound_drop_start)
        assertThat(played()).containsExactly("sound_drop_start")
        pool.clearPlayed()

        for (mode in listOf(AudioManager.RINGER_MODE_SILENT, AudioManager.RINGER_MODE_VIBRATE)) {
            audioManager.ringerMode = mode

            player.play(SoundKind.START)
            player.preview(SoundCues(on = true, volume = 50, set = SoundSet.TICK))
            ShadowLooper.idleMainLooper(700, MILLISECONDS)
            finishLoading(R.raw.sound_tick_start)
            finishLoading(R.raw.sound_tick_stop)

            assertWithMessage("ringer mode $mode").that(played()).isEmpty()
        }
    }

    // A call, a voice chat or a ringing phone has the audio, whatever the ringer mode says: no sound cuts into it.
    @Test
    fun aCallOrRingingKeepsItQuiet() {
        playOnceLoaded(SoundKind.START, R.raw.sound_drop_start)
        pool.clearPlayed()

        val modes = listOf(AudioManager.MODE_IN_CALL, AudioManager.MODE_RINGTONE, AudioManager.MODE_IN_COMMUNICATION)
        for (mode in modes) {
            audioManager.mode = mode

            player.play(SoundKind.START)
            player.preview(SoundCues(on = true, volume = 50, set = SoundSet.TICK))
            finishLoading(R.raw.sound_tick_start)
            ShadowLooper.idleMainLooper(700, MILLISECONDS)
            finishLoading(R.raw.sound_tick_stop)

            assertWithMessage("audio mode $mode").that(played()).isEmpty()
        }
    }

    // A sound kept quiet leaves one line in the log, with codes only (no file name), so a phone's log tells why it was
    // silent: the ringer and audio modes by number, a sound a newer one replaced, a sound whose file came too late.
    @Test
    fun aQuietSoundLogsWhy() {
        audioManager.ringerMode = AudioManager.RINGER_MODE_VIBRATE
        player.play(SoundKind.START)
        audioManager.ringerMode = AudioManager.RINGER_MODE_NORMAL

        player.play(SoundKind.START) // its file still decoding
        player.play(SoundKind.STOP) // replaces the waiting start
        ShadowLooper.idleMainLooper(301, MILLISECONDS)
        finishLoading(R.raw.sound_drop_stop)

        val info = ShadowLog.getLogsForTag("ThumbFree").filter { it.type == Log.INFO }.map { it.msg }
        assertThat(info).containsExactly("sound_quiet ringer=1 mode=0", "sound_overtaken", "sound_late").inOrder()
        assertThat(played()).isEmpty()
    }

    // A quick next take's start sound cuts off the last take's stop sound rather than playing over it.
    @Test
    @Config(shadows = [StreamsPool::class])
    fun aNewSoundStopsTheOneStillPlaying() {
        playOnceLoaded(SoundKind.STOP, R.raw.sound_drop_stop)
        playOnceLoaded(SoundKind.START, R.raw.sound_drop_start)

        assertThat((pool as StreamsPool).streams).containsExactly("play 1", "stop 1", "play 2").inOrder()
    }

    // A take's capture start and the switch turning off silence what is playing or still to come: the last stream stops
    // at once, a preview's stop never comes, and a sound still waiting for its file never plays.
    @Test
    @Config(shadows = [StreamsPool::class])
    fun hushStopsTheLastStreamAndCancelsThePreview() {
        val streams = (pool as StreamsPool).streams
        ready(SoundSet.DROP)
        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.DROP)) // its start plays as stream 1

        player.hush()
        assertThat(streams).containsExactly("play 1", "stop 1").inOrder()
        ShadowLooper.idleMainLooper(700, MILLISECONDS) // when the preview's stop was due
        assertThat(streams).containsExactly("play 1", "stop 1").inOrder()

        cues = cues.copy(set = SoundSet.TICK)
        player.play(SoundKind.START) // its file still decoding
        player.hush()
        finishLoading(R.raw.sound_tick_start)
        assertThat(played()).containsExactly("sound_drop_start")
    }

    // Settings and start-up load the chosen pair while the sounds are on, so a take's sounds never wait for a decode.
    @Test
    fun prepareLoadsTheChosenSetOnlyWhenOn() {
        player.prepare(SoundCues(on = false, set = SoundSet.TICK))
        assertThat(finishLoading(R.raw.sound_tick_start)).isFalse()
        assertThat(finishLoading(R.raw.sound_tick_stop)).isFalse()

        player.prepare(SoundCues(on = true, set = SoundSet.TICK))
        player.prepare(SoundCues(on = true, set = SoundSet.TICK)) // a file loading or loaded is not asked for again
        assertThat(finishLoading(R.raw.sound_tick_start)).isTrue()
        assertThat(finishLoading(R.raw.sound_tick_stop)).isTrue()
        assertThat(finishLoading(R.raw.sound_drop_start)).isFalse() // the other set waits until it is picked

        cues = SoundCues(on = true, volume = 50, set = SoundSet.TICK)
        player.play(SoundKind.START)
        player.play(SoundKind.STOP)
        // At once, with the ids of the first loads: the pool numbers loads from 1, so a second load would be 3 or 4.
        val ids = listOf(R.raw.sound_tick_start, R.raw.sound_tick_stop)
            .map { pool.getResourcePlaybacks(it).single().soundId }
        assertThat(ids).containsExactly(1, 2)
    }

    @Test
    fun previewPlaysStartThenStopAfter700Ms() {
        player.preview(SoundCues(on = false, volume = 50, set = SoundSet.DROP))
        finishLoading(R.raw.sound_drop_start)
        // At once, and although the switch is off.
        assertThat(played()).containsExactly("sound_drop_start")

        ShadowLooper.idleMainLooper(699, MILLISECONDS)
        // The stop is not asked for before 700 ms: its file has not even been asked of the pool yet.
        assertThat(finishLoading(R.raw.sound_drop_stop)).isFalse()
        assertThat(played()).containsExactly("sound_drop_start")

        ShadowLooper.idleMainLooper(1, MILLISECONDS)
        finishLoading(R.raw.sound_drop_stop)
        assertThat(played()).containsExactly("sound_drop_start", "sound_drop_stop")
    }

    // The screen previews what its slider and choice show, which may not be saved yet.
    @Test
    fun previewUsesTheGivenSetAndVolumeNotTheSavedOnes() {
        cues = SoundCues(on = true, volume = 90, set = SoundSet.DROP)

        player.preview(SoundCues(on = false, volume = 30, set = SoundSet.TICK))
        finishLoading(R.raw.sound_tick_start)
        ShadowLooper.idleMainLooper(700, MILLISECONDS)
        finishLoading(R.raw.sound_tick_stop)

        assertThat(played()).containsExactly("sound_tick_start", "sound_tick_stop")
        assertThat(pool.getResourcePlaybacks(R.raw.sound_tick_start).single().leftVolume).isEqualTo(0.3f)
        assertThat(pool.getResourcePlaybacks(R.raw.sound_tick_stop).single().leftVolume).isEqualTo(0.3f)
    }

    // The stop follows the start the owner heard: a start that waited 200 ms for its file moves its stop 200 ms on. The
    // saved switch is off, which a preview ignores, whether its start plays at once or late.
    @Test
    fun previewTimesTheStopFromTheStartItPlayed() {
        playOnceLoaded(SoundKind.STOP, R.raw.sound_drop_stop) // only the stop's file is ready
        pool.clearPlayed()
        cues = cues.copy(on = false)

        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.DROP))
        ShadowLooper.idleMainLooper(200, MILLISECONDS)
        finishLoading(R.raw.sound_drop_start)
        assertThat(played()).containsExactly("sound_drop_start")

        ShadowLooper.idleMainLooper(699, MILLISECONDS)
        assertThat(played()).containsExactly("sound_drop_start")
        ShadowLooper.idleMainLooper(1, MILLISECONDS)
        assertThat(played()).containsExactly("sound_drop_start", "sound_drop_stop")
    }

    // Tapping Play the sounds again starts the pair over: the first preview's stop never comes.
    @Test
    fun aSecondPreviewCancelsTheFirstStop() {
        ready(SoundSet.DROP)
        ready(SoundSet.TICK)

        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.DROP))
        ShadowLooper.idleMainLooper(400, MILLISECONDS)
        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.TICK))
        ShadowLooper.idleMainLooper(300, MILLISECONDS) // when the first preview's stop was due
        assertThat(played()).containsExactly("sound_drop_start", "sound_tick_start")

        ShadowLooper.idleMainLooper(400, MILLISECONDS)
        assertThat(played()).containsExactly("sound_drop_start", "sound_tick_start", "sound_tick_stop")
    }

    // A start the phone kept quiet brings no stop, even once the ringer is back to normal before the stop was due.
    @Test
    fun previewWithAMutedStartPlaysNoStop() {
        ready(SoundSet.DROP)
        audioManager.ringerMode = AudioManager.RINGER_MODE_VIBRATE

        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.DROP))
        audioManager.ringerMode = AudioManager.RINGER_MODE_NORMAL
        ShadowLooper.idleMainLooper(700, MILLISECONDS)

        assertThat(played()).isEmpty()
    }

    @Test
    fun aFailedLoadNeverPlays() {
        player.play(SoundKind.START)

        assertThat(finishLoading(R.raw.sound_drop_start, ok = false)).isTrue()
        assertThat(played()).isEmpty()

        // A later sound neither throws nor plays a file that failed to load.
        player.play(SoundKind.START)
        assertThat(played()).isEmpty()
    }

    // A decode that failed once (a busy phone, say) must not leave the sounds dead until the app restarts: the next
    // sound loads the file again. The pool numbers loads from 1, so the failed one was sound 1 and the new one is 2.
    @Test
    fun aFailedFileIsLoadedAgainAtTheNextSound() {
        player.play(SoundKind.START)
        finishLoading(R.raw.sound_drop_start, ok = false)

        player.play(SoundKind.START)
        finishLoading(R.raw.sound_drop_start)

        val playback = pool.getResourcePlaybacks(R.raw.sound_drop_start).single()
        assertThat(playback.soundId).isEqualTo(2)
    }

    // The pool can refuse a file without throwing: its id is 0. That is a failed load, logged and not kept, so the next
    // sound asks again rather than waiting for a file that never comes.
    @Test
    @Config(shadows = [ZeroLoadPool::class])
    fun aZeroLoadIsAFailure() {
        player.play(SoundKind.START)
        player.play(SoundKind.START)

        assertThat(played()).isEmpty()
        assertThat(soundWarnings().map { it.msg }).containsExactly("sound_load_failed id=0", "sound_load_failed id=0")
    }

    // The pool can refuse a play without throwing: its stream is 0. That is logged, and a preview's start the pool
    // refused did not play, so its stop never comes.
    @Test
    @Config(shadows = [ZeroPlayPool::class])
    fun aZeroPlayIsLogged() {
        playOnceLoaded(SoundKind.START, R.raw.sound_drop_start) // refused once its file is ready
        playOnceLoaded(SoundKind.STOP, R.raw.sound_drop_stop)
        player.play(SoundKind.START) // refused at once
        assertThat(soundWarnings().map { it.msg })
            .containsExactly("sound_play_failed", "sound_play_failed", "sound_play_failed")

        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.DROP))
        ShadowLooper.idleMainLooper(700, MILLISECONDS)
        assertThat(soundWarnings()).hasSize(4) // the start's, and no stop's
    }

    // A sound must never take down a take: whatever Settings, the pool or the system throws stays inside the player.
    // It logs the exception's class and nothing else (a message can carry text), and the sound is dropped.
    @Test
    fun aSettingsReadThatFailsStaysQuiet() {
        val broken = SoundPlayer(context) { throw IllegalStateException(TAKE_TEXT) }

        broken.play(SoundKind.START)

        assertThat(soundWarnings().map { it.msg }).containsExactly("sound_failed java.lang.IllegalStateException")
        assertThat(soundWarnings().mapNotNull { it.throwable }).isEmpty()
    }

    @Test
    @Config(shadows = [LoadFailsPool::class])
    fun aPoolThatCannotLoadStaysQuiet() {
        player.play(SoundKind.START)
        player.preview(SoundCues(on = true, volume = 50, set = SoundSet.DROP))
        ShadowLooper.idleMainLooper(700, MILLISECONDS) // the preview's start did not play, so no stop asks for its file

        assertThat(played()).isEmpty()
        assertThat(soundWarnings().map { it.msg }).containsExactly(
            "sound_failed android.content.res.Resources\$NotFoundException",
            "sound_failed android.content.res.Resources\$NotFoundException",
        )
    }

    @Test
    @Config(shadows = [PlayFailsPool::class])
    fun aPoolThatCannotPlayStaysQuiet() {
        player.play(SoundKind.START)
        finishLoading(R.raw.sound_drop_start) // the play from the pool's own callback fails
        player.play(SoundKind.START) // the play of a file that is loaded fails

        assertThat(played()).isEmpty()
        assertThat(soundWarnings().map { it.msg }).containsExactly(
            "sound_failed java.lang.IllegalStateException", "sound_failed java.lang.IllegalStateException",
        )
    }

    @Test
    fun everySetAndKindHasItsOwnFile() {
        val names = SoundSet.entries.flatMap { set ->
            SoundKind.entries.map { kind -> context.resources.getResourceEntryName(soundRes(set, kind)) }
        }

        assertThat(names)
            .containsExactly("sound_drop_start", "sound_drop_stop", "sound_tick_start", "sound_tick_stop")
            .inOrder()
    }
}

// Stands in for an exception message: the words of a take must never reach the log.
private const val TAKE_TEXT = "the words of a take"

/** A pool whose loads fail, as `SoundPool.load` does when the raw resource cannot be opened. */
@Implements(SoundPool::class)
class LoadFailsPool : ShadowSoundPool() {
    @Implementation
    override fun load(context: Context, resId: Int, priority: Int): Int = throw Resources.NotFoundException(TAKE_TEXT)
}

/**
 * A pool whose plays fail, as they can when the audio service has died. The stock shadow's play for Android 14 and
 * later calls this six-argument one, so overriding it covers every API level.
 */
@Implements(SoundPool::class)
class PlayFailsPool : ShadowSoundPool() {
    override fun _play(id: Int, leftVolume: Float, rightVolume: Float, priority: Int, loop: Int, rate: Float): Int =
        throw IllegalStateException(TAKE_TEXT)
}

/** A pool that refuses every file without throwing, as the real one does with a 0 for the sound id. */
@Implements(SoundPool::class)
class ZeroLoadPool : ShadowSoundPool() {
    @Implementation
    override fun load(context: Context, resId: Int, priority: Int): Int = 0
}

/** A pool that refuses every play without throwing, as the real one does with a 0 for the stream. */
@Implements(SoundPool::class)
class ZeroPlayPool : ShadowSoundPool() {
    override fun _play(id: Int, leftVolume: Float, rightVolume: Float, priority: Int, loop: Int, rate: Float): Int = 0
}

/**
 * A pool that numbers its streams from 1, as the real one does (the stock shadow says 1 every time), and notes each
 * stream's start and stop in order.
 */
@Implements(SoundPool::class)
class StreamsPool : ShadowSoundPool() {
    val streams = mutableListOf<String>()
    private var started = 0

    override fun _play(id: Int, leftVolume: Float, rightVolume: Float, priority: Int, loop: Int, rate: Float): Int {
        super._play(id, leftVolume, rightVolume, priority, loop, rate)
        started++
        streams += "play $started"
        return started
    }

    @Implementation
    fun stop(streamID: Int) {
        streams += "stop $streamID"
    }
}
