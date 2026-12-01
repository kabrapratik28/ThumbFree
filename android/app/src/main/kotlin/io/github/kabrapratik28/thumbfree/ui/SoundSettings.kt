package io.github.kabrapratik28.thumbfree.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import io.github.kabrapratik28.thumbfree.R
import io.github.kabrapratik28.thumbfree.core.session.SoundCues
import io.github.kabrapratik28.thumbfree.core.session.SoundSet
import kotlin.math.roundToInt

// The volume moves in tens, 10 to 100, so the track has eight marks between its ends.
private const val VOLUME_STEP = 10

/**
 * Settings > Sounds: the switch for the start and stop sounds and, while it is on, the volume (10 to 100 percent in
 * steps of 10), the sound set and Play the sounds, which plays the pair as the screen shows it. The rows under the
 * switch stay hidden while it is off, since they would change nothing. Each change goes out through [onCues] as the
 * next [cues]; the caller saves it, tells the player and hands it back.
 */
@Composable
fun SoundSection(cues: SoundCues, onCues: (SoundCues) -> Unit, onPlay: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .toggleable(cues.on, role = Role.Switch) { onCues(cues.copy(on = it)) }.padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.ui_sounds_switch), style = MaterialTheme.typography.titleSmall)
            Text(
                stringResource(R.string.ui_sounds_switch_note), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Switch(cues.on, onCheckedChange = null) // the row takes the tap
    }
    if (!cues.on) return

    HorizontalDivider(Modifier.padding(vertical = 8.dp), color = MaterialTheme.colorScheme.outlineVariant)
    val label = stringResource(R.string.ui_sounds_volume)
    Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
        Text(stringResource(R.string.ui_sounds_volume_value, cues.volume), style = MaterialTheme.typography.titleMedium)
    }
    // TalkBack hears the percent itself, not where the thumb sits in the range. The slider reports the mark it snapped to
    // with float noise (19.999998 for 20), so the value is rounded to the step before it is kept.
    val spoken = stringResource(R.string.ui_sounds_volume_spoken, cues.volume)
    Slider(
        value = cues.volume.toFloat(),
        onValueChange = { value ->
            ((value / VOLUME_STEP).roundToInt() * VOLUME_STEP).let { if (it != cues.volume) onCues(cues.copy(volume = it)) }
        },
        modifier = Modifier.semantics { contentDescription = label; stateDescription = spoken },
        valueRange = SoundCues.MIN_VOLUME.toFloat()..SoundCues.MAX_VOLUME.toFloat(),
        steps = (SoundCues.MAX_VOLUME - SoundCues.MIN_VOLUME) / VOLUME_STEP - 1,
    )
    Text(
        stringResource(R.string.ui_sounds_volume_note, SoundCues.DEFAULT_VOLUME),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )

    Text(stringResource(R.string.ui_sounds_set), Modifier.padding(top = 16.dp), style = MaterialTheme.typography.titleMedium)
    // One tile carries a second line (Recommended): the same height for both keeps the pair even.
    Choices(SoundSet.entries, cues.set, { soundSetLabel(it) }, minHeight = 64.dp) { onCues(cues.copy(set = it)) }
    TextButton(onPlay, Modifier.padding(top = 4.dp)) {
        Icon(AppIcons.Play, contentDescription = null, Modifier.size(18.dp))
        Text(stringResource(R.string.ui_sounds_play), Modifier.padding(start = 6.dp))
    }
}

@Composable
private fun soundSetName(set: SoundSet): String = stringResource(
    when (set) {
        SoundSet.DROP -> R.string.ui_sounds_drop
        SoundSet.TICK -> R.string.ui_sounds_tick
    },
)

/** The set's tile: its name, and Recommended under the set a new install plays. */
@Composable
private fun soundSetLabel(set: SoundSet): String =
    if (set == SoundCues().set) soundSetName(set) + "\n" + stringResource(R.string.ui_bubble_recommended) else soundSetName(set)
