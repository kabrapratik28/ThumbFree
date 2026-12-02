import AVFoundation

/// Record and play; other audio keeps playing; Bluetooth headphones keep their music quality (A2DP) and
/// the phone's own mic records (never the call-quality Bluetooth mic).
enum AudioSessionSetup {
    static let options: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker]

    static func configure(_ session: AVAudioSession = .sharedInstance()) throws {
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        // 20 ms blocks, since the stop tail is judged per block. Only a preference: the mic runs anyway.
        try? session.setPreferredIOBufferDuration(0.02)
    }

    /// `configure`, unless the session is set up already (`isSetUp`: a live session's, or an earlier sound's): a sound
    /// then never sets the category again under a take's mic. True when it configured the session.
    @discardableResult static func configureIfNeeded(_ session: AVAudioSession = .sharedInstance()) -> Bool {
        guard !isSetUp(category: session.category, options: session.categoryOptions) else { return false }
        return (try? configure(session)) != nil
    }

    /// A session records and plays with at least these options: more options are fine, any other category is not.
    static func isSetUp(category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) -> Bool {
        category == .playAndRecord && options.isSuperset(of: Self.options)
    }
}
