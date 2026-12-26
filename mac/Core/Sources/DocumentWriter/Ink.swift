import Accelerate
import CoreGraphics
import Foundation

/// The writing on a photographed page, without the paper.
///
/// Printed lines are faded and never removed, because a bit of handwriting that is taken for a printed
/// line must not disappear.
struct Ink {
    /// Strokes that hang together, such as a letter, an arrow or a ring.
    struct Stroke {
        var left: Int, top: Int, right: Int, bottom: Int
        var area = 0
        var isErased = false

        var width: Int { right - left + 1 }
        var height: Int { bottom - top + 1 }
    }

    let width: Int
    let height: Int
    /// How much ink each pixel shows, from 0 to 255.
    private(set) var darkness: [UInt8]
    private(set) var strokes: [Stroke]
    /// The stroke that a pixel belongs to, or 0.
    private let owner: [Int32]
    /// Sizes in this file are for a page with 2,200 pixels on its longest side.
    let scale: Double

    init?(_ image: CGImage) {
        (width, height) = (image.width, image.height)
        scale = Double(max(width, height)) / 2200
        guard width > 60, height > 60, let page = Page(image) else { return nil }
        let faint = page.printedLines(scale: scale)
        var darkness = [UInt8](repeating: 0, count: width * height)
        var isInk = [Bool](repeating: false, count: width * height)
        for spot in 0..<darkness.count {
            let light = Double(page.light[spot]) / 255
            let strength = min(1, max(0, (0.86 - light) / 0.31))
            darkness[spot] = UInt8(strength * (faint[spot] ? 0.14 : 1) * 255)
            isInk[spot] = page.isInk[spot] && !faint[spot]
        }
        self.darkness = darkness
        (owner, strokes) = Ink.connect(isInk, width: width, height: height)
        removeSurroundings()
    }

    /// Something large and dark at the edge of the photo is the table, and not writing. Only its solid
    /// part is taken out, because letters may touch it.
    private mutating func removeSurroundings() {
        let edges = Set(strokes.indices.dropFirst().filter { index in
            let stroke = strokes[index]
            let isAtEdge = stroke.left == 0 || stroke.top == 0 || stroke.right == width - 1
                || stroke.bottom == height - 1
            return isAtEdge && Double(stroke.area) > 0.002 * Double(width * height)
        }.map { Int32($0) })
        guard !edges.isEmpty else { return }
        let dark = owner.map { edges.contains($0) ? UInt8(255) : 0 }
        let core = Filter.darkest(dark, width: width, height: height, across: 19, down: 19)
        let table = Filter.brightest(core, width: width, height: height, across: 25, down: 25)
        for spot in 0..<darkness.count where table[spot] > 0 { darkness[spot] = 0 }
    }

    /// Marks the strokes that lie on a line of writing, which sinks by `slant` from left to right.
    ///
    /// Whatever only passes through stays, such as an arrow or the side of a ring, and so does what
    /// belongs to one of the `others`. If much of the ink would stay, nothing is marked, and the
    /// result is false.
    mutating func erase(_ part: CGRect, slant: Double, except others: [CGRect]) -> Bool {
        var marked: Set<Int> = []
        var stays = 0
        for index in strokes.indices.dropFirst() {
            let stroke = strokes[index]
            let box = CGRect(x: stroke.left, y: stroke.top, width: stroke.width, height: stroke.height)
            guard box.maxX > part.minX, box.minX < part.maxX else { continue }
            let place = min(part.maxX, max(part.minX, box.midX))
            let band = Ink.band(of: part, slant: slant, at: place)
            let shared = box.intersection(band.insetBy(dx: 0, dy: -8 * scale))
            guard !shared.isNull, shared.width * shared.height >= 0.7 * box.width * box.height else {
                // Only the middle counts. A tail from the line above does no harm.
                let core = box.intersection(band.insetBy(dx: 0, dy: 0.25 * band.height))
                if !core.isNull, core.width * core.height > 0.3 * box.width * box.height { stays += stroke.area }
                continue
            }
            let isShaft = box.height > 0.85 * (part.height - abs(slant)) && box.width < 0.5 * box.height
            let middle = CGPoint(x: box.midX, y: box.midY)
            if isShaft { continue }
            if others.contains(where: { $0.contains(middle) }) { stays += stroke.area } else { marked.insert(index) }
        }
        let erased = marked.reduce(0) { $0 + strokes[$1].area }
        guard erased > 0, Double(stays) < 0.15 * Double(erased + stays) else { return false }
        for index in marked { strokes[index].isErased = true }
        return true
    }

