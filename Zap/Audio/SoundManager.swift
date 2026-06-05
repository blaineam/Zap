import AVFoundation
import UIKit

/// Plays the original 2014 Zap sound effects (preserved verbatim) plus an
/// optional looping music bed, and fires haptics. A small pool of players per
/// effect lets rapid taps overlap without cutting each other off. Respects a
/// persisted mute setting (`zap.muted`) and a separate music toggle.
@MainActor
final class SoundManager: ObservableObject {
    static let shared = SoundManager()

    @Published var soundEnabled: Bool {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: "zap.soundEnabled") }
    }
    @Published var musicEnabled: Bool {
        didSet {
            UserDefaults.standard.set(musicEnabled, forKey: "zap.musicEnabled")
            musicEnabled ? startMusic() : stopMusic()
        }
    }

    enum SFX: String, CaseIterable {
        case zap     = "Zapzap"
        case correct = "ZapCorrectAnswer"
        case wrong   = "ZapWrongAnswer"
        case click   = "ZapButtonClick"
    }

    private var pools: [SFX: [AVAudioPlayer]] = [:]
    private var poolIndex: [SFX: Int] = [:]
    private var music: AVAudioPlayer?
    private let notif = UINotificationFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .medium)

    private init() {
        // Sound + music default ON for a fresh install. Register the defaults
        // explicitly so `bool(forKey:)` returns true until the player toggles
        // them off — unambiguous and not dependent on a `?? true` fallback.
        UserDefaults.standard.register(defaults: [
            "zap.soundEnabled": true,
            "zap.musicEnabled": true,
        ])
        self.soundEnabled = UserDefaults.standard.bool(forKey: "zap.soundEnabled")
        self.musicEnabled = UserDefaults.standard.bool(forKey: "zap.musicEnabled")
        configureSession()
        preload()
    }

    private func configureSession() {
        // .soloAmbient: Zap's own music + SFX are the only audio while it's
        // active (any other app's audio is paused), and the hardware mute
        // switch is honored. This is what stops a previously-playing app's
        // music (e.g. another game) from bleeding through under Zap.
        try? AVAudioSession.sharedInstance().setCategory(.soloAmbient)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func preload() {
        for sfx in SFX.allCases {
            guard let url = Bundle.main.url(forResource: sfx.rawValue, withExtension: "wav") else { continue }
            // 3 players per effect → up to 3 overlapping instances.
            let players: [AVAudioPlayer] = (0..<3).compactMap {
                _ in
                let p = try? AVAudioPlayer(contentsOf: url)
                p?.prepareToPlay()
                return p
            }
            pools[sfx] = players
            poolIndex[sfx] = 0
        }
    }

    func play(_ sfx: SFX, volume: Float = 1.0) {
        guard soundEnabled, let players = pools[sfx], !players.isEmpty else { return }
        let i = (poolIndex[sfx] ?? 0) % players.count
        poolIndex[sfx] = i + 1
        let player = players[i]
        player.volume = volume
        player.currentTime = 0
        player.play()
    }

    // MARK: - Haptics

    func haptic(success: Bool) {
        notif.notificationOccurred(success ? .success : .error)
    }
    func tap() { impact.impactOccurred(intensity: 0.7) }

    // MARK: - Music

    func startMusic() {
        guard musicEnabled else { return }
        if music == nil {
            // Optional bundled loop. Ships as ZapTheme.m4a/.mp3 when added;
            // absent during early dev, so this no-ops cleanly.
            let url = Bundle.main.url(forResource: "ZapTheme", withExtension: "m4a")
                ?? Bundle.main.url(forResource: "ZapTheme", withExtension: "mp3")
            guard let url, let player = try? AVAudioPlayer(contentsOf: url) else { return }
            player.numberOfLoops = -1
            player.volume = 0.35
            music = player
        }
        music?.play()
    }

    func stopMusic() { music?.pause() }
}
