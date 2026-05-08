import AVFoundation
import Foundation

/// Audio storage format for recordings.
enum AudioStorageFormat: String, CaseIterable, Identifiable {
    case wav = "wav"
    case m4a = "m4a"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wav: return "WAV (Lossless)"
        case .m4a: return "M4A / AAC (Compact)"
        }
    }

    var description: String {
        switch self {
        case .wav: return "~1.9 MB/min — lossless, largest files. Best for archival quality."
        case .m4a: return "~0.1 MB/min — compressed, 20× smaller. Great for long recordings."
        }
    }

    var fileExtension: String { rawValue }
    var filename: String { "recording.\(rawValue)" }
}


/// Captures microphone audio, properly resamples to 16kHz mono Int16 PCM.
/// No device switching (causes crashes), no gain (causes distortion).
/// If the mic is too quiet, the API should still detect speech.
final class AudioCaptureManager {
    private let engine = AVAudioEngine()
    private var isCapturing = false

    var onAudioChunk: ((String) -> Void)?
    var onAudioLevel: ((Float) -> Void)?

    /// Debug: raw PCM file (s16le, 16kHz, mono)
    private var debugFile: FileHandle?
    private var debugPath: String?

    /// Public: path to the last recording (set after stopCapture)
    private(set) var lastRecordingPath: String?

    /// The target format: 16kHz mono Float32
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    func startCapture() throws {
        guard !isCapturing else { return }

        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        engine.reset()

        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0 else {
            throw AudioCaptureError.noMicrophone
        }

        print("[AudioCapture] Hardware: \(hwFormat.sampleRate)Hz, \(hwFormat.channelCount)ch")

        guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            throw AudioCaptureError.noMicrophone
        }

        // Save recordings to DataDirectory/recordings/{timestamp}/
        let baseDir = DataDirectory.recordings

        let ts = Self.timestampString()
        let sessionDir = "\(baseDir)/\(ts)"
        try? FileManager.default.createDirectory(atPath: sessionDir, withIntermediateDirectories: true)

        let path = "\(sessionDir)/recording.raw"
        FileManager.default.createFile(atPath: path, contents: nil)
        debugFile = FileHandle(forWritingAtPath: path)
        debugPath = path
        print("[AudioCapture] Recording → \(sessionDir)/")

