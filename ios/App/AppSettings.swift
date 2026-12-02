import Foundation
import Observation
import TFCore

/// Session length, how long History keeps takes, and the start and stop sounds (Settings), kept in UserDefaults and
/// handed to the session host whenever they change.
@MainActor @Observable final class AppSettings {
    static let sessionMinutesKey = "TFSessionMinutes"
    static let keepDaysKey = "TFKeepDays"
    static let keepCountKey = "TFKeepCount"
    static let soundsOnKey = "TFSoundsOn"
    static let soundVolumeKey = "TFSoundVolume"
    static let soundSetKey = "TFSoundSet"
    /// The microphone stays on this long after the last take.
    static let sessionChoices = [2, 5, 15, 60]
    static let defaultSessionMinutes = 5

    /// The host takes every change at once.
    var onChange: (AppSettings) -> Void = { _ in }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var sessionMinutes: Int {
        get {
            access(keyPath: \.sessionMinutes)
            return (defaults.object(forKey: Self.sessionMinutesKey) as? Int).flatMap { Self.sessionChoices.contains($0) ? $0 : nil }
                ?? Self.defaultSessionMinutes
        }
        set {
            withMutation(keyPath: \.sessionMinutes) { defaults.set(newValue, forKey: Self.sessionMinutesKey) }
            onChange(self)
        }
    }

    /// Days a take is kept; nil: forever (the default). Stored as 0 for forever.
    var keepDays: Int? {
        get {
            access(keyPath: \.keepDays)
            return Self.limit(defaults.object(forKey: Self.keepDaysKey) as? Int, choices: Retention.dayChoices) ?? Retention.defaultDays
        }
        set {
            withMutation(keyPath: \.keepDays) { defaults.set(newValue ?? 0, forKey: Self.keepDaysKey) }
            onChange(self)
        }
    }

    /// The most takes kept; nil: no limit. 200 by default. Stored as 0 for no limit.
    var keepCount: Int? {
        get {
            access(keyPath: \.keepCount)
            return Self.limit(defaults.object(forKey: Self.keepCountKey) as? Int, choices: Retention.countChoices) ?? Retention.defaultCount
        }
        set {
            withMutation(keyPath: \.keepCount) { defaults.set(newValue ?? 0, forKey: Self.keepCountKey) }
            onChange(self)
        }
    }

    /// The start and stop sounds; off by default. A value that can't be read as a Bool reads as off.
    var soundsOn: Bool {
        get {
            access(keyPath: \.soundsOn)
            return defaults.object(forKey: Self.soundsOnKey) as? Bool ?? SoundCues().on
        }
        set {
            withMutation(keyPath: \.soundsOn) { defaults.set(newValue, forKey: Self.soundsOnKey) }
            onChange(self)
        }
    }

    /// The sounds' volume, a percent of the iPhone's; 50 by default. A stored value outside 10 to 100 reads as the
    /// nearest bound, as on Android, so a 0 never leaves the sounds on but silent; a value that can't be read as an Int
    /// reads as 50.
    var soundVolume: Int {
        get {
            access(keyPath: \.soundVolume)
            let stored = defaults.object(forKey: Self.soundVolumeKey) as? Int ?? SoundCues().volume
            return min(max(stored, SoundCues.volumes.lowerBound), SoundCues.volumes.upperBound)
        }
        set {
            withMutation(keyPath: \.soundVolume) { defaults.set(newValue, forKey: Self.soundVolumeKey) }
            onChange(self)
        }
    }

    /// Which pair of sounds plays; Drop by default, and for a set this build does not have.
    var soundSet: SoundSet {
        get {
            access(keyPath: \.soundSet)
            return (defaults.object(forKey: Self.soundSetKey) as? String).flatMap(SoundSet.init(rawValue:)) ?? SoundCues().set
        }
        set {
            withMutation(keyPath: \.soundSet) { defaults.set(newValue.rawValue, forKey: Self.soundSetKey) }
            onChange(self)
        }
    }

    /// A stored rule: 0 is no limit; a value that is not a choice counts as never set.
    private static func limit(_ stored: Int?, choices: [Int?]) -> Int?? {
        guard let stored else { return nil }
        if stored == 0 { return .some(nil) }
        return choices.contains(stored) ? .some(stored) : nil
    }

    /// Gives the host the session length, the retention rule and the sounds.
    func apply(to host: SessionHost) {
        host.sounds.cues = SoundCues(on: soundsOn, volume: soundVolume, set: soundSet)
        host.idleTimeout = TimeInterval(sessionMinutes * 60)
        #if DEBUG
        // UI tests (Debug builds): `-TFEndSessions YES` ends each session as soon as its take is over, so the app stops
        // rewriting its status while a test watches the keyboard, and the next take starts the test audio again.
        if defaults.bool(forKey: "TFEndSessions") { host.idleTimeout = 0 }
        #endif
        host.keepDays = keepDays
        host.keepCount = keepCount
    }

    /// The stricter rule's warning, in the Android app's words.
    static func deleteWarning(_ count: Int) -> String {
        count == 1 ? "The new rule deletes 1 take and its recording now. It can't be undone."
            : "The new rule deletes \(count) takes and their recordings now. It can't be undone."
    }
}
