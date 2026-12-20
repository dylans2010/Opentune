import AVFoundation
import OpenTuneCore
import SwiftUI
import UIKit

/// Receives capture output on the video and audio queues and hands the sample
/// buffers to the recorder. Kept off the main actor so capture never waits on UI.
private final class VXCaptureOutputDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let recorder: VXRecorder

    init(recorder: VXRecorder) {
        self.recorder = recorder
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if CMSampleBufferGetImageBuffer(sampleBuffer) != nil {
            recorder.appendVideo(sampleBuffer)
        } else {
            recorder.appendAudio(sampleBuffer)
        }
    }
}

/// A sendable box so the capture session can cross onto the session queue
/// without weakening the session's single-owner discipline.
private final class VXSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
}

private struct VXCaptureSetupResult: Sendable {
    var errorMessage: String?
    var audioSampleRate: Double = 44_100
    var audioChannels: Int = 1
}

/// Front-camera Sing screen: live camera preview with the song identity, the
/// timed lyrics on the lower half and a recording control. Finishing a
/// recording burns the same overlay into the movie and saves it to Photos.
@MainActor
final class VXCameraController: UIViewController {
    private let player: Player
    private let song: Song
    private let onClose: () -> Void
    private let model: VXSessionModel
    private let recorder: VXRecorder
    private let captureDelegate: VXCaptureOutputDelegate

    private let sessionBox = VXSessionBox()
    private var session: AVCaptureSession { sessionBox.session }
    private let sessionQueue = DispatchQueue(label: "com.opentune.videoSing.session")
    private let videoQueue = DispatchQueue(label: "com.opentune.videoSing.video")
    private let audioQueue = DispatchQueue(label: "com.opentune.videoSing.audio")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isSessionConfigured = false
    private var isSessionRunning = false
    private var hasAudioPermission = false
    private var audioSampleRate: Double = 44_100
    private var audioChannels: Int = 1
    private var elapsedTask: Task<Void, Never>?
    private var recordingStartDate: Date?
    private var didAppearOnce = false

    init(player: Player, song: Song, onClose: @escaping () -> Void) {
        self.player = player
        self.song = song
        self.onClose = onClose
        let content = VXOverlayContentBuilder.make(
            song: song,
            lyrics: player.lyrics,
            artwork: nil,
            tint: nil
        )
        self.model = VXSessionModel(content: content, progress: player.progress)
        self.recorder = VXRecorder(content: content)
        self.captureDelegate = VXCaptureOutputDelegate(recorder: recorder)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        previewLayer = preview

        let overlay = VXOverlayView(
            model: model,
            progress: player.progress,
            onClose: { [weak self] in self?.closeCamera() },
            onToggleRecording: { [weak self] in self?.toggleRecording() }
        )
        let host = UIHostingController(rootView: overlay)
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        loadArtwork()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        guard !didAppearOnce else { return }
        didAppearOnce = true
        Task { await startCamera() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        stopSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    private func loadArtwork() {
        let song = self.song
        let model = self.model
        Task { [weak self] in
            guard let url = song.thumbnailUrl.artworkAt(Art.row) else { return }
            let image = await ArtworkImageCache.shared.image(for: url, maxPixelSize: Art.player)
            var tint: UIColor?
            if let image, let color = await ArtworkColorExtractor.shared.dominantColor(for: image, cacheKey: url.absoluteString) {
                tint = UIColor(color)
            }
            guard let self, !Task.isCancelled else { return }
            let content = VXOverlayContentBuilder.make(
                song: song,
                lyrics: self.player.lyrics,
                artwork: image,
                tint: tint
            )
            model.content = content
            self.recorder.updateContent(content)
        }
    }

    private func startCamera() async {
        let videoGranted = await Self.requestAccess(for: .video)
        guard videoGranted else {
            model.cameraPermissionDenied = true
            return
        }
        hasAudioPermission = await Self.requestAccess(for: .audio)

        let sessionBox = self.sessionBox
        let delegate = self.captureDelegate
        let videoQueue = self.videoQueue
        let audioQueue = self.audioQueue
        let includeAudio = self.hasAudioPermission
        let result: VXCaptureSetupResult = await withCheckedContinuation { continuation in
            sessionQueue.async {
                let session = sessionBox.session
                session.beginConfiguration()
                session.sessionPreset = .high

                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) ?? AVCaptureDevice.default(for: .video),
                      let videoInput = try? AVCaptureDeviceInput(device: device),
                      session.canAddInput(videoInput) else {
                    session.commitConfiguration()
                    continuation.resume(returning: VXCaptureSetupResult(errorMessage: String(localized: "The front camera is not available right now.")))
                    return
                }
                session.addInput(videoInput)

                let videoOutput = AVCaptureVideoDataOutput()
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.setSampleBufferDelegate(delegate, queue: videoQueue)
                guard session.canAddOutput(videoOutput) else {
                    session.commitConfiguration()
                    continuation.resume(returning: VXCaptureSetupResult(errorMessage: String(localized: "The camera output could not be configured.")))
                    return
                }
                session.addOutput(videoOutput)
                if let connection = videoOutput.connection(with: .video) {
                    if connection.isVideoRotationAngleSupported(90) {
                        connection.videoRotationAngle = 90
                    }
                    if connection.isVideoMirroringSupported {
                        connection.automaticallyAdjustsVideoMirroring = false
                        connection.isVideoMirrored = true
                    }
                }

                var audioRate = 44_100.0
                var audioChannels = 1
                if includeAudio,
                   let audioDevice = AVCaptureDevice.default(for: .audio),
                   let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
                   session.canAddInput(audioInput) {
                    session.addInput(audioInput)
                    let description = audioInput.device.activeFormat.formatDescription
                    if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                        if asbd.mSampleRate > 0 { audioRate = asbd.mSampleRate }
                        if asbd.mChannelsPerFrame > 0 { audioChannels = Int(asbd.mChannelsPerFrame) }
                    }
                    let audioOutput = AVCaptureAudioDataOutput()
                    audioOutput.setSampleBufferDelegate(delegate, queue: audioQueue)
                    if session.canAddOutput(audioOutput) {
                        session.addOutput(audioOutput)
                    }
                }

                session.commitConfiguration()
                session.startRunning()
                continuation.resume(returning: VXCaptureSetupResult(
                    errorMessage: nil,
                    audioSampleRate: audioRate,
                    audioChannels: audioChannels
                ))
            }
        }

        audioSampleRate = result.audioSampleRate
        audioChannels = result.audioChannels
        isSessionConfigured = result.errorMessage == nil
        isSessionRunning = isSessionConfigured
        if result.errorMessage != nil {
            model.cameraUnavailable = true
        }
        configurePreviewConnection()
    }

