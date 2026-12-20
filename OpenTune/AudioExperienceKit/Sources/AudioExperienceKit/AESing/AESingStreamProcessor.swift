import Foundation
import AVFoundation

/// Streaming PCM decoder that converts any decodable local audio file to 44.1 kHz stereo float in bounded chunks.
final class AESingPCMReader {
    private let file: AVAudioFile
    private let converter: AVAudioConverter?
    private let inputBuffer: AVAudioPCMBuffer
    private let outputBuffer: AVAudioPCMBuffer
    private let chunkFrames: AVAudioFrameCount
    private var inputEOF = false
    private var finished = false

    init(url: URL, startSeconds: Double, targetSampleRate: Double, chunkFrames: AVAudioFrameCount = 8192) throws {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AESingEngineError.undecodableFile(error.localizedDescription)
        }
        self.file = file
        self.chunkFrames = chunkFrames
        let sourceFormat = file.processingFormat
        guard sourceFormat.sampleRate > 0, sourceFormat.channelCount > 0,
              let targetFormat = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32, sampleRate: targetSampleRate, channels: 2, interleaved: false
              ) else {
            throw AESingEngineError.undecodableFile("Unsupported audio format.")
        }
        if startSeconds > 0 {
            let startFrame = AVAudioFramePosition(max(0, startSeconds) * sourceFormat.sampleRate)
            file.framePosition = min(file.length, max(0, startFrame))
        }
        if sourceFormat.sampleRate == targetSampleRate,
           sourceFormat.channelCount == 2,
           sourceFormat.commonFormat == .pcmFormatFloat32,
           !sourceFormat.isInterleaved {
            self.converter = nil
            guard let buffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: chunkFrames) else {
                throw AESingEngineError.undecodableFile("Could not allocate the decode buffer.")
            }
            self.inputBuffer = buffer
            self.outputBuffer = buffer
        } else {
            guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
                  let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkFrames),
                  let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: chunkFrames) else {
                throw AESingEngineError.undecodableFile("Could not create the audio converter.")
            }
            self.converter = converter
            self.inputBuffer = input
            self.outputBuffer = output
        }
    }

    func read() throws -> (left: [Float], right: [Float])? {
        if finished { return nil }
        if converter == nil {
            outputBuffer.frameLength = 0
            let remaining = file.length - file.framePosition
            guard remaining > 0 else {
                finished = true
                return nil
            }
            let count = AVAudioFrameCount(clamping: min(Int64(chunkFrames), remaining))
            try file.read(into: outputBuffer, frameCount: count)
            let frames = Int(outputBuffer.frameLength)
            if frames > 0 { return try copyOutput(frames: frames) }
            finished = true
            return nil
        }
        while true {
            guard let converter else { return nil }
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { [weak self] _, statusOut in
                guard let self else {
                    statusOut.pointee = .endOfStream
                    return nil
                }
                if self.inputEOF {
                    statusOut.pointee = .endOfStream
                    return nil
                }
                self.inputBuffer.frameLength = 0
                let remaining = self.file.length - self.file.framePosition
                guard remaining > 0 else {
                    self.inputEOF = true
                    statusOut.pointee = .endOfStream
                    return nil
                }
                do {
                    let count = AVAudioFrameCount(clamping: min(Int64(self.inputBuffer.frameCapacity), remaining))
                    try self.file.read(into: self.inputBuffer, frameCount: count)
                } catch {
                    self.inputEOF = true
                    statusOut.pointee = .endOfStream
                    return nil
                }
                if self.inputBuffer.frameLength == 0 {
                    self.inputEOF = true
                    statusOut.pointee = .endOfStream
                    return nil
                }
                statusOut.pointee = .haveData
                return self.inputBuffer
            }
            if status == .error {
                throw AESingEngineError.undecodableFile(conversionError?.localizedDescription ?? "Audio conversion failed.")
            }
            let frames = Int(outputBuffer.frameLength)
            if frames > 0 {
                return try copyOutput(frames: frames)
            }
            if status == .endOfStream || status == .inputRanDry {
                finished = true
                return nil
            }
        }
    }

    private func copyOutput(frames: Int) throws -> (left: [Float], right: [Float]) {
        guard let channels = outputBuffer.floatChannelData else {
            throw AESingEngineError.undecodableFile("Decoded audio has no float channels.")
        }
        let left = Array(UnsafeBufferPointer(start: channels[0], count: frames))
        let right = Array(UnsafeBufferPointer(start: channels[1], count: frames))
        return (left, right)
    }
}

