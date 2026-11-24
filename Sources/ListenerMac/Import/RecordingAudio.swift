import AVFoundation
import ListenerCore

enum RecordingAudioError: Error, CustomStringConvertible {
    case noAudio(String)
    case unreadable(String, reason: String)

    var description: String {
        switch self {
        case .noAudio(let name):
            "There is no audio in \(name)."
        case .unreadable(let name, let reason):
            "Listener can't read the audio in \(name): \(reason)"
        }
    }
}

/// Getting a recording's audio into a form the recognizer reads: one channel, in a file
/// AVAudioFile can open. The recording itself is only ever read.
enum RecordingAudio {
    /// `file` itself when it is mono audio already. Anything else has its first audio
    /// track written to `folder` as 16 kHz mono: a video, and any stereo file, since the
    /// recognizer would take a stereo file's left channel and lose whoever is on the right.
    static func readable(_ file: URL, in folder: URL) async throws -> URL {
        if let audio = try? AVAudioFile(forReading: file), audio.processingFormat.channelCount == 1 {
            return file
        }
        let mixed = folder.appendingPathComponent("mono.wav")
        try await writeMono(from: file, to: mixed)
        return mixed
    }

    static func seconds(of audio: URL) throws -> Double {
        let file = try AVAudioFile(forReading: audio)
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private static func writeMono(from file: URL, to destination: URL) async throws {
        let name = file.lastPathComponent
        let asset = AVURLAsset(url: file)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw RecordingAudioError.unreadable(name, reason: ErrorText.describe(error))
        }
        guard let track = tracks.first else {
            throw RecordingAudioError.noAudio(name)
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: AudioChunk.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw RecordingAudioError.unreadable(name, reason: reader.error.map(ErrorText.describe) ?? "unknown error")
        }

        let writer = try WAVWriter(url: destination, sampleRate: AudioChunk.sampleRate)
        while let buffer = output.copyNextSampleBuffer() {
            guard !Task.isCancelled else {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer), CMBlockBufferGetDataLength(block) > 0 else {
                continue
            }
            let length = CMBlockBufferGetDataLength(block)
            var samples = [Int16](repeating: 0, count: length / MemoryLayout<Int16>.size)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else {
                throw RecordingAudioError.unreadable(name, reason: "its audio could not be copied (\(status))")
            }
            try writer.append(samples)
        }
        try writer.finish()
        guard reader.status == .completed else {
            let reason = reader.error.map(ErrorText.describe) ?? "it stopped early"
            throw RecordingAudioError.unreadable(name, reason: reason)
        }
    }
}
