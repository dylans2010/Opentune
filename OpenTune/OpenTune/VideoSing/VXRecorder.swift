import AVFoundation
import CoreImage
import Foundation

enum VXRecordError: LocalizedError {
    case noFrames
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFrames:
            return String(localized: "The recording had no camera frames and was not saved.")
        case .writerFailed(let detail):
            return String(localized: "The recording could not be finished. \(detail)")
        }
    }
}

/// Writes camera frames with the burned-in Sing overlay and the microphone
/// audio into one movie file. Called from the capture queues, so all shared
/// state is guarded by `lock`.
final class VXRecorder: @unchecked Sendable {
    private enum FinishOutcome {
        case success(URL)
        case failure(Error)
    }

    private let lock = NSLock()
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var outputURL: URL?
    private var content: VXOverlayContent
    private var isRecording = false
    private var includeAudio = false
    private var audioSampleRate: Double = 44_100
    private var audioChannels: Int = 1
    private var sessionStarted = false
    private var startPTS = CMTime.zero
    private var sourceStartPosition: Double = 0
    private var failure: Error?
    private var audioBuffersAppended = 0

    init(content: VXOverlayContent) {
        self.content = content
    }

    func updateContent(_ content: VXOverlayContent) {
        lock.lock()
        self.content = content
        lock.unlock()
    }

    func beginRecording(
        sourcePosition: Double,
        includeAudio: Bool,
        audioSampleRate: Double,
        audioChannels: Int
    ) -> URL {
        lock.lock()
        cancelLocked()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Listenify-Sing-\(UUID().uuidString).mp4")
        outputURL = url
        self.sourceStartPosition = sourcePosition
        self.includeAudio = includeAudio
        self.audioSampleRate = audioSampleRate > 0 ? audioSampleRate : 44_100
        self.audioChannels = max(1, audioChannels)
        writer = nil
        videoInput = nil
        audioInput = nil
        adaptor = nil
        sessionStarted = false
        startPTS = .zero
        failure = nil
        audioBuffersAppended = 0
        isRecording = true
        lock.unlock()
        return url
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        lock.lock()
        guard isRecording, failure == nil else {
            lock.unlock()
            return
        }

        if writer == nil {
            do {
                try setUpWriterLocked(
                    width: CVPixelBufferGetWidth(imageBuffer),
                    height: CVPixelBufferGetHeight(imageBuffer)
                )
            } catch {
                failure = error
                isRecording = false
                lock.unlock()
                return
            }
        }

        guard let writer, let videoInput, let adaptor, writer.status == .writing else {
            lock.unlock()
            return
        }

        if !sessionStarted {
            startPTS = pts
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }

        let elapsed = max(0, CMTimeGetSeconds(CMTimeSubtract(pts, startPTS)))
        let positionMs = Int64((sourceStartPosition + elapsed) * 1000)
        let contentSnapshot = content

        guard videoInput.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else {
            lock.unlock()
            return
        }

        var outputBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outputBuffer)
        guard status == kCVReturnSuccess, let outputBuffer else {
            lock.unlock()
            return
        }
        lock.unlock()

        VXOverlayRenderer.render(
            cameraFrame: imageBuffer,
            overlay: (contentSnapshot, elapsed, positionMs, 0),
            into: outputBuffer
        )

        lock.lock()
        if isRecording, writer.status == .writing {
            adaptor.append(outputBuffer, withPresentationTime: pts)
        }
        lock.unlock()
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        lock.lock()
        guard isRecording, sessionStarted, let writer, writer.status == .writing,
              let audioInput, audioInput.isReadyForMoreMediaData else {
            lock.unlock()
            return
        }
        if CMTimeCompare(pts, startPTS) < 0 {
            lock.unlock()
            return
        }
        if audioInput.append(sampleBuffer), audioInput.isReadyForMoreMediaData {
            audioBuffersAppended += 1
        }
        lock.unlock()
    }

    /// Finishes the movie and returns its temporary URL. Throws when no frames
    /// were recorded or the writer failed.
    func finish() async throws -> URL {
        let outcome = await prepareAndFinishWriting()
        switch outcome {
        case .success(let url):
            return url
        case .failure(let error):
            throw error
        }
    }

    func cancel() {
        lock.lock()
        cancelLocked()
        lock.unlock()
    }

    private func prepareAndFinishWriting() async -> FinishOutcome {
        let prepared = beginFinish()
        switch prepared {
        case .failure(let error):
            return .failure(error)
        case .success(let job):
            await withCheckedContinuation { continuation in
                job.writer.finishWriting {
                    continuation.resume()
                }
            }
            return completeFinish(job)
        }
    }

    private struct FinishJob {
        let writer: AVAssetWriter
        let url: URL
    }

    private func beginFinish() -> Result<FinishJob, Error> {
        lock.lock()
        defer { lock.unlock() }
        isRecording = false
        guard let writer, let url = outputURL else {
            let error = failure ?? VXRecordError.noFrames
            cleanupLocked()
            return .failure(error)
        }
        if let failure {
            cleanupLocked()
            return .failure(failure)
        }
        let hadSession = sessionStarted
        let videoInput = self.videoInput
        let audioInput = self.audioInput
        let hasAudio = audioBuffersAppended > 0
        self.writer = nil
        self.videoInput = nil
        self.adaptor = nil
        if !hasAudio { self.audioInput = nil }
        if !hadSession {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            cleanupLocked()
            return .failure(VXRecordError.noFrames)
        }
        videoInput?.markAsFinished()
        if hasAudio { audioInput?.markAsFinished() }
        return .success(FinishJob(writer: writer, url: url))
    }

    private func completeFinish(_ job: FinishJob) -> FinishOutcome {
        lock.lock()
        defer { lock.unlock() }
        if job.writer.status == .completed {
            audioInput = nil
            outputURL = nil
            failure = nil
            audioBuffersAppended = 0
            return .success(job.url)
        }
        try? FileManager.default.removeItem(at: job.url)
        cleanupLocked()
        return .failure(VXRecordError.writerFailed(job.writer.error?.localizedDescription ?? String(localized: "Unknown error.")))
    }

    private func setUpWriterLocked(width: Int, height: Int) throws {
        guard let url = outputURL else { throw VXRecordError.noFrames }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 6_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: attributes
        )
        guard writer.canAdd(videoInput) else {
            throw VXRecordError.writerFailed(String(localized: "The video writer refused the video input."))
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if includeAudio {
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: audioSampleRate,
                    AVNumberOfChannelsKey: audioChannels,
                    AVEncoderBitRateKey: 64_000 * audioChannels,
                ]
            )
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard writer.startWriting() else {
            throw VXRecordError.writerFailed(writer.error?.localizedDescription ?? String(localized: "The video writer could not start."))
        }

        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
        self.adaptor = adaptor
    }

    private func cancelLocked() {
        isRecording = false
        if let writer {
            writer.cancelWriting()
        }
        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
        }
        cleanupLocked()
    }

    private func cleanupLocked() {
        writer = nil
        videoInput = nil
        audioInput = nil
        adaptor = nil
        outputURL = nil
        sessionStarted = false
        failure = nil
        audioBuffersAppended = 0
    }
}
