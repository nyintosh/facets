import Foundation

// Checks the picture comparison in Facets/ImageDifference.swift. Run tools/check-difference.sh.
@main
struct ImageDifferenceCheck {
    static func main() {
        // Four pixels: black, white, mid grey, red.
        let first: [UInt8] = [0, 0, 0, 255, 255, 255, 255, 255, 128, 128, 128, 255, 255, 0, 0, 255]
        check(ImageDifference(first, first).share == 0, "a picture doesn't differ from itself")
        var second = first
        second[0] = 10           // within the tolerance
        second[9] = 200          // the grey's green, well past it
        let difference = ImageDifference(first, second)
        check(difference.share == 0.25, "one pixel of four differs; a small change passes")
        check(Array(difference.pixels[8..<12]) == [255, 0, 200, 255], "the pixel that differs is marked")
        check(Array(difference.pixels[0..<4]) == [192, 192, 192, 255] && Array(difference.pixels[4..<8]) == [255, 255, 255, 255], "the rest is the first picture, dimmed")
        check(ImageDifference([], []).share == 0, "no pixels, no difference")
        print("Image difference checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
