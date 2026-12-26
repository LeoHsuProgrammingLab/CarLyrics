import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Keeps CarLyrics alive in the background across long CarPlay drives while Spotify plays:
/// - Synthesizes a 44.1 kHz PCM WAV with microscopic -90 dB dither (±1 LSB, totally inaudible)
///   so iOS `mediaserverd` never suspends the audio render thread as idle silence.
/// - Uses `.playback` + `[.mixWithOthers]` so it NEVER pauses, steals focus from, or ducks Spotify.
/// - Automatically recovers on CarPlay audio route switches, phone calls, Siri, media service resets,
///   and app background transitions.
@MainActor
public final class SilentAudioKeeper {
    #if os(iOS)
    private var audioPlayer: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    #endif
    public private(set) var isRunning: Bool = false

    public init() {}

    public var isAudioActuallyPlaying: Bool {
        #if os(iOS)
        return isRunning && (audioPlayer?.isPlaying == true)
        #else
        return isRunning
        #endif
    }

    public func start() {
        isRunning = true
        #if os(iOS)
        registerObserversIfNeeded()
        activateAndPlay()
        #endif
    }

    /// Watchdog called periodically while Drive Mode is active so route changes never kill background execution.
    public func ensurePlaying() {
        guard isRunning else { return }
        #if os(iOS)
        if audioPlayer?.isPlaying != true {
            activateAndPlay()
        }
        #endif
    }

    public func stop() {
        isRunning = false
        #if os(iOS)
        audioPlayer?.stop()
        audioPlayer = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    #if os(iOS)
    private func activateAndPlay() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true)

            if audioPlayer == nil {
                let wavData = Self.makeSilentWAVData(durationSeconds: 3, sampleRate: 44_100)
                let player = try AVAudioPlayer(data: wavData)
                player.numberOfLoops = -1
                player.volume = 0.05
                player.prepareToPlay()
                self.audioPlayer = player
            }
            if audioPlayer?.isPlaying != true {
                audioPlayer?.play()
            }
        } catch {
            print("[SilentAudioKeeper] Failed to activate background audio keeper: \(error)")
        }
    }

    private func registerObserversIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        // 1. Recover after phone calls, Siri, or navigation prompts
        let interruptionObs = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let typeVal = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else {
                return
            }
            if type == .ended {
                Task { @MainActor [weak self] in
                    self?.ensurePlaying()
                }
            }
        }

        // 2. Recover whenever audio route switches (iPhone speaker <-> CarPlay <-> Bluetooth!)
        let routeChangeObs = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                // Wait briefly for the new CarPlay route to settle, then resume silent keep-alive
                try? await Task.sleep(nanoseconds: 250_000_000)
                self.ensurePlaying()
            }
        }

        // 3. Rebuild player if iOS resets mediaserverd
        let resetObs = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.audioPlayer = nil
                self.activateAndPlay()
            }
        }

        // 4. Verify audio is actively running right as user locks phone or switches to Maps/Spotify
        let bgObs = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensurePlaying()
            }
        }

        observers = [interruptionObs, routeChangeObs, resetObs, bgObs]
    }
    #endif

    /// Synthesizes a valid 16-bit mono PCM WAV buffer with inaudible -90 dB (±1 LSB) dither
    /// so iOS does not auto-suspend the audio session as pure digital zero.
    public static func makeSilentWAVData(durationSeconds: Int, sampleRate: UInt32) -> Data {
        let numSamples = UInt32(max(1, durationSeconds)) * sampleRate
        let bytesPerSample: UInt16 = 2
        let numChannels: UInt16 = 1
        let dataByteCount = numSamples * UInt32(bytesPerSample)
        let chunkSize = 36 + dataByteCount
        let byteRate = sampleRate * UInt32(numChannels) * UInt32(bytesPerSample)
        let blockAlign = numChannels * bytesPerSample

        var data = Data(capacity: Int(44 + dataByteCount))
        data.append(contentsOf: "RIFF".utf8)
        data.append(littleEndianBytes(chunkSize))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(littleEndianBytes(UInt32(16)))       // Subchunk1Size (PCM)
        data.append(littleEndianBytes(UInt16(1)))        // AudioFormat = 1 (PCM)
        data.append(littleEndianBytes(numChannels))
        data.append(littleEndianBytes(sampleRate))
        data.append(littleEndianBytes(byteRate))
        data.append(littleEndianBytes(blockAlign))
        data.append(littleEndianBytes(UInt16(16)))       // BitsPerSample
        data.append(contentsOf: "data".utf8)
        data.append(littleEndianBytes(dataByteCount))

        // Fill with sub-audible ±1 LSB (1 / 32767 = -90.3 dBFS) sparse ticks
        var pcm = Data(count: Int(dataByteCount))
        pcm.withUnsafeMutableBytes { rawBuf in
            let samples = rawBuf.bindMemory(to: Int16.self)
            for i in stride(from: 0, to: samples.count, by: 64) {
                samples[i] = ((i / 64) % 2 == 0) ? Int16(1).littleEndian : Int16(-1).littleEndian
            }
        }
        data.append(pcm)
        return data
    }

    private static func littleEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var le = value.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }
}
