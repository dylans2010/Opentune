import Foundation
import AEFoundation

public protocol AEStreamingSource: Sendable {
    var contentLength: Int64? { get }
    var identifier: String { get }

    func read(range: ClosedRange<Int64>) async throws(AEError) -> Data
}

public struct AELocalFileSource: AEStreamingSource {
    public let url: URL
    public let contentLength: Int64?

    public init(url: URL) {
        self.url = url
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        contentLength = (attributes?[.size] as? NSNumber)?.int64Value
    }

    public var identifier: String { url.standardizedFileURL.path }

    public func read(range: ClosedRange<Int64>) async throws(AEError) -> Data {
        guard range.lowerBound >= 0, range.upperBound >= range.lowerBound else {
            throw .invalid("Invalid byte range \(range).")
        }
        if let contentLength, range.upperBound >= contentLength {
            throw .invalid("Range \(range) exceeds the file length \(contentLength).")
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw .io("Unable to open the source file.", url: url)
        }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(range.lowerBound))
            let length = Int(range.upperBound - range.lowerBound + 1)
            guard let data = try handle.read(upToCount: length), data.count == length else {
                throw AEError.io("The source ended before the requested range.", url: url)
            }
            return data
        } catch let error as AEError {
            throw error
        } catch {
            throw .io("Failed while reading the source file.", url: url)
        }
    }
}

public enum AEStreamingPacing {
    public static func pause(milliseconds: Int) async {
        guard milliseconds > 0 else { return }
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}
