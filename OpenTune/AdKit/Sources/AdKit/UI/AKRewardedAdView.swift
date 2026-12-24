#if canImport(SwiftUI)
import SwiftUI

/// Mock rewarded advertisement surface. Rewarded ads are always an explicit
/// opt-in and never gate Apple Music access or music features.
public struct AKRewardedAdView: View {
    public let response: AKAdResponse
    public let onReward: () -> Void
    public let onClose: () -> Void

    @State private var manager = AKAdManager.shared
    @State private var remaining: Double
    @State private var didReward = false

    public init(response: AKAdResponse, onReward: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.response = response
        self.onReward = onReward
        self.onClose = onClose
        _remaining = State(initialValue: max(1, response.creative.durationSeconds ?? 5))
    }

    public var body: some View {
        VStack(spacing: 20) {
            HStack {
                AKAdDisclosureView(kind: response.creative.disclosure)
                Spacer()
                Button("Close") { close(skipped: true) }
                    .font(.footnote.weight(.semibold))
            }
            Spacer()
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text(response.creative.headline)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if let body = response.creative.body {
                Text(body)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Text(response.creative.advertiserName)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            ProgressView(value: max(0, Double(max(1, response.creative.durationSeconds ?? 5)) - remaining), total: Double(max(1, response.creative.durationSeconds ?? 5)))
                .tint(.accentColor)
            Button {
                didReward = true
                onReward()
            } label: {
                Text(remaining > 0 ? "Reward available in \(Int(remaining.rounded(.up)))s" : (response.creative.callToAction ?? "Claim Reward"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(remaining > 0 || didReward)
        }
        .padding(24)
        .task(id: response.id) {
            await manager.recordDisplayed(response)
            let total = max(1, response.creative.durationSeconds ?? 5)
            var elapsed = 0.0
            let step = 0.1
            while elapsed < total {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled { return }
                elapsed += step
                remaining = max(0, total - elapsed)
            }
        }
        .background(Rectangle().fill(.background).ignoresSafeArea())
    }

    private func close(skipped: Bool) {
        // The presentation host records completion or skip statistics when
        // dismissing, so the view only forwards the close action.
        _ = skipped
        onClose()
    }
}

/// Mock interstitial surface shown at a natural app transition. Never shown
/// over lyrics, critical controls, authentication or error recovery surfaces.
public struct AKInterstitialAdView: View {
    public let response: AKAdResponse
    public let onClose: () -> Void

    @State private var manager = AKAdManager.shared
    @State private var remaining: Double

    public init(response: AKAdResponse, onClose: @escaping () -> Void) {
        self.response = response
        self.onClose = onClose
        _remaining = State(initialValue: max(1, response.creative.durationSeconds ?? 5))
    }

    public var body: some View {
        VStack(spacing: 18) {
            HStack {
                AKAdDisclosureView(kind: response.creative.disclosure)
                Spacer()
                Button("Close") {
                    onClose()
                }
                .font(.footnote.weight(.semibold))
            }
            Spacer()
            Image(systemName: "rectangle.portrait.on.rectangle.portrait.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text(response.creative.headline)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if let body = response.creative.body {
                Text(body)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Text(response.creative.advertiserName)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if remaining > 0 {
                Text("Continue in \(Int(remaining.rounded(.up)))s")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .task(id: response.id) {
            await manager.recordDisplayed(response)
            let total = max(1, response.creative.durationSeconds ?? 5)
            var elapsed = 0.0
            while elapsed < total {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled { return }
                elapsed += 0.1
                remaining = max(0, total - elapsed)
            }
        }
        .background(Rectangle().fill(.background).ignoresSafeArea())
    }
}
#endif
