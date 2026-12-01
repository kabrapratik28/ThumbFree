package io.github.kabrapratik28.thumbfree.core.session

/**
 * Which pair of start and stop sounds plays: [DROP] (a bloop that rises to start and falls to stop) until the owner
 * picks, or [TICK] (a soft tick to start, two lower ticks to stop). Both are ThumbFree's own, made by
 * tools/make-sounds.py. Settings stores the name, so renaming a value would put the owner's pick back to Drop.
 */
enum class SoundSet { DROP, TICK }

/** The start and stop sounds (Settings > Sounds): off by default; [volume] is a percent of the phone's media volume. */
data class SoundCues(val on: Boolean = false, val volume: Int = DEFAULT_VOLUME, val set: SoundSet = SoundSet.DROP) {
    companion object {
        /**
         * The volume runs from 10 to 100 percent, in steps of 10 on the screen. It stops at 10 because a 0 would leave
         * the sounds on but silent, and the switch already turns them off.
         */
        const val MIN_VOLUME = 10
        const val MAX_VOLUME = 100

        /** The volume until the owner picks one, and the one the screen calls recommended. */
        const val DEFAULT_VOLUME = 50
    }
}
