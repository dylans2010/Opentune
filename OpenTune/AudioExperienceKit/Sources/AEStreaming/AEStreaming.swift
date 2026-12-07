import Foundation
import AEFoundation

// AEStreaming — progressive delivery for Audio Experience containers and live radio.
//
// Public entry points:
//   - `AEStreamingSource` / `AELocalFileSource` / `AEHTTPRangeFetcher` for byte-range delivery.
//   - `AEAdaptiveJitterBuffer` and `AESpeculativeReadAhead` for bounded, measured buffering.
//   - `AEProgressiveAEDemuxer` for parsing a growing `.ae` prefix without guessing.
//   - `AEResumablePartialStreamStore` for crash-safe partial downloads and exact resume.
//   - `AEBoundedRollingRadioProcessor` for live radio telemetry with a fixed memory ceiling.

public enum AEStreamingVersion {
    public static let transport = "aestreaming-1"
    public static var summary: String {
        "AEStreaming \(transport) · \(AEVersionInfo.containerSpecVersion)"
    }
}
