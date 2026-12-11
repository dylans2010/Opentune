import GlassIntroKit
import OpenTuneCore
import SonicKit

@MainActor
final class OnboardingSoundDirector: SonicAudioSessionCoordinating {
    static let shared = OnboardingSoundDirector()

    private let controller: SonicPlaybackController
    private let synchronizer = AnimationSynchronizer()
    private weak var player: Player?
    private var reducesMotion = false

    private init() {
        let session = SonicAudioSession()
        controller = SonicPlaybackController(session: session)
        session.coordinator = self
    }

    func attach(player: Player) {
        self.player = player
    }

    func handle(_ event: GlassIntroEvent) {
        let anchor = synchronizer.now()
        OpenTuneLog.ui.debug("Onboarding sound: \(String(describing: event), privacy: .public)")
        switch event {
        case .began(let beginning):
            begin(beginning, anchor: anchor)
        case .markAppeared:
            controller.play(OnboardingSound.markAppeared(), anchor: anchor)
        case .pageTurned(let turn):
            controller.play(timeline(for: turn), anchor: anchor)
        case .lightRising(let start, _):
            guard !reducesMotion else { return }
            controller.play(OnboardingSound.lightRise(start: start), anchor: anchor)
        case .finaleBegan(let finale):
            controller.play(
                finale.reducesMotion
                    ? OnboardingSound.reducedFinale()
                    : OnboardingSound.finale(wordStarts: finale.wordStarts, colourStart: finale.colourStart),
                anchor: anchor
            )
        case .ended(let ending):
            end(ending)
        }
    }

    private func begin(_ beginning: GlassIntroBeginning, anchor: SonicAnchor) {
        let accessibility = controller.accessibility
        guard accessibility.isOnboardingSoundEnabled else { return }
        reducesMotion = beginning.reducesMotion
        controller.persistsAudio = !OnLaunchBoardState.hasSeenOnboarding
        controller.prepare(reducesMotion ? SonicCue.reducedOnboarding : SonicCue.onboarding)
        guard controller.beginSession(intensity: accessibility.intensity(animationReducesMotion: reducesMotion)),
              !reducesMotion else { return }
        controller.play(OnboardingSound.opening(), anchor: anchor)
    }

    private func timeline(for turn: GlassIntroPageTurn) -> SonicTimeline {
        if turn.reducesMotion {
            return turn.isFirstPage ? OnboardingSound.reducedFirstPage() : OnboardingSound.reducedPageTurn(index: turn.index)
        }
        guard turn.isFirstPage else {
            return OnboardingSound.pageTurn(index: turn.index, textTime: turn.textTime)
        }
        if let writing = turn.writing {
            return OnboardingSound.greeting(gatherStart: writing.gatherStart, writingStart: writing.start, textTime: turn.textTime)
        }
        return OnboardingSound.firstPage(pictureStart: turn.pictureStart, textTime: turn.textTime)
    }

    private func end(_ ending: GlassIntroEnding) {
        switch ending {
        case .finished:
            // ringOut waits for every scheduled voice — including the long pre-rendered
            // opening score — so the sound would keep playing for over a minute after the
            // "Welcome to Listenify" animation ends. fadeOut drops unstarted voices and
            // lets whatever is actually sounding decay quickly.
            controller.endSession(.fadeOut(1.4))
        case .skipped:
            controller.endSession(.fadeOut(0.18))
        case .interrupted:
            controller.endSession(.fadeOut(0.08))
        }
        if OnLaunchBoardState.hasSeenOnboarding {
            controller.removePersistedAudio()
        }
    }

    func beginSonicPlayback() -> SonicSessionGrant {
        if player?.isPlaying == true || RadioPlaybackManager.shared.isPlaying {
            return .mixedWithPlayback
        }
        player?.lendAudioSessionToInterfaceSound()
        return .exclusive
    }

    func endSonicPlayback() {
        player?.reclaimAudioSessionFromInterfaceSound()
    }
}
