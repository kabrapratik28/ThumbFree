import AVFoundation
import Foundation
import Testing
import TFCore
@testable import ThumbFree

/// The start and stop sounds' player: the switch, the set, the volume, Settings' preview, and the app's file player.
@MainActor @Suite struct SoundPlayerTests {
    // Off, as by default, a take's sounds play nothing.
    @Test func offPlaysNothing() {
        let log = SoundLog()
        let player = log.player(SoundCues())
        player.play(.start)
        player.play(.stop)
        #expect(log.sounds.isEmpty)
    }

    // On, with the default set and volume: Drop at half volume, since the player's volume is linear (volume / 100).
    @Test func onPlaysDropsStartAtHalfVolume() {
        let log = SoundLog()
        log.player(SoundCues(on: true)).play(.start)
        #expect(log.sounds == [SoundLog.Sound(file: "sound_drop_start.wav", volume: 0.5)])
    }

    @Test func tickAt100PlaysTicksStopAtFullVolume() {
        let log = SoundLog()
        log.player(SoundCues(on: true, volume: 100, set: .tick)).play(.stop)
        #expect(log.sounds == [SoundLog.Sound(file: "sound_tick_stop.wav", volume: 1)])
    }

    // Settings' preview: the start sound, then the stop sound 700 ms later, with the set and volume chosen, whether or
    // not the sounds are on.
    @Test func previewPlaysStartThenStop() async throws {
        let log = SoundLog()
        await log.player(SoundCues(on: false, volume: 30, set: .tick)).preview()
        #expect(log.sounds == [SoundLog.Sound(file: "sound_tick_start.wav", volume: 0.3),
                               SoundLog.Sound(file: "sound_tick_stop.wav", volume: 0.3)])
        try #require(log.times.count == 2)
        #expect(log.times[1] - log.times[0] >= .milliseconds(700))
    }

    // A second preview cancels the first: each plays its start sound, and only the second its stop sound.
    @Test func aSecondPreviewCancelsTheFirst() async throws {
        let log = SoundLog()
        let player = log.player(SoundCues(on: true))
        let first = Task { await player.preview() }
        try await waitUntil { log.sounds.count == 1 }
        await player.preview()
        await first.value
        #expect(log.files == ["sound_drop_start.wav", "sound_drop_start.wav", "sound_drop_stop.wav"])
    }

    // The preview's stop sound follows only a start sound that played: a start that failed (a player whose media
    // services went, an output that will not play) gives no lone stop sound 700 ms later.
    @Test func aPreviewWhoseStartFailsPlaysNoStopSound() async {
        let log = SoundLog()
        log.plays = false
        await log.player(SoundCues(on: true)).preview()
        #expect(log.files == ["sound_drop_start.wav"])
    }

    // A take's sound cancels a preview under way, so the preview's stop sound never follows it.
    @Test func aTakesSoundCancelsAPreview() async throws {
        let log = SoundLog()
        let player = log.player(SoundCues(on: true))
        let preview = Task { await player.preview() }
        try await waitUntil { log.sounds.count == 1 }
        player.play(.start)
        await preview.value
        #expect(log.files == ["sound_drop_start.wav", "sound_drop_start.wav"])
    }

    // A preview's caller that is cancelled cancels the stop sound still to come.
    @Test func cancellingAPreviewDropsItsStopSound() async throws {
        let log = SoundLog()
        let player = log.player(SoundCues(on: true))
        let preview = Task { await player.preview() }
        try await waitUntil { log.sounds.count == 1 }
        preview.cancel()
        await preview.value
        #expect(log.files == ["sound_drop_start.wav"])
    }

    // Turning the sounds off silences them at once: a preview's stop sound never comes.
    @Test func turningTheSoundsOffCancelsAPreview() async throws {
        let log = SoundLog()
        let player = log.player(SoundCues(on: true))
        let preview = Task { await player.preview() }
        try await waitUntil { log.sounds.count == 1 }
        player.cues.on = false
        await preview.value
        #expect(log.files == ["sound_drop_start.wav"])
    }

    // Turning the sounds off stops the sound still playing. The app's own file player, silent at volume 0.
    @Test func turningTheSoundsOffStopsTheSoundStillPlaying() throws {
        let start = try #require(SoundPlayer.url(.drop, .start))
        let player = SoundPlayer()
        player.cues = SoundCues(on: true)
        SoundPlayer.playFile(start, volume: 0)
        let playing = try #require(SoundPlayer.players[start])
        #expect(playing.isPlaying)
        player.cues.on = false
        #expect(!playing.isPlaying)
    }

    // A media services reset ends every player and puts the audio session's category back to its default, so the player
    // hushes: what plays stops, and a preview's stop sound still to come never plays. The cache forgets the dead
    // players, so the next sound makes a new one that plays (the app's own file player, silent at volume 0). The reset
    // comes through the player's own notification center, so it never reaches another test's player.
    @Test func aMediaServicesResetHushesAndForgetsThePlayers() async throws {
        let start = try #require(SoundPlayer.url(.drop, .start))
        SoundPlayer.playFile(start, volume: 0)
        let old = try #require(SoundPlayer.players[start])
        let center = NotificationCenter()
        let log = SoundLog()
        let player = log.player(SoundCues(on: true), center: center)
        let preview = Task { await player.preview() }
        try await waitUntil { log.sounds.count == 1 }
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        await preview.value
        #expect(log.files == ["sound_drop_start.wav"])
        #expect(!old.isPlaying)
        SoundPlayer.playFile(start, volume: 0)
        let new = try #require(SoundPlayer.players[start])
        #expect(new !== old)
        #expect(new.isPlaying)
    }

    // With the sounds on, the set's two files are loaded ahead, so a take's sound never waits for a file. While they
    // are off, a set change loads nothing. A reset through the player's own center empties the cache first.
    @Test func theSetsFilesLoadAheadOnlyWhileTheSoundsAreOn() throws {
        let start = try #require(SoundPlayer.url(.tick, .start))
        let stop = try #require(SoundPlayer.url(.tick, .stop))
        let center = NotificationCenter()
        let player = SoundPlayer(center: center) { _, _ in true }
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        try #require(SoundPlayer.players.isEmpty)
        player.cues = SoundCues(on: false, set: .tick)
        #expect(SoundPlayer.players.isEmpty)
        player.cues = SoundCues(on: true, set: .tick)
        #expect(SoundPlayer.players[start] != nil)
        #expect(SoundPlayer.players[stop] != nil)
    }

    // A new sound stops the one still playing: a quick stop's stop sound cuts off its start sound, say. The app's own
    // file player, silent at volume 0.
    @Test func aNewSoundStopsTheOneStillPlaying() throws {
        let start = try #require(SoundPlayer.url(.drop, .start))
        let stop = try #require(SoundPlayer.url(.drop, .stop))
        SoundPlayer.playFile(start, volume: 0)
        let first = try #require(SoundPlayer.players[start])
        #expect(first.isPlaying)
        SoundPlayer.playFile(stop, volume: 0)
        #expect(!first.isPlaying)
        #expect(SoundPlayer.players[stop]?.isPlaying == true)
    }

    // The four files are in the app, 48 kHz mono, as tools/make-sounds.py makes them.
    @Test func allFourFilesAreInTheApp() throws {
        for name in ["sound_drop_start", "sound_drop_stop", "sound_tick_start", "sound_tick_stop"] {
            let url = try #require(Bundle.main.url(forResource: name, withExtension: "wav"), "\(name).wav")
            let file = try AVAudioFile(forReading: url)
            #expect(file.fileFormat.sampleRate == 48_000, "\(name).wav")
            #expect(file.fileFormat.channelCount == 1, "\(name).wav")
            #expect(file.length > 0, "\(name).wav")
        }
    }
}

/// Stands in for the app's file player: what a `SoundPlayer` asked to play, by file name and volume, and when.
@MainActor final class SoundLog {
    /// One sound a player asked for: the bundled file's name, and the volume from 0 to 1.
    struct Sound: Equatable {
        let file: String
        let volume: Float
    }

    private(set) var sounds: [Sound] = []
    private(set) var times: [ContinuousClock.Instant] = []
    /// What each sound tells the player: it played, or (false) it did not, as from a player whose media services went.
    var plays = true
    var files: [String] { sounds.map(\.file) }

    /// A player with these cues that plays into this log. It hears media services resets from `center`.
    func player(_ cues: SoundCues, center: NotificationCenter = .default) -> SoundPlayer {
        let player = SoundPlayer(center: center) { [self] url, volume in
            sounds.append(Sound(file: url.lastPathComponent, volume: volume))
            times.append(ContinuousClock.now)
            return plays
        }
        player.cues = cues
        return player
    }
}