/// Progressive streaming separation pipeline:
/// decoded PCM -> original ring -> overlapping neural windows -> overlap-add -> separated ring.
/// No full-song pre-pass, no disk output and no cache is ever produced.
final class AESingStreamProcessor: @unchecked Sendable {
    private final class Token: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.withLock { cancelled = true } }
        var isCancelled: Bool { lock.withLock { cancelled } }
        func check() throws { if isCancelled { throw AESingEngineError.cancelled } }
    }

    private let lock = NSLock()
    private var token: Token?
    private var task: Task<Void, Never>?
    private var failureHandler: (@Sendable (Error) -> Void)?

    private let descriptor: AESingModelDescriptor
    private let originalRing: AESingRingBuffer
    private let processedRing: AESingRingBuffer
    private let inference: AESingInferenceEngine
    private let diagnostics: AESingDiagnostics
    private let quality: AESingQualityManager
    private let resources: AESingResourceManager

    init(
        descriptor: AESingModelDescriptor,
        originalRing: AESingRingBuffer,
        processedRing: AESingRingBuffer,
        inference: AESingInferenceEngine,
        diagnostics: AESingDiagnostics,
        quality: AESingQualityManager,
        resources: AESingResourceManager
    ) {
        self.descriptor = descriptor
        self.originalRing = originalRing
        self.processedRing = processedRing
        self.inference = inference
        self.diagnostics = diagnostics
        self.quality = quality
        self.resources = resources
    }

    func setFailureHandler(_ handler: @escaping @Sendable (Error) -> Void) {
        lock.withLock { failureHandler = handler }
    }

    func cancel() {
        let (oldToken, oldTask) = lock.withLock {
            let t = token
            let running = task
            token = nil
            task = nil
            return (t, running)
        }
        oldToken?.cancel()
        oldTask?.cancel()
    }

    func start(url: URL, startSeconds: Double) throws {
        cancel()
        let reader = try AESingPCMReader(url: url, startSeconds: startSeconds, targetSampleRate: descriptor.sampleRate)
        let newToken = Token()
        lock.withLock { token = newToken }
        let descriptor = descriptor
        let diagnostics = diagnostics
        let quality = quality
        let resources = resources
        let inference = inference
        let originalRing = originalRing
        let processedRing = processedRing

        let running = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let start = CFAbsoluteTimeGetCurrent()
                let hop = descriptor.hopSamples
                let segment = descriptor.segmentSamples
                var windowLeft = [Float]()
                var windowRight = [Float]()
                windowLeft.reserveCapacity(segment + 8192)
                windowRight.reserveCapacity(segment + 8192)
                var pending: (vL: [Float], vR: [Float], iL: [Float], iR: [Float])?
                var totalDecoded = 0
                var written = 0
                var firstBlockRecorded = false
                var lastRealTimeFactor: Double?

                func writeOriginal(_ left: [Float], _ right: [Float]) throws {
                    var offset = 0
                    left.withUnsafeBufferPointer { lp in
                        right.withUnsafeBufferPointer { rp in
                            guard let lb = lp.baseAddress, let rb = rp.baseAddress else { return }
                            while offset < left.count {
                                if newToken.isCancelled { return }
                                let n = originalRing.write(left: lb + offset, right: rb + offset, frames: left.count - offset)
                                offset += n
                                if n == 0 { Thread.sleep(forTimeInterval: 0.002) }
                            }
                        }
                    }
                    try newToken.check()
                }

                func writeProcessed(_ p: (vL: [Float], vR: [Float], iL: [Float], iR: [Float]), count: Int) throws {
                    guard count > 0 else { return }
                    let n = min(count, p.vL.count)
                    var offset = 0
                    p.vL.withUnsafeBufferPointer { vlp in
                        p.vR.withUnsafeBufferPointer { vrp in
                            p.iL.withUnsafeBufferPointer { ilp in
                                p.iR.withUnsafeBufferPointer { irp in
                                    guard let vlb = vlp.baseAddress, let vrb = vrp.baseAddress,
                                          let ilb = ilp.baseAddress, let irb = irp.baseAddress else { return }
                                    while offset < n {
                                        if newToken.isCancelled { return }
                                        let wrote = processedRing.write(
                                            vocalL: vlb + offset, vocalR: vrb + offset,
                                            instrumentalL: ilb + offset, instrumentalR: irb + offset,
                                            frames: n - offset
                                        )
                                        offset += wrote
                                        if wrote == 0 { Thread.sleep(forTimeInterval: 0.002) }
                                    }
                                }
                            }
                        }
                    }
                    try newToken.check()
                }

                func crossfadeBlock(
                    previous: (vL: [Float], vR: [Float], iL: [Float], iR: [Float]),
                    current: (vL: [Float], vR: [Float], iL: [Float], iR: [Float]),
                    overlap: Int
                ) -> (vL: [Float], vR: [Float], iL: [Float], iR: [Float]) {
                    let count = min(overlap, min(previous.vL.count, current.vL.count))
                    var out = (
                        vL: [Float](repeating: 0, count: overlap), vR: [Float](repeating: 0, count: overlap),
                        iL: [Float](repeating: 0, count: overlap), iR: [Float](repeating: 0, count: overlap)
                    )
                    for i in 0..<count {
                        let t = Float(i) / Float(max(1, overlap))
                        let angle = t * Float.pi / 2
                        let a = cos(angle), b = sin(angle)
                        let wa = a * a, wb = b * b
                        out.vL[i] = previous.vL[i] * wa + current.vL[i] * wb
                        out.vR[i] = previous.vR[i] * wa + current.vR[i] * wb
                        out.iL[i] = previous.iL[i] * wa + current.iL[i] * wb
                        out.iR[i] = previous.iR[i] * wa + current.iR[i] * wb
                    }
                    return out
                }

                while true {
                    try newToken.check()
                    let chunk = try reader.read()
                    if let chunk {
                        totalDecoded += chunk.left.count
                        try writeOriginal(chunk.left, chunk.right)
                        windowLeft.append(contentsOf: chunk.left)
                        windowRight.append(contentsOf: chunk.right)
                    }
                    let eof = chunk == nil
                    while windowLeft.count >= segment || (eof && !windowLeft.isEmpty) {
                        try newToken.check()
                        let available = min(segment, windowLeft.count)
                        var segL = Array(windowLeft.prefix(available))
                        var segR = Array(windowRight.prefix(available))
                        if available < segment {
                            segL.append(contentsOf: [Float](repeating: 0, count: segment - available))
                            segR.append(contentsOf: [Float](repeating: 0, count: segment - available))
                        }
                        let separated: (vocalLeft: [Float], vocalRight: [Float], instrumentalLeft: [Float], instrumentalRight: [Float])
                        if resources.allowsProcessing(realTimeFactor: lastRealTimeFactor) {
                            let inferenceStart = CFAbsoluteTimeGetCurrent()
                            do {
                                let result = try inference.separateSegment(left: segL, right: segR)
                                let inferenceSeconds = CFAbsoluteTimeGetCurrent() - inferenceStart
                                diagnostics.recordInference(seconds: inferenceSeconds)
                                let rtf = inferenceSeconds / (Double(hop) / descriptor.sampleRate)
                                lastRealTimeFactor = rtf
                                quality.observe(realTimeFactor: rtf, thermalPressure: resources.thermalPressure)
                                separated = result
                            } catch {
                                // Keep the engine alive: pass the original mix through this window and retry next time.
                                diagnostics.recordError(error.localizedDescription)
                                separated = (vocalLeft: [Float](repeating: 0, count: segment),
                                             vocalRight: [Float](repeating: 0, count: segment),
                                             instrumentalLeft: segL, instrumentalRight: segR)
                                lastRealTimeFactor = nil
                                try? await Task.sleep(nanoseconds: 50_000_000)
                            }
                        } else {
                            // Thermal or pressure throttling: bypass separation for this window but keep audio playing.
                            separated = (vocalLeft: [Float](repeating: 0, count: segment),
                                         vocalRight: [Float](repeating: 0, count: segment),
                                         instrumentalLeft: segL, instrumentalRight: segR)
                            lastRealTimeFactor = nil
                            try? await Task.sleep(nanoseconds: 30_000_000)
                        }
                        try newToken.check()

                        let current = (
                            vL: Array(separated.vocalLeft.prefix(hop)),
                            vR: Array(separated.vocalRight.prefix(hop)),
                            iL: Array(separated.instrumentalLeft.prefix(hop)),
                            iR: Array(separated.instrumentalRight.prefix(hop))
                        )
                        let block: (vL: [Float], vR: [Float], iL: [Float], iR: [Float])
                        if let pending {
                            block = crossfadeBlock(previous: pending, current: current, overlap: hop)
                        } else {
                            block = current
                        }
                        try writeProcessed(block, count: hop)
                        written += hop
                        if !firstBlockRecorded {
                            firstBlockRecorded = true
                            diagnostics.recordActivationLatency(seconds: CFAbsoluteTimeGetCurrent() - start)
                        }
                        diagnostics.recordProcessedAudio(seconds: Double(hop) / descriptor.sampleRate)
                        pending = (
                            vL: Array(separated.vocalLeft[hop..<segment]),
                            vR: Array(separated.vocalRight[hop..<segment]),
                            iL: Array(separated.instrumentalLeft[hop..<segment]),
                            iR: Array(separated.instrumentalRight[hop..<segment])
                        )
                        let drop = min(hop, windowLeft.count)
                        windowLeft.removeFirst(drop)
                        windowRight.removeFirst(drop)
                    }
                    if eof { break }
                }
                // Flush the overlap tail: exact frame count equals decoded frames.
                let remaining = min(max(0, totalDecoded - written), pending?.vL.count ?? 0)
                if let pending, remaining > 0 {
                    try writeProcessed(pending, count: remaining)
                    written += remaining
                }
                try newToken.check()
            } catch is CancellationError {
                // Superseded session.
            } catch AESingEngineError.cancelled {
                // Superseded session.
            } catch {
                if !newToken.isCancelled {
                    diagnostics.recordError(error.localizedDescription)
                    self?.lock.withLock { self?.failureHandler }?(error)
                }
            }
        }
        lock.withLock { task = running }
    }
}
