import CoreGraphics

/// Puts lines in the order a person would read them: down one column, then down the next.
///
/// It looks for empty strips. An empty strip from side to side separates what is above from what is
/// below, and one from top to bottom separates two columns. Each part is then split again in the
/// same way, until no clear strip is left.
///
/// Prices on a receipt look like a second column too, but belong to the words beside them. So a
/// column of numbers is never split off.
enum ReadingOrder {
    /// A block is a list of rows, and a row is one line or several beside each other.
    typealias Block = [[TextLine]]

    /// `aspect` is the photo's width divided by its height. Boxes are parts of the photo, so without
    /// it a gap to the side could not be compared with the height of a line.
    static func blocks(_ lines: [TextLine], aspect: CGFloat) -> [Block] {
        guard lines.count > 1 else { return lines.isEmpty ? [] : [[lines]] }
        let height = typicalHeight(lines)
        // The widest strip, compared with what is usual in that direction, is the strongest border.
        let rows = widestGap(lines.map { ($0.box.minY, $0.box.maxY) })
        let columns = widestGap(lines.map { ($0.box.minX, $0.box.maxX) })
        let rowStrength = (rows?.size ?? 0) / (height * 1.2)
        let columnStrength = (columns?.size ?? 0) * aspect / (height * 1.5)
        if columnStrength >= 1, columnStrength >= rowStrength, let columns,
           !areNumbers(lines.filter { $0.box.midX >= columns.middle }) {
            return split(lines, aspect) { $0.box.midX < columns.middle }
        }
        if rowStrength >= 1, let rows {
            return split(lines, aspect) { $0.box.midY < rows.middle }
        }
        return [inRows(lines, height: height)]
    }

    private static func split(
        _ lines: [TextLine], _ aspect: CGFloat, isFirst: (TextLine) -> Bool
    ) -> [Block] {
        blocks(lines.filter(isFirst), aspect: aspect) + blocks(lines.filter { !isFirst($0) }, aspect: aspect)
    }

    private static func areNumbers(_ lines: [TextLine]) -> Bool {
        let numbers = lines.count { line in
            let digits = line.text.count(where: \.isNumber)
            return digits > 0 && digits >= line.text.count(where: \.isLetter)
        }
        return numbers * 3 >= lines.count * 2
    }

    /// The median, so one large title does not change what counts as a normal line.
    private static func typicalHeight(_ lines: [TextLine]) -> CGFloat {
        let heights = lines.map(\.box.height).sorted()
        return max(heights[heights.count / 2], 0.001)
    }

    private static func widestGap(_ spans: [(CGFloat, CGFloat)]) -> (size: CGFloat, middle: CGFloat)? {
        var widest: (size: CGFloat, middle: CGFloat)?
        var end = -CGFloat.infinity
        for (start, stop) in spans.sorted(by: { $0.0 < $1.0 }) {
            if end.isFinite, start - end > widest?.size ?? 0 { widest = (start - end, (start + end) / 2) }
            end = max(end, stop)
        }
        return widest
    }

    /// Lines at about the same height are one row, read from left to right.
    private static func inRows(_ lines: [TextLine], height: CGFloat) -> Block {
        var rows: [[TextLine]] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let first = rows.last?.first, abs(first.box.midY - line.box.midY) < height / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }
}
