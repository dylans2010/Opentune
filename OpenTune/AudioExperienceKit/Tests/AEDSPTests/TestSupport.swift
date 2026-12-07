import Foundation
import XCTest

enum TestSignal {
    static func sine(frequency: Double, sampleRate: Double, frames: Int, amplitude: Double, phase: Double = 0) -> [Double] {
        (0..<frames).map { index in
            amplitude * sin(2 * .pi * frequency * Double(index) / sampleRate + phase)
        }
    }

    static func rms(_ samples: [Double], from: Int, to: Int) -> Double {
        let start = max(0, min(from, samples.count))
        let end = max(start, min(to, samples.count))
        guard end > start else { return 0 }
        var sum = 0.0
        for index in start..<end { sum += samples[index] * samples[index] }
        return (sum / Double(end - start)).squareRoot()
    }

    static func maximum(_ samples: [Double]) -> Double {
        samples.reduce(0) { max($0, abs($1)) }
    }

    static func zeroCrossingFrequency(_ samples: [Double], from: Int, to: Int, sampleRate: Double) -> Double {
        let start = max(1, min(from, samples.count - 1))
        let end = max(start, min(to, samples.count))
        guard end > start else { return 0 }
        var crossings = 0
        for index in start..<end where samples[index - 1] <= 0 && samples[index] > 0 {
            crossings += 1
        }
        let seconds = Double(end - start) / sampleRate
        return Double(crossings) / seconds
    }
}

/// Builds stable pointer arrays for planar C APIs.
func withPlanarPointers<R>(_ channels: [[Double]], _ body: ([UnsafePointer<Double>]) -> R) -> R {
    func recurse(_ index: Int, _ accumulated: [UnsafePointer<Double>]) -> R {
        if index == channels.count { return body(accumulated) }
        return channels[index].withUnsafeBufferPointer { buffer in
            recurse(index + 1, accumulated + [buffer.baseAddress!])
        }
    }
    return recurse(0, [])
}

func withMutablePlanarPointers<R>(_ channels: inout [[Double]], _ body: ([UnsafeMutablePointer<Double>]) -> R) -> R {
    let original = channels
    var allocated: [UnsafeMutablePointer<Double>] = []
    for channel in original {
        let capacity = max(1, channel.count)
        let pointer = UnsafeMutablePointer<Double>.allocate(capacity: capacity)
        pointer.initialize(repeating: 0, count: capacity)
        for index in 0..<channel.count { pointer[index] = channel[index] }
        allocated.append(pointer)
    }
    let result = body(allocated)
    for (index, pointer) in allocated.enumerated() {
        let count = original[index].count
        for offset in 0..<count { channels[index][offset] = pointer[offset] }
        pointer.deinitialize(count: max(1, count))
        pointer.deallocate()
    }
    return result
}

/// Calls a C function expecting `const double *const *`.
func withConstChannelPointer<R>(
    _ pointers: [UnsafePointer<Double>],
    _ body: (UnsafePointer<UnsafePointer<Double>?>?) -> R
) -> R {
    let optional: [UnsafePointer<Double>?] = pointers.map { $0 }
    return optional.withUnsafeBufferPointer { buffer in
        body(buffer.baseAddress)
    }
}

func withMutableChannelPointer<R>(
    _ pointers: [UnsafeMutablePointer<Double>],
    _ body: (UnsafeMutablePointer<UnsafeMutablePointer<Double>?>?) -> R
) -> R {
    var optional: [UnsafeMutablePointer<Double>?] = pointers.map { $0 }
    return optional.withUnsafeMutableBufferPointer { buffer in
        body(buffer.baseAddress)
    }
}
