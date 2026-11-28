import Foundation

/// What differs between two pictures of the same size, pixel by pixel.
nonisolated struct ImageDifference: Equatable, Sendable {
    /// The first picture dimmed, with every pixel that differs in the second marked in magenta; RGBA, as the inputs.
    var pixels: [UInt8]
    /// The share of pixels that differ, from 0 to 1.
    var share: Double

    /// Compares two RGBA pictures of the same size. A pixel differs when any of its colours is further apart than
    /// `tolerance`, which lets the small differences of text smoothing pass.
    init(_ first: [UInt8], _ second: [UInt8], tolerance: Int = 24) {
        let count = min(first.count, second.count) / 4
        var pixels = [UInt8](repeating: 255, count: count * 4)
        var differing = 0
        for pixel in 0..<count {
            let at = pixel * 4
            let differs = (0..<3).contains { abs(Int(first[at + $0]) - Int(second[at + $0])) > tolerance }
            if differs {
                differing += 1
                pixels[at] = 255
                pixels[at + 1] = 0
                pixels[at + 2] = 200
            } else {
                // Dimmed toward white, so the marks stand out.
                for channel in 0..<3 {
                    pixels[at + channel] = UInt8(255 - (255 - Int(first[at + channel])) / 4)
                }
            }
        }
        self.pixels = pixels
        share = count == 0 ? 0 : Double(differing) / Double(count)
    }
}
