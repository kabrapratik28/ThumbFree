package io.github.kabrapratik28.thumbfree.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.common.truth.Truth.assertThat
import io.github.kabrapratik28.thumbfree.core.session.BubbleStyle
import io.github.kabrapratik28.thumbfree.core.session.SoundCues
import io.github.kabrapratik28.thumbfree.core.session.SoundSet
import io.github.kabrapratik28.thumbfree.data.Retention
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Settings > Sounds: the switch, and while it is on the volume, the sound set and Play the sounds. The section is
 * stateless, so each test holds the cues the way MainActivity does and reads what the taps report.
 */
@RunWith(AndroidJUnit4::class)
class SoundSettingsTest {
    @get:Rule val compose = createComposeRule()
    private val calls = CopyOnWriteArrayList<SoundCues>()
    private var plays = 0

    // A change comes back as the next cues, as Settings hands it back after it saves.
    private fun host(start: SoundCues) {
        var cues by mutableStateOf(start)
        compose.setContent {
            AppTheme {
                Column(Modifier.padding(16.dp)) { SoundSection(cues, { calls += it; cues = it }, { plays++ }) }
            }
        }
    }

    // Off is the default: the switch and its line, and none of what the switch turns on.
    @Test
    fun offShowsTheSwitchAndNothingElse() {
        host(SoundCues())

        compose.onNodeWithText("Start and stop sounds").assertIsDisplayed()
        compose.onNode(hasText("Start and stop sounds") and isToggleable()).assertIsOff()
        compose.onNodeWithText("Volume").assertDoesNotExist()
        compose.onNodeWithText("Play the sounds").assertDoesNotExist()
        compose.onNodeWithText("Tick").assertDoesNotExist()
    }

    @Test
    fun theSwitchTurnsThemOnAndOff() {
        host(SoundCues())
        val switch = compose.onNode(hasText("Start and stop sounds") and isToggleable())

        switch.performClick()
        compose.onNodeWithText("Volume").assertIsDisplayed()
        switch.assertIsOn().performClick()
        compose.onNodeWithText("Volume").assertDoesNotExist()

        compose.runOnIdle { assertThat(calls).containsExactly(SoundCues(on = true), SoundCues(on = false)).inOrder() }
    }

    // On: the volume at its recommended 50%, Drop chosen and called recommended, and the button to hear them.
    @Test
    fun onShowsVolumeSoundsAndPlay() {
        host(SoundCues(on = true))

        compose.onNodeWithText("Volume").assertIsDisplayed()
        compose.onNodeWithText("50%").assertIsDisplayed()
        compose.onNodeWithText("50% is recommended", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Drop\nRecommended").assertIsDisplayed().assertIsSelected()
        compose.onNodeWithText("Tick").assertIsDisplayed().assertIsNotSelected()
        compose.onNodeWithText("Play the sounds").assertIsDisplayed()
        compose.onNode(hasText("Start and stop sounds") and isToggleable()).assertIsOn()
    }

    @Test
    fun aTapOnTickPicksTheSet() {
        host(SoundCues(on = true))

        compose.onNodeWithText("Tick").performClick()

        compose.onNodeWithText("Tick").assertIsSelected()
        compose.onNodeWithText("Drop\nRecommended").assertIsNotSelected()
        compose.runOnIdle { assertThat(calls).containsExactly(SoundCues(on = true, set = SoundSet.TICK)) }
    }

    @Test
    fun playReportsTheTap() {
        host(SoundCues(on = true))

        compose.onNodeWithText("Play the sounds").performClick()

        compose.runOnIdle { assertThat(plays).isEqualTo(1) }
    }

    // The volume moves in tens from 10 to 100, and TalkBack hears the percent, not the thumb's place in the range. A
    // push past either end stops at the end: 0 would leave the sounds on but silent.
    @Test
    fun theVolumeMovesInTensBetween10And100() {
        host(SoundCues(on = true))
        val slider = compose.onNodeWithContentDescription("Volume")
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "50 percent"))

        slider.performSemanticsAction(SemanticsActions.SetProgress) { it(73f) }
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "70 percent"))
        compose.onNodeWithText("70%").assertIsDisplayed()
        slider.performSemanticsAction(SemanticsActions.SetProgress) { it(0f) }
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "10 percent"))
        slider.performSemanticsAction(SemanticsActions.SetProgress) { it(500f) }
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "100 percent"))

        compose.runOnIdle {
            assertThat(calls.map { it.volume }).containsExactly(70, 10, 100).inOrder()
            assertThat(calls.all { it.on && it.set == SoundSet.DROP }).isTrue()
        }
    }

    // The section sits in Settings under its own label, and the screen hands the three callbacks to it.
    @Test
    fun settingsShowsTheSectionAndPassesItsTaps() {
        compose.setContent {
            var cues by mutableStateOf(SoundCues())
            AppTheme {
                SettingsScreen(
                    setup = null, onFix = {}, onWelcome = {}, onChoose = {}, onManageModels = {},
                    bubbleStyle = BubbleStyle.RECOMMENDED, onBubbleStyle = {},
                    soundCues = cues, onSoundCues = { calls += it; cues = it }, onPlaySounds = { plays++ },
                    wordCount = 0, onDictionary = {},
                    retention = Retention(maxDays = null, maxTakes = 200), storageBytes = 0, onRetention = {},
                    showRetention = false, onRetentionShown = {}, version = "0.1", onWebsite = {},
                )
            }
        }
        // Far down the screen: the label and its line only have to be there, and each tap below scrolls to what it presses.
        compose.onNodeWithText("Sounds").assertExists()
        compose.onNodeWithText("Hear when the bubble starts and stops listening, without looking at it.").assertExists()

        compose.onNode(hasText("Start and stop sounds") and isToggleable()).performScrollTo().performClick()
        compose.onNodeWithText("Tick").performScrollTo().performClick()
        compose.onNodeWithText("Play the sounds").performScrollTo().performClick()

        compose.runOnIdle {
            assertThat(calls).containsExactly(SoundCues(on = true), SoundCues(on = true, set = SoundSet.TICK)).inOrder()
            assertThat(plays).isEqualTo(1)
        }
    }
}