    /// The height that a slanted line of writing takes up at one place. Its box is higher than that.
    private static func band(of part: CGRect, slant: Double, at place: Double) -> CGRect {
        let share = min(1, max(0, (place - part.minX) / max(1, part.width)))
        let height = max(part.height - abs(slant), 0.4 * part.height)
        let start = slant >= 0 ? part.minY : part.maxY - height
        let sunk = (part.height - height) * share
        return CGRect(x: part.minX, y: slant >= 0 ? start + sunk : start - sunk, width: part.width, height: height)
    }

    /// Takes out the marked strokes with their soft edges, and everything pale inside `parts`.
    mutating func clean(_ parts: [(CGRect, slant: Double)]) {
        var erased = [UInt8](repeating: 0, count: width * height)
        var kept = erased
        for spot in 0..<erased.count where owner[spot] > 0 {
            if strokes[Int(owner[spot])].isErased { erased[spot] = 255 } else { kept[spot] = 255 }
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        for (part, slant) in parts {
            let columns = part.intersection(bounds).integral
            guard !columns.isNull else { continue }
            for column in Int(columns.minX)..<min(width, Int(columns.maxX)) {
                let band = Ink.band(of: part, slant: slant, at: Double(column))
                let rows = max(0, Int(band.minY))..<max(0, min(height, Int(band.maxY)))
                for row in rows { erased[row * width + column] = 255 }
            }
        }
        let nearErased = Filter.brightest(erased, width: width, height: height, across: 7, down: 7)
        let nearKept = Filter.brightest(kept, width: width, height: height, across: 5, down: 5)
        for spot in 0..<darkness.count where nearErased[spot] > 0 && nearKept[spot] == 0 { darkness[spot] = 0 }
    }

    /// Black ink on white.
    func image() -> CGImage? {
        let data = Data(darkness.map { 255 - $0 })
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// Gives every group of touching pixels a number, starting at 1.
    private static func connect(_ isInk: [Bool], width: Int, height: Int) -> ([Int32], [Stroke]) {
        var owner = [Int32](repeating: 0, count: isInk.count)
        var strokes = [Stroke(left: 0, top: 0, right: 0, bottom: 0, isErased: false)]
        var waiting: [Int] = []
        for start in 0..<isInk.count where isInk[start] && owner[start] == 0 {
            let number = Int32(strokes.count)
            var stroke = Stroke(left: width, top: height, right: 0, bottom: 0)
            owner[start] = number
            waiting.append(start)
            while let spot = waiting.popLast() {
                let (column, row) = (spot % width, spot / width)
                stroke.left = min(stroke.left, column)
                stroke.right = max(stroke.right, column)
                stroke.top = min(stroke.top, row)
                stroke.bottom = max(stroke.bottom, row)
                stroke.area += 1
                for nextRow in max(0, row - 1)...min(height - 1, row + 1) {
                    for nextColumn in max(0, column - 1)...min(width - 1, column + 1) {
                        let next = nextRow * width + nextColumn
                        if isInk[next], owner[next] == 0 {
                            owner[next] = number
                            waiting.append(next)
                        }
                    }
                }
            }
            strokes.append(stroke)
        }
        return (owner, strokes)
    }
}

/// The photo, measured against its own paper, so that shadows do not matter.
private struct Page {
    let width: Int
    let height: Int
    /// 255 is as bright as the paper around it.
    let light: [UInt8]
    let isInk: [Bool]
    private let isPink: [Bool]

    init?(_ image: CGImage) {
        let (width, height) = (image.width, image.height)
        let count = width * height
        var pixels = [UInt8](repeating: 0, count: count * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            guard let colors = CGColorSpace(name: CGColorSpace.sRGB), let canvas = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        var gray = [UInt8](repeating: 0, count: count)
        var isPink = [Bool](repeating: false, count: count)
        for spot in 0..<count {
            let (red, green, blue) = (Int(pixels[spot * 4]), Int(pixels[spot * 4 + 1]), Int(pixels[spot * 4 + 2]))
            gray[spot] = UInt8((299 * red + 587 * green + 114 * blue) / 1000)
            // The margin of many notebooks is printed in pink.
            isPink[spot] = red > green && blue > green && red >= blue && (red - green) * 100 > 15 * red
        }
        let paper = Filter.smooth(
            Filter.brightest(gray, width: width, height: height, across: 25, down: 25),
            width: width, height: height, size: 51
        )
        let light = zip(gray, paper).map { UInt8(min(255, Int($0) * 255 / max(1, Int($1)))) }
        isInk = light.map { $0 < 184 }
        (self.width, self.height, self.light, self.isPink) = (width, height, light, isPink)
    }

    /// Long, thin, straight and not very dark: the lines that are printed on the paper.
    func printedLines(scale: Double) -> [Bool] {
        let ink = isInk.map { $0 ? UInt8(255) : 0 }
        let long = longRuns(Filter.brightest(ink, width: width, height: height, across: 1, down: 5))
        let thin = thinParts(upTo: Int((7 * scale).rounded(.up)))
        // The middle of a pen stroke is darker than any printed line.
        let darkest = Filter.darkest(light, width: width, height: height, across: 5, down: 5)
        func isGray(_ spot: Int) -> Bool { light[spot] > 97 && darkest[spot] > 76 }
        let lines = (0..<ink.count).map { long[$0] && thin[$0] && isGray($0) ? UInt8(255) : 0 }
        let withEdges = Filter.brightest(lines, width: width, height: height, across: 1, down: 3)
        return (0..<ink.count).map { (withEdges[$0] > 0 && isGray($0)) || isPink[$0] }
    }

    /// Pixels on a straight run of ink that is a sixth of the page wide, and at most a little slanted.
    private func longRuns(_ ink: [UInt8]) -> [Bool] {
        var result = [Bool](repeating: false, count: ink.count)
        let least = width * 16 / 100
        for slant in -6...6 {
            let drop = width * abs(slant) / 100
            for start in -drop..<height + drop {
                var length = 0
                for column in 0...width {
                    let row = start + column * slant / 100
                    if column < width, row >= 0, row < height, ink[row * width + column] > 0 {
                        length += 1
                        continue
                    }
                    if length >= least {
                        for back in column - length..<column {
                            result[(start + back * slant / 100) * width + back] = true
                        }
                    }
                    length = 0
                }
            }
        }
        return result
    }

    /// Pixels where the ink is only a few pixels high. A letter that crosses a printed line is higher.
    private func thinParts(upTo limit: Int) -> [Bool] {
        var result = [Bool](repeating: false, count: isInk.count)
        for column in 0..<width {
            var length = 0
            for row in 0...height {
                if row < height, isInk[row * width + column] {
                    length += 1
                    continue
                }
                if length > 0, length <= limit {
                    for back in row - length..<row { result[back * width + column] = true }
                }
                length = 0
            }
        }
        return result
    }
}

/// Apple's fast image filters, for one byte per pixel.
private enum Filter {
    private typealias Work = (inout vImage_Buffer, inout vImage_Buffer) -> Void

    static func brightest(_ pixels: [UInt8], width: Int, height: Int, across: UInt, down: UInt) -> [UInt8] {
        run(pixels, width: width, height: height) {
            vImageMax_Planar8(&$0, &$1, nil, 0, 0, down, across, vImage_Flags(kvImageNoFlags))
        }
    }

    static func darkest(_ pixels: [UInt8], width: Int, height: Int, across: UInt, down: UInt) -> [UInt8] {
        run(pixels, width: width, height: height) {
            vImageMin_Planar8(&$0, &$1, nil, 0, 0, down, across, vImage_Flags(kvImageNoFlags))
        }
    }

    static func smooth(_ pixels: [UInt8], width: Int, height: Int, size: UInt32) -> [UInt8] {
        run(pixels, width: width, height: height) {
            vImageTentConvolve_Planar8(&$0, &$1, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend))
        }
    }

    private static func run(_ pixels: [UInt8], width: Int, height: Int, _ work: Work) -> [UInt8] {
        var source = pixels
        var result = [UInt8](repeating: 0, count: pixels.count)
        source.withUnsafeMutableBytes { from in
            result.withUnsafeMutableBytes { target in
                let (rows, columns) = (vImagePixelCount(height), vImagePixelCount(width))
                var input = vImage_Buffer(data: from.baseAddress, height: rows, width: columns, rowBytes: width)
                var output = vImage_Buffer(data: target.baseAddress, height: rows, width: columns, rowBytes: width)
                work(&input, &output)
            }
        }
        return result
    }
}