    private func configurePreviewConnection() {
        guard let connection = previewLayer?.connection else { return }
        if connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }

    private static func requestAccess(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: mediaType) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func toggleRecording() {
        guard isSessionConfigured, !model.isSaving else { return }
        if model.isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        let startPosition = player.position
        _ = recorder.beginRecording(
            sourcePosition: startPosition,
            includeAudio: hasAudioPermission,
            audioSampleRate: audioSampleRate,
            audioChannels: audioChannels
        )
        model.elapsed = 0
        model.isRecording = true
        model.errorMessage = nil
        recordingStartDate = Date()
        elapsedTask?.cancel()
        elapsedTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, self.model.isRecording, let start = self.recordingStartDate else { return }
                self.model.elapsed = Date().timeIntervalSince(start)
            }
        }
        Haptics.impact(.medium)
    }

    private func stopRecording() {
        elapsedTask?.cancel()
        elapsedTask = nil
        let finalElapsed = recordingStartDate.map { Date().timeIntervalSince($0) } ?? model.elapsed
        recordingStartDate = nil
        model.elapsed = finalElapsed
        model.isRecording = false
        model.isSaving = true
        Haptics.selection()

        let recorder = self.recorder
        Task { [weak self] in
            do {
                let url = try await recorder.finish()
                do {
                    try await VXPhotoSaveController.shared.saveVideo(at: url)
                    try? FileManager.default.removeItem(at: url)
                    guard let self else { return }
                    self.model.isSaving = false
                    Haptics.notification(.success)
                    self.closeCamera()
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    self?.model.isSaving = false
                    self?.model.errorMessage = error.localizedDescription
                }
            } catch {
                self?.model.isSaving = false
                self?.model.errorMessage = error.localizedDescription
            }
        }
    }

    private func closeCamera() {
        if model.isSaving { return }
        elapsedTask?.cancel()
        elapsedTask = nil
        if model.isRecording {
            model.isRecording = false
            recorder.cancel()
        }
        stopSession()
        onClose()
    }

    private func stopSession() {
        guard isSessionRunning || isSessionConfigured else { return }
        isSessionRunning = false
        isSessionConfigured = false
        let sessionBox = self.sessionBox
        sessionQueue.async {
            let session = sessionBox.session
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

}

struct VXCameraView: UIViewControllerRepresentable {
    let player: Player
    let song: Song
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VXCameraController {
        VXCameraController(player: player, song: song) {
            dismiss()
        }
    }

    func updateUIViewController(_ uiViewController: VXCameraController, context: Context) {}
}
