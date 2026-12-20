import AVFoundation
import Combine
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
    var videoOutput: AVCaptureVideoDataOutput?
}

private final class VXDeviceBox: @unchecked Sendable {
    let device: AVCaptureDevice

    init(device: AVCaptureDevice) {
        self.device = device
    }
}

private struct VXCaptureSetupResult: Sendable {
    var errorMessage: String?
    var audioSampleRate: Double = 44_100
    var audioChannels: Int = 1
}

/// Front-camera Sing screen: live portrait camera preview with the song identity,
/// the timed lyrics, the Sing vocal-level slider and a recording control. Tapping
/// the red button toggles play/pause; pressing and holding stops the session.
/// Finishing a recording burns the same live overlay into the movie and asks
/// for confirmation before saving it to Photos.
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
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var isSessionConfigured = false
    private var isSessionRunning = false
    private var hasAudioPermission = false
    private var audioSampleRate: Double = 44_100
    private var audioChannels: Int = 1
    private var elapsedTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var accumulatedElapsed: TimeInterval = 0
    private var segmentStartDate: Date?
    private var finishedRecordingURL: URL?
    private var lyricsCancellable: AnyCancellable?
    private var loadedArtwork: UIImage?
    private var loadedTint: UIColor?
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
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var shouldAutorotate: Bool { false }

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
            onTapPrimary: { [weak self] in self?.handleTapPrimary() },
            onLongPressPrimary: { [weak self] in self?.handleLongPressPrimary() },
            onSaveDecision: { [weak self] save in self?.handleSaveDecision(save: save) }
        )
        .environmentObject(player)
        let host = UIHostingController(rootView: overlay)
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        refreshOverlayContent()
        lyricsCancellable = player.$lyrics.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshOverlayContent()
            }
        }
        loadArtwork()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        OrientationController.setAllowsLandscape(false)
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
        configurePreviewConnection()
    }

    private var currentDurationMs: Int64 {
        let seconds = max(player.duration, Double(song.durationMs) / 1000)
        return Int64(max(0, seconds) * 1000)
    }

    private func refreshOverlayContent() {
        let content = VXOverlayContentBuilder.make(
            song: song,
            lyrics: player.lyrics,
            artwork: loadedArtwork,
            tint: loadedTint
        )
        model.content = content
        recorder.updateContent(content)
        recorder.updateDurationMs(currentDurationMs)
    }

    private func loadArtwork() {
        let song = self.song
        Task { [weak self] in
            guard let url = song.thumbnailUrl.artworkAt(Art.row) else { return }
            let image = await ArtworkImageCache.shared.image(for: url, maxPixelSize: Art.player)
            var tint: UIColor?
            if let image, let color = await ArtworkColorExtractor.shared.dominantColor(for: image, cacheKey: url.absoluteString) {
                tint = UIColor(color)
            }
            guard let self, !Task.isCancelled else { return }
            self.loadedArtwork = image
            self.loadedTint = tint
            self.refreshOverlayContent()
        }
    }

    private func startCamera() async {
        let videoGranted = await Self.requestAccess(for: .video)
        guard videoGranted else {
            model.cameraPermissionDenied = true
            return
        }
        hasAudioPermission = await Self.requestAccess(for: .audio)

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video) else {
            model.cameraUnavailable = true
            return
        }
        // RotationCoordinator accounts for the front sensor's mounting orientation.
        // On iPhone 17 that sensor is portrait-mounted, so a hard-coded 90° angle
        // turns the preview and the recorded buffers sideways.
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        let captureRotationAngle = coordinator.videoRotationAngleForHorizonLevelCapture

        let sessionBox = self.sessionBox
        let delegate = self.captureDelegate
        let videoQueue = self.videoQueue
        let audioQueue = self.audioQueue
        let includeAudio = self.hasAudioPermission
        let deviceBox = VXDeviceBox(device: device)
        let result: VXCaptureSetupResult = await withCheckedContinuation { continuation in
            sessionQueue.async {
                let session = sessionBox.session
                session.beginConfiguration()
                session.sessionPreset = .high

                guard let videoInput = try? AVCaptureDeviceInput(device: deviceBox.device),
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
                sessionBox.videoOutput = videoOutput
                if let connection = videoOutput.connection(with: .video) {
                    if connection.isVideoRotationAngleSupported(captureRotationAngle) {
                        connection.videoRotationAngle = captureRotationAngle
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
        if let coordinator = rotationCoordinator {
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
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

    private func handleTapPrimary() {
        guard isSessionConfigured, !model.phase.blocksInteraction else { return }
        switch model.phase {
        case .idle:
            beginCountdown()
        case .recording:
            pauseSession()
        case .paused:
            resumeSession()
        default:
            break
        }
    }

    private func handleLongPressPrimary() {
        switch model.phase {
        case .countdown:
            cancelCountdown(returnToIdle: true)
        case .recording, .paused:
            stopRecordingAndPrompt()
        default:
            break
        }
    }

    private func beginCountdown() {
        guard isSessionConfigured, model.phase == .idle else { return }
        guard let current = player.current, current.videoId == song.videoId else { return }
        model.errorMessage = nil
        countdownTask?.cancel()
        elapsedTask?.cancel()
        elapsedTask = nil
        accumulatedElapsed = 0
        segmentStartDate = nil
        model.elapsed = 0
        refreshOverlayContent()
        // Restart the song from the beginning so lyrics and recording start together.
        player.pause()
        player.seek(to: 0)
        model.phase = .countdown(3)
        countdownTask = Task { [weak self] in
            for value in [3, 2, 1] {
                guard let self, !Task.isCancelled, case .countdown = self.model.phase else { return }
                self.model.phase = .countdown(value)
                Haptics.selection()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard let self, !Task.isCancelled, case .countdown = self.model.phase else { return }
            self.startRecordingAndPlayback()
        }
    }

    private func cancelCountdown(returnToIdle: Bool) {
        countdownTask?.cancel()
        countdownTask = nil
        if returnToIdle, case .countdown = model.phase {
            model.phase = .idle
        }
    }

    private func startRecordingAndPlayback() {
        guard isSessionConfigured, case .countdown = model.phase else { return }
        guard let current = player.current, current.videoId == song.videoId else {
            model.phase = .idle
            return
        }
        refreshOverlayContent()
        _ = recorder.beginRecording(
            sourcePosition: 0,
            includeAudio: hasAudioPermission,
            audioSampleRate: audioSampleRate,
            audioChannels: audioChannels,
            durationMs: currentDurationMs
        )
        accumulatedElapsed = 0
        segmentStartDate = Date()
        model.elapsed = 0
        model.errorMessage = nil
        model.phase = .recording
        startElapsedTimer()
        player.resume()
        Haptics.impact(.medium)
    }

    private func startElapsedTimer() {
        elapsedTask?.cancel()
        elapsedTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled else { return }
                switch self.model.phase {
                case .recording:
                    if let start = self.segmentStartDate {
                        self.model.elapsed = self.accumulatedElapsed + Date().timeIntervalSince(start)
                    }
                case .paused:
                    continue
                default:
                    return
                }
            }
        }
    }

    private func pauseSession() {
        guard model.phase == .recording else { return }
        if let start = segmentStartDate {
            accumulatedElapsed += Date().timeIntervalSince(start)
        }
        segmentStartDate = nil
        model.elapsed = accumulatedElapsed
        model.phase = .paused
        recorder.pauseRecording()
        player.pause()
        Haptics.selection()
    }

    private func resumeSession() {
        guard model.phase == .paused else { return }
        segmentStartDate = Date()
        model.phase = .recording
        recorder.resumeRecording()
        player.resume()
        Haptics.selection()
    }

    private func stopRecordingAndPrompt() {
        guard model.phase == .recording || model.phase == .paused else { return }
        if model.phase == .recording, let start = segmentStartDate {
            accumulatedElapsed += Date().timeIntervalSince(start)
        }
        segmentStartDate = nil
        elapsedTask?.cancel()
        elapsedTask = nil
        model.elapsed = accumulatedElapsed
        model.phase = .finishing
        player.pause()

        let recorder = self.recorder
        Task { [weak self] in
            do {
                let url = try await recorder.finish()
                guard let self else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                self.finishedRecordingURL = url
                self.model.phase = .awaitingSave
            } catch {
                guard let self else { return }
                self.finishedRecordingURL = nil
                self.model.phase = .idle
                self.model.errorMessage = error.localizedDescription
            }
        }
    }

    private func handleSaveDecision(save: Bool) {
        guard model.phase == .awaitingSave, let url = finishedRecordingURL else { return }
        if save {
            model.phase = .saving
            Task { [weak self] in
                do {
                    try await VXPhotoSaveController.shared.saveVideo(at: url)
                    try? FileManager.default.removeItem(at: url)
                    guard let self else { return }
                    self.finishedRecordingURL = nil
                    Haptics.notification(.success)
                    self.closeCamera(force: true)
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    guard let self else { return }
                    self.finishedRecordingURL = nil
                    self.model.phase = .idle
                    self.model.errorMessage = error.localizedDescription
                }
            }
        } else {
            // Try Again discards this take without saving and starts a new countdown.
            try? FileManager.default.removeItem(at: url)
            finishedRecordingURL = nil
            model.errorMessage = nil
            model.elapsed = 0
            model.phase = .idle
            beginCountdown()
        }
    }

    private func closeCamera(force: Bool = false) {
        if !force, model.phase == .saving || model.phase == .finishing { return }
        countdownTask?.cancel()
        countdownTask = nil
        elapsedTask?.cancel()
        elapsedTask = nil
        if let finishedRecordingURL {
            try? FileManager.default.removeItem(at: finishedRecordingURL)
            self.finishedRecordingURL = nil
        }
        var wasCountingDown = false
        if case .countdown = model.phase { wasCountingDown = true }
        if model.phase.isActivelyRecording || wasCountingDown {
            player.pause()
        }
        recorder.cancel()
        model.phase = .idle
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
