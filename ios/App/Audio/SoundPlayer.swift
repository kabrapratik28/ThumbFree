import AVFoundation
import Foundation
import os
import TFCore

/// The two pairs of start and stop sounds, ThumbFree's own (made by `tools/make-sounds.py`). Settings stores the raw
/// value, so renaming a case would put the choice back to Drop.
enum SoundSet: String, CaseIterable, Sendable { case drop, tick }

/// The start and stop sounds as Settings has them: off, at 50 percent of the iPhone's volume, with Drop, until changed.
struct SoundCues: Equatable, Sendable {
    /// The volume runs from 10 to 100 percent, in steps of 10 on the screen. Not from 0: that would leave the sounds on
    /// but silent, and the switch already turns them off.
    static let volumes = 10...100

    var on = false
    var volume = 50
    var set = SoundSet.drop
}

/// Plays a take's start and stop sounds in the app's audio session (the keyboard never plays one), from the set and at
/// the volume in `cues`, and only while they are on. A new sound stops the one still playing. Settings' preview plays
/// the pair whether or not they are on. A take's start, the switch turning off and a media services reset each stop
/// what still plays and a preview's stop sound to come (`hush()`).
@MainActor final class SoundPlayer {
    /// The preview's stop sound comes this long after its start sound.
    static let previewGap = Duration.milliseconds(700)

    /// Settings' choices (`AppSettings.apply(to:)`). While on, the set's two files are loaded ahead, so a take's sound
    /// never waits for a file. Turned off, they stop at once, a preview's stop sound with them.
    var cues = SoundCues() {
        didSet {
            if cues.on { Self.prepare(cues.set) } else if oldValue.on { hush() }
        }
    }
    private let output: @MainActor (URL, Float) -> Bool
    private let center: NotificationCenter
    /// A preview's stop sound, still to come.
    private var previewStop: Task<Void, Never>?
    /// Watches `center` for a media services reset (`servicesWereReset()`).
    private var resetObserver: (any NSObjectProtocol)?

    /// `play` plays a file at a volume from 0 to 1 (linear) and says whether it played: the app's file player, or a
    /// test's stand-in. A media services reset comes through `center`. A test that posts one gives its player a center
    /// of its own, so the reset never cancels another test's preview (suites run in parallel); the file players and
    /// their cache stay shared.
    init(center: NotificationCenter = .default,
         play: @escaping @MainActor (URL, Float) -> Bool = SoundPlayer.playFile) {
        output = play
        self.center = center
        resetObserver = center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil,
                                           queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.servicesWereReset() }
        }
    }

    isolated deinit { if let resetObserver { center.removeObserver(resetObserver) } }

    /// A take's sound, while the sounds are on. Any call cancels a preview's stop sound still to come, so it never
    /// follows a take's sound.
    func play(_ kind: SoundKind) {
        previewStop?.cancel()
        guard cues.on else { return }
        sound(kind, cues)
    }

    /// Settings' "Play the sounds", through `SessionHost.previewSounds()`, which plays it only with no take live: the
    /// start sound now, then the stop sound `previewGap` later, whether or not the sounds are on. The stop sound
    /// follows only a start sound that played, so it never plays alone. A second preview, a take's sound, `hush()` or
    /// the caller's cancellation cancels the stop sound still to come.
    func preview() async {
        previewStop?.cancel()
        let cues = cues
        // An idle preview plays as a take's sounds do: mixed with other audio, and in silent mode too. A live session's
        // mic already set the session so, and it is left alone.
        AudioSessionSetup.configureIfNeeded()
        guard sound(.start, cues) else { return }
        let stop = Task {
            try? await Task.sleep(for: Self.previewGap)
            guard !Task.isCancelled else { return }
            sound(.stop, cues)
        }
        previewStop = stop
        await withTaskCancellationHandler { await stop.value } onCancel: { stop.cancel() }
    }

    /// Stops the sound still playing and a preview's stop sound still to come: the switch turning off is heard at once,
    /// and neither a preview nor the last stop sound plays into a take that starts (`SessionHost.startTakeCapture`).
    func hush() {
        previewStop?.cancel()
        for player in Self.players.values where player.isPlaying { player.stop() }
    }

    /// A media services reset ends every player and puts the audio session's category back to its default, which the
    /// silent switch mutes and which stops other apps' audio. So the player hushes, and a preview's stop sound never
    /// plays after the reset. The cache forgets the dead players, so the next sound makes its own.
    private func servicesWereReset() {
        hush()
        Self.players = [:]
    }

    @discardableResult private func sound(_ kind: SoundKind, _ cues: SoundCues) -> Bool {
        guard let url = Self.url(cues.set, kind) else { return false }
        return output(url, Float(cues.volume) / 100)
    }

    /// The bundled file of one sound in one set.
    static func url(_ set: SoundSet, _ kind: SoundKind) -> URL? {
        Bundle.main.url(forResource: "sound_\(set.rawValue)_\(kind.rawValue)", withExtension: "wav")
    }

    // MARK: The app's file player

    private static let log = Logger(subsystem: Brand.bundleID, category: "sounds")

    /// One player per file, kept once made: a player released mid-sound stops it. Every player dies with a media
    /// services reset, so the cache forgets them then (`servicesWereReset()`), and the next sound makes its own.
    private(set) static var players: [URL: AVAudioPlayer] = [:]

    /// Plays the file from its start at `volume` (0 to 1, linear), after stopping any other sound still playing, and
    /// says whether it played. A file that is missing or does not open plays nothing.
    /// ponytail: AVAudioPlayer undoes its preparation when a sound ends or is stopped, so a file's later plays prepare
    /// again inside `play()`. Prepare again as each sound ends (the player's delegate) if a phone shows a late sound.
    @discardableResult static func playFile(_ url: URL, volume: Float) -> Bool {
        guard let player = player(for: url) else { return false }
        for other in players.values where other !== player && other.isPlaying { other.stop() }
        player.volume = volume
        player.currentTime = 0
        // False from a player whose media services went, or an output that will not play: that one sound is lost.
        guard player.play() else {
            log.error("Sound did not play: \(url.lastPathComponent, privacy: .public)")
            return false
        }
        return true
    }

    /// Loads the set's two files, when one is not loaded yet.
    private static func prepare(_ set: SoundSet) {
        let urls = [SoundKind.start, .stop].compactMap { url(set, $0) }
        guard urls.contains(where: { players[$0] == nil }) else { return }
        // Preparing a player can make the audio session active (at launch, with the sounds on): in the take's category
        // it mixes with other audio instead of stopping it. A live session's mic already set the session so.
        // ponytail: preparing a player makes the shared session active while idle, until the app is suspended. Make the
        // players without prepareToPlay() while idle if a phone check shows that costs anything.
        AudioSessionSetup.configureIfNeeded()
        for url in urls { _ = player(for: url) }
    }

    private static func player(for url: URL) -> AVAudioPlayer? {
        if let player = players[url] { return player }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.prepareToPlay()
        players[url] = player
        return player
    }
}
