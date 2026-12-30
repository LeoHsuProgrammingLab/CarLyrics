import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Layer-1 audio keep-alive using `AVAudioEngine` + `AVAudioSourceNode` (strictly off the main thread):
/// - Generates mathematically non-zero -96 dBFS float32 samples directly in CoreAudio's render callback
///   so `mediaserverd` never suspends the graph as pure digital silence, while remaining 100% inaudible.
/// - Uses `.playback` + `[.mixWithOthers]` so it never pauses or ducks Spotify or Google Maps voice prompts.
/// - Auto-recovers on `AVAudioEngineConfigurationChange`, route switches, phone calls, and Siri.
@MainActor
public final class SilentAudioKeeper {
    #if os(iOS)
    private let worker = BackgroundAudioEngineWorker()
    private var observers: [NSObjectProtocol] = []
    #endif
    public private(set) var isRunning: Bool = false

    public init() {}

    public func start() {
        isRunning = true
        #if os(iOS)
        registerObserversIfNeeded()
        worker.start(forceRebuild: false)
        #endif
    }

    /// Periodic watchdog to ensure the audio graph stays running across CarPlay/Maps route changes.
    public func ensurePlaying() {
        guard isRunning else { return }
        #if os(iOS)
        worker.ensureRunning()
        #endif
    }

    public func stop() {
        isRunning = false
        #if os(iOS)
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        worker.stop()
        #endif
    }

    #if os(iOS)
    private func registerObserversIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        // 1. Recover after phone calls, Siri, or Google Maps voice prompts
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

        // 2. Recover whenever audio route switches (iPhone <-> CarPlay <-> Bluetooth)
        let routeChangeObs = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                self.worker.start(forceRebuild: true)
            }
        }

        // 3. Rebuild engine when CoreAudio hardware graph changes (e.g. Maps speech prompt ends)
        let configChangeObs = center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                try? await Task.sleep(nanoseconds: 150_000_000)
                self.worker.start(forceRebuild: true)
            }
        }

        // 4. Rebuild engine if iOS resets mediaserverd
        let resetObs = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.worker.start(forceRebuild: true)
            }
        }

        // 5. Verify running as app leaves foreground (e.g. switching to Google Maps)
        let bgObs = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensurePlaying()
            }
        }

        observers = [interruptionObs, routeChangeObs, configChangeObs, resetObs, bgObs]
    }
    #endif

    /// Kept for unit-test compatibility: synthesizes a valid 16-bit mono PCM WAV buffer.
    nonisolated public static func makeSilentWAVData(durationSeconds: Int, sampleRate: UInt32) -> Data {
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
        data.append(littleEndianBytes(UInt32(16)))
        data.append(littleEndianBytes(UInt16(1)))
        data.append(littleEndianBytes(numChannels))
        data.append(littleEndianBytes(sampleRate))
        data.append(littleEndianBytes(byteRate))
        data.append(littleEndianBytes(blockAlign))
        data.append(littleEndianBytes(UInt16(16)))
        data.append(contentsOf: "data".utf8)
        data.append(littleEndianBytes(dataByteCount))
        data.append(Data(count: Int(dataByteCount)))
        return data
    }

    nonisolated private static func littleEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var le = value.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }
}

#if os(iOS)
/// Runs `AVAudioSession` & `AVAudioEngine` strictly on a dedicated serial background queue
/// so the main thread is never blocked (`AVAudioSession Hang Risk` free).
private final class BackgroundAudioEngineWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.carlyrics.audioengine", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var shouldRun: Bool = false

    func start(forceRebuild: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.shouldRun = true
            if forceRebuild {
                self.teardownEngineOnQueue()
            }
            self.startEngineOnQueue()
        }
    }

    func ensureRunning() {
        queue.async { [weak self] in
            guard let self, self.shouldRun else { return }
            if self.engine?.isRunning != true {
                self.startEngineOnQueue()
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.shouldRun = false
            self.teardownEngineOnQueue()
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func teardownEngineOnQueue() {
        engine?.stop()
        if let node = sourceNode {
            engine?.detach(node)
        }
        sourceNode = nil
        engine = nil
    }

    private func startEngineOnQueue() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            if engine == nil {
                let newEngine = AVAudioEngine()
                let outputFormat = newEngine.outputNode.inputFormat(forBus: 0)
                let sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44_100
                let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!

                // Sub-audible -96 dBFS alternating float32 sample (completely inaudible, non-zero)
                var phase: Int = 0
                let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
                    let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
                    for buffer in ablPointer {
                        guard let ptr = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                        for i in 0..<Int(frameCount) {
                            phase &+= 1
                            ptr[i] = (phase & 1 == 0) ? 1.5e-5 : -1.5e-5
                        }
                    }
                    return noErr
                }

                newEngine.attach(node)
                newEngine.connect(node, to: newEngine.mainMixerNode, format: format)
                newEngine.mainMixerNode.outputVolume = 1.0
                newEngine.prepare()

                self.engine = newEngine
                self.sourceNode = node
            }

            if engine?.isRunning != true {
                try engine?.start()
            }
        } catch {
            print("[SilentAudioKeeper] AVAudioEngine start error: \(error)")
        }
    }
}
#endif
