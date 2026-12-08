import Foundation
import AEFoundation

public enum AEStreamingVersion {
    public static let transport = "aestreaming-1"
    public static var summary: String {
        "AEStreaming \(transport) · \(AEVersionInfo.containerSpecVersion)"
    }
}
