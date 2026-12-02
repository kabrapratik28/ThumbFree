import Foundation
import Testing
import TFCore
@testable import ThumbFree

/// Session length, History retention and the start and stop sounds, as Settings keeps them and the host uses them.
@MainActor @Suite final class AppSettingsTests {
    let suite = "AppSettingsTests-\(UUID().uuidString)"
    let defaults: UserDefaults
    let root: URL

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        root = try TestFiles.folder()
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    // The Android defaults: 5 minutes, keep forever, at most 200 takes.
    @Test func theDefaultsAre5MinutesForeverAnd200() {
        let settings = AppSettings(defaults: defaults)
        #expect(settings.sessionMinutes == 5)
        #expect(settings.keepDays == nil)
        #expect(settings.keepCount == 200)
    }

    // "Forever" and "No limit" are kept too, and every change reaches the host at once.
    @Test func choicesAreKeptAndReachTheHost() {
        let settings = AppSettings(defaults: defaults)
        let host = SessionHost(history: HistoryStore(root: root), shared: SharedStore(directory: root), engine: .fixed("hi"),
                               defaults: defaults) { MuteSource() }
        settings.onChange = { $0.apply(to: host) }
        settings.sessionMinutes = 2
        settings.keepDays = 30
        settings.keepCount = nil
        #expect(host.idleTimeout == 120)
        #expect(host.keepDays == 30)
        #expect(host.keepCount == nil)
        let again = AppSettings(defaults: defaults)
        #expect(again.sessionMinutes == 2)
        #expect(again.keepDays == 30)
        #expect(again.keepCount == nil)
    }

    // UI tests (Debug builds): -TFEndSessions ends each session with its take, whatever length is chosen; a test of the
    // keyboard's bar relies on it, since a live session refreshes the bar every second.
    @Test func endSessionsEndsEachSessionWithItsTake() {
        defaults.set(true, forKey: "TFEndSessions")
        let host = SessionHost(history: HistoryStore(root: root), shared: SharedStore(directory: root), engine: .fixed("hi"),
                               defaults: defaults) { MuteSource() }
        AppSettings(defaults: defaults).apply(to: host)
        #expect(host.idleTimeout == 0)
    }

    // The start and stop sounds: off, at 50 percent, with Drop, until changed. A switch stored as a string, which can't
    // be read as a Bool, reads as off.
    @Test func soundsAreOffAt50WithDropByDefault() {
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.soundsOn)
        #expect(settings.soundVolume == 50)
        #expect(settings.soundSet == .drop)
        defaults.set("yes", forKey: AppSettings.soundsOnKey)
        #expect(!settings.soundsOn)
    }

    // The sounds' choices are kept, and every change reaches the host's player at once.
    @Test func soundChoicesAreKeptAndReachTheHost() {
        let settings = AppSettings(defaults: defaults)
        let host = SessionHost(history: HistoryStore(root: root), shared: SharedStore(directory: root), engine: .fixed("hi"),
                               defaults: defaults) { MuteSource() }
        settings.onChange = { $0.apply(to: host) }
        settings.soundsOn = true
        settings.soundVolume = 80
        settings.soundSet = .tick
        #expect(host.sounds.cues == SoundCues(on: true, volume: 80, set: .tick))
        let again = AppSettings(defaults: defaults)
        #expect(again.soundsOn)
        #expect(again.soundVolume == 80)
        #expect(again.soundSet == .tick)
    }

    // A stored volume outside 10 to 100 (a later build's, or a damaged file's) reads as the nearest bound, so it neither
    // crashes nor leaves the sounds on but silent. A string, which can't be read as an Int, reads as 50.
    @Test func aStoredVolumeOutsideTheRangeReadsAsTheNearestBound() {
        let settings = AppSettings(defaults: defaults)
        for (stored, read) in [(0, 10), (-1, 10), (500, 100), (10, 10), (100, 100)] {
            defaults.set(stored, forKey: AppSettings.soundVolumeKey)
            #expect(settings.soundVolume == read, "stored \(stored)")
        }
        defaults.set("loud", forKey: AppSettings.soundVolumeKey)
        #expect(settings.soundVolume == 50)
    }

    // A set this build does not have, the first candidates Marimba and Pop included, reads as Drop.
    @Test func anUnknownSetReadsAsDrop() {
        let settings = AppSettings(defaults: defaults)
        for stored in ["marimba", "pop", "chime", ""] {
            defaults.set(stored, forKey: AppSettings.soundSetKey)
            #expect(settings.soundSet == .drop, "stored \(stored)")
        }
        defaults.set(1, forKey: AppSettings.soundSetKey)
        #expect(settings.soundSet == .drop)
    }

    // At launch the app applies the saved settings once (AppEnvironment): the host's player gets the saved sounds. The
    // keys' names are written out, since a rename would lose what people chose.
    @Test func theSavedSoundsReachTheHostAtLaunch() {
        defaults.set(true, forKey: "TFSoundsOn")
        defaults.set(70, forKey: "TFSoundVolume")
        defaults.set("tick", forKey: "TFSoundSet")
        let host = SessionHost(history: HistoryStore(root: root), shared: SharedStore(directory: root), engine: .fixed("hi"),
                               defaults: defaults) { MuteSource() }
        #expect(host.sounds.cues == SoundCues()) // a new host's player: off until the settings come
        AppSettings(defaults: defaults).apply(to: host)
        #expect(host.sounds.cues == SoundCues(on: true, volume: 70, set: .tick))
    }

    @Test func theWarningSpeaksPlainEnglish() {
        #expect(AppSettings.deleteWarning(1) == "The new rule deletes 1 take and its recording now. It can't be undone.")
        #expect(AppSettings.deleteWarning(2) == "The new rule deletes 2 takes and their recordings now. It can't be undone.")
    }
}
