// Modiv — MenuBarHubAudio
//
// Synthesis inspiration acknowledged under MIT License:
// - Cloche (https://github.com/Khizarshah01/cloche, MIT): lightweight pentatonic
//   water-drop audio feedback idea with immediate engine pause on panel dismissal.
// Re-implemented for Modiv with default-off opt-in state and zero idle overhead.

import AVFoundation
import Foundation

/// Lightweight 15-note pentatonic water-drop synthesizer for optional Menu Bar Hub feedback.
/// Disabled by default (`isEnabled == false`) and pauses its `AVAudioEngine` immediately on `rest()`.
@MainActor
final class MenuBarHubAudio: ObservableObject {
    static let shared = MenuBarHubAudio()

    private static let enabledKey = "modiv.menubar.hub.audio.enabled"
    private static let sampleRate: Double = 44_100
    private static let noteCount = 15
    private static let playerPoolSize = 5

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                rest()
            }
        }
    }

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [AVAudioPCMBuffer] = []
    private var nextPlayerIndex = 0

    init(isEnabled: Bool? = nil) {
        if let isEnabled {
            self.isEnabled = isEnabled
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
    }

    /// Plays one of the 15 synthesized pentatonic tones if audio feedback is enabled.
    func play(_ index: Int) {
        guard isEnabled else { return }
        prepareIfNeeded()
        guard let engine, !players.isEmpty, !buffers.isEmpty else { return }

        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return
            }
        }

        let player = players[nextPlayerIndex % players.count]
        nextPlayerIndex += 1
        let noteIndex = ((index % buffers.count) + buffers.count) % buffers.count
        player.scheduleBuffer(buffers[noteIndex], at: nil, options: .interrupts)
        if !player.isPlaying {
            player.play()
        }
    }

    /// Immediately pauses the audio engine and active nodes so idle resource usage returns to 0.
    func rest() {
        for player in players where player.isPlaying {
            player.stop()
        }
        engine?.pause()
    }

    /// Fully stops and releases the audio engine (e.g., on memory reclaim or teardown).
    func teardown() {
        rest()
        engine?.stop()
        players.removeAll()
        buffers.removeAll()
        engine = nil
        nextPlayerIndex = 0
    }

    private func prepareIfNeeded() {
        guard engine == nil else { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1) else {
            return
        }

        let createdEngine = AVAudioEngine()
        var createdPlayers: [AVAudioPlayerNode] = []
        createdPlayers.reserveCapacity(Self.playerPoolSize)

        for _ in 0..<Self.playerPoolSize {
            let node = AVAudioPlayerNode()
            createdEngine.attach(node)
            createdEngine.connect(node, to: createdEngine.mainMixerNode, format: format)
            createdPlayers.append(node)
        }

        // Major pentatonic intervals across 3 octaves (15 notes).
        let pentatonicSemitones: [Double] = [0, 2, 4, 7, 9]
        let frameCount = AVAudioFrameCount(Self.sampleRate * 0.36)
        var synthesized: [AVAudioPCMBuffer] = []
        synthesized.reserveCapacity(Self.noteCount)

        for i in 0..<Self.noteCount {
            let octaveOffset = Double(i / pentatonicSemitones.count) * 12.0
            let semitone = pentatonicSemitones[i % pentatonicSemitones.count] + octaveOffset + 3.0
            let baseFreq = 440.0 * pow(2.0, semitone / 12.0)

            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
                  let samples = buffer.floatChannelData?[0] else {
                continue
            }
            buffer.frameLength = frameCount

            var phase = 0.0
            let twoPi = 2.0 * Double.pi
            for frame in 0..<Int(frameCount) {
                let t = Double(frame) / Self.sampleRate
                // Gentle upward water-drop pitch chirp + rapid decay envelope.
                let instantaneousFreq = baseFreq * (1.0 + 0.30 * exp(-t * 58.0))
                phase += twoPi * instantaneousFreq / Self.sampleRate
                let fundamental = sin(phase) * exp(-t * 14.0)
                let overtone = 0.16 * sin(phase * 2.75) * exp(-t * 36.0)
                let attack = min(1.0, t * 720.0)
                samples[frame] = Float((fundamental + overtone) * attack * 0.15)
            }
            synthesized.append(buffer)
        }

        createdEngine.mainMixerNode.outputVolume = 0.52
        self.players = createdPlayers
        self.buffers = synthesized
        self.engine = createdEngine
    }
}
