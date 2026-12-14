import AVFoundation
import Foundation
import Observation

@Observable
final class VoiceManager {
    static let shared = VoiceManager()

    var isRecording = false
    var recordingSeconds: TimeInterval = 0
    var liveLevel: CGFloat = 0

    var playingMessageId: String?
    var playbackProgress: Double = 0
    var playbackCurrentTime: TimeInterval = 0
    var playbackDuration: TimeInterval = 0
    var isPlaying = false

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var recordingStart: Date?
    private var meterTask: Task<Void, Never>?
    private var rawMeters: [Float] = []

    private var player: AVAudioPlayer?
    private var playerTask: Task<Void, Never>?

    private init() {}

    // MARK: - Recording

    func startRecording() async -> Bool {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { return false }
        stopPlayback()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.record()
            recorder = rec
            recordingURL = url
            recordingStart = Date()
            rawMeters = []
            recordingSeconds = 0
            liveLevel = 0
            isRecording = true

            meterTask?.cancel()
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let rec = self.recorder, rec.isRecording else { break }
                    rec.updateMeters()
                    let db = rec.averagePower(forChannel: 0)
                    let norm = max(0, min(1, (db + 50) / 50))
                    self.rawMeters.append(norm)
                    self.liveLevel = CGFloat(norm)
                    if let start = self.recordingStart {
                        self.recordingSeconds = Date().timeIntervalSince(start)
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            return true
        } catch {
            return false
        }
    }

    func cancelRecording() {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
        recordingURL = nil
        isRecording = false
        recordingSeconds = 0
        liveLevel = 0
    }

    func finishRecording() -> (data: Data, durationMs: Int, waveform: [Int])? {
        meterTask?.cancel()
        meterTask = nil
        guard let rec = recorder, let url = recordingURL else { return nil }
        let durationMs = max(300, Int((Date().timeIntervalSince(recordingStart ?? Date())) * 1000))
        rec.stop()
        recorder = nil
        isRecording = false
        recordingSeconds = 0
        liveLevel = 0

        defer {
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
        guard durationMs >= 400, let data = try? Data(contentsOf: url), !data.isEmpty else {
            return nil
        }
        return (data, durationMs, Self.resampleWaveform(rawMeters, count: 100, maxValue: 31))
    }

    static func resampleWaveform(_ samples: [Float], count: Int, maxValue: Int) -> [Int] {
        guard !samples.isEmpty else { return Array(repeating: 4, count: count) }
        var output = [Int]()
        output.reserveCapacity(count)
        for i in 0..<count {
            let idx = min(samples.count - 1, (i * samples.count) / count)
            let clamped = max(0, min(1, samples[idx]))
            output.append(max(2, Int(round(clamped * Float(maxValue)))))
        }
        return output
    }

    // MARK: - Playback

    func togglePlay(messageId: String, url: URL) async {
        if playingMessageId == messageId && isPlaying {
            stopPlayback()
            return
        }
        stopPlayback()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            let localURL = try await MediaCache.shared.downloadFile(from: url, fileName: "voice-\(messageId).m4a")
            let audioPlayer = try AVAudioPlayer(contentsOf: localURL)
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            player = audioPlayer
            playingMessageId = messageId
            isPlaying = true
            playbackProgress = 0
            playbackCurrentTime = 0
            playbackDuration = audioPlayer.duration

            playerTask?.cancel()
            playerTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let p = self.player else { break }
                    if !p.isPlaying {
                        self.stopPlayback()
                        break
                    }
                    self.playbackCurrentTime = p.currentTime
                    self.playbackDuration = p.duration
                    self.playbackProgress = p.duration > 0 ? p.currentTime / p.duration : 0
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        } catch {
            stopPlayback()
        }
    }

    func seek(messageId: String, progress: Double) {
        guard playingMessageId == messageId, let p = player, p.duration > 0 else { return }
        let clamped = max(0, min(1, progress))
        p.currentTime = p.duration * clamped
        playbackCurrentTime = p.currentTime
        playbackProgress = clamped
        Haptics.selection()
    }

    func stopPlayback() {
        playerTask?.cancel()
        playerTask = nil
        player?.stop()
        player = nil
        isPlaying = false
        playbackProgress = 0
        playbackCurrentTime = 0
        playbackDuration = 0
        playingMessageId = nil
    }
}