        // Tap at native format
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: hwFormat) { [weak self] buffer, _ in
            self?.processWithConverter(buffer, converter: converter)
        }

        engine.prepare()
        try engine.start()
        isCapturing = true
        print("[AudioCapture] Started (no gain, proper resampling)")
    }

    func stopCapture() {
        guard isCapturing else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isCapturing = false
        debugFile?.closeFile()
        // lastRecordingPath = the session folder
        if let rawPath = debugPath {
            let sessionDir = (rawPath as NSString).deletingLastPathComponent
            lastRecordingPath = sessionDir
            let size = (try? FileManager.default.attributesOfItem(atPath: rawPath)[.size] as? Int) ?? 0
            print("[AudioCapture] Saved: \(rawPath) (\(size/1024)KB, ~\(size / (16000*2))s)")

            let format = SpeakmoreConfig.audioStorageFormat
            let outputPath = "\(sessionDir)/\(format.filename)"
            convertRawToFinal(rawPath: rawPath, outputPath: outputPath, format: format)
        }
        debugFile = nil
        debugPath = nil
    }

    /// Convert raw s16le PCM to the chosen format (background).
    private func convertRawToFinal(rawPath: String, outputPath: String, format: AudioStorageFormat) {
        DispatchQueue.global(qos: .utility).async {
            guard let pcmData = try? Data(contentsOf: URL(fileURLWithPath: rawPath)) else {
                print("[AudioCapture] Failed to read raw file: \(rawPath)")
                return
            }
            guard !pcmData.isEmpty else {
                print("[AudioCapture] Raw file is empty, skipping conversion")
                return
            }

            switch format {
            case .wav:
                let wavData = Self.createWAV(from: pcmData)
                do {
                    try wavData.write(to: URL(fileURLWithPath: outputPath))
                    try? FileManager.default.removeItem(atPath: rawPath)
                    print("[AudioCapture] Exported WAV: \(outputPath) (\(wavData.count / 1024)KB)")
                } catch {
                    print("[AudioCapture] WAV write error: \(error)")
                }

            case .m4a:
                if Self.createM4A(from: pcmData, outputPath: outputPath) {
                    try? FileManager.default.removeItem(atPath: rawPath)
                    let size = (try? FileManager.default.attributesOfItem(atPath: outputPath)[.size] as? Int) ?? 0
                    print("[AudioCapture] Exported M4A: \(outputPath) (\(size / 1024)KB)")
                } else {
                    // Fallback to WAV if AAC encoding fails
                    let wavPath = (outputPath as NSString).deletingPathExtension + ".wav"
                    let wavData = Self.createWAV(from: pcmData)
                    try? wavData.write(to: URL(fileURLWithPath: wavPath))
                    try? FileManager.default.removeItem(atPath: rawPath)
                    print("[AudioCapture] M4A failed, fell back to WAV: \(wavPath)")
                }
            }
        }
    }

    /// Wrap raw PCM 16kHz mono Int16 data in a WAV header.
    static func createWAV(from pcmData: Data) -> Data {
        let sampleRate: UInt32 = 16000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 + dataSize

        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })  // subchunk1 size
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })   // PCM format
        wav.append(withUnsafeBytes(of: channels.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })
        wav.append("data".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        wav.append(pcmData)
        return wav
    }

    /// Encode raw PCM to AAC in an M4A container using AVFoundation.
    static func createM4A(from pcmData: Data, outputPath: String) -> Bool {
        let sampleRate: Double = 16000
        let channels: UInt32 = 1

        guard let inputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                               sampleRate: sampleRate,
                                               channels: AVAudioChannelCount(channels),
                                               interleaved: true) else {
            print("[AudioCapture] Failed to create input format")
            return false
        }

        var outputDesc = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let outputFormat = AVAudioFormat(streamDescription: &outputDesc) else {
            print("[AudioCapture] Failed to create AAC output format")
            return false
        }

        try? FileManager.default.removeItem(atPath: outputPath)

        do {
            let outputFile = try AVAudioFile(
                forWriting: URL(fileURLWithPath: outputPath),
                settings: outputFormat.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )

            guard let converter = AVAudioConverter(from: inputFormat, to: outputFile.processingFormat) else {
                print("[AudioCapture] Failed to create AVAudioConverter for AAC")
                return false
            }

            let frameCount = AVAudioFrameCount(pcmData.count / 2)
            guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frameCount) else {
                return false
            }
            inputBuffer.frameLength = frameCount

            pcmData.withUnsafeBytes { rawBuf in
                if let src = rawBuf.baseAddress {
                    memcpy(inputBuffer.int16ChannelData![0], src, pcmData.count)
                }
            }

            let outputFrameCapacity = AVAudioFrameCount(Double(frameCount) * outputFile.processingFormat.sampleRate / sampleRate) + 1024
            guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: outputFile.processingFormat,
                                                           frameCapacity: outputFrameCapacity) else {
                return false
            }

            var error: NSError?
            var consumed = false
            converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                if consumed { outStatus.pointee = .endOfStream; return nil }
                consumed = true
                outStatus.pointee = .haveData
                return inputBuffer
            }

            if let error = error {
                print("[AudioCapture] AAC conversion error: \(error)")
                return false
            }

            try outputFile.write(from: convertedBuffer)
            return true
        } catch {
            print("[AudioCapture] M4A write error: \(error)")
            return false
        }
    }

    static func timestampString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f.string(from: Date())
    }

    private func processWithConverter(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1

        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                                   frameCapacity: outputFrameCount) else { return }

        var error: NSError?
        var consumed = false

        converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if consumed { outStatus.pointee = .noDataNow; return nil }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        let frameCount = Int(outputBuffer.frameLength)
        guard frameCount > 0, let floatData = outputBuffer.floatChannelData else { return }

        let channel = floatData[0]

        // NO GAIN — send the raw signal as-is
        var int16Samples = [Int16](repeating: 0, count: frameCount)
        var sumSq: Float = 0

        for i in 0..<frameCount {
            let sample = channel[i]
            let clamped = max(-1.0, min(1.0, sample))
            int16Samples[i] = Int16(clamped * Float(Int16.max))
            sumSq += sample * sample
        }

        let rms = sqrt(sumSq / Float(frameCount))
        onAudioLevel?(min(1.0, rms * 20.0))

        int16Samples.withUnsafeBufferPointer { ptr in
            debugFile?.write(Data(UnsafeRawBufferPointer(ptr)))
        }

        let data = int16Samples.withUnsafeBufferPointer { ptr in
            Data(buffer: UnsafeBufferPointer(
                start: UnsafeRawPointer(ptr.baseAddress!).assumingMemoryBound(to: UInt8.self),
                count: frameCount * 2
            ))
        }
        onAudioChunk?(data.base64EncodedString())
    }
}

enum AudioCaptureError: Error, LocalizedError {
    case noMicrophone
    var errorDescription: String? {
        "No microphone detected or permission denied."
    }
}
