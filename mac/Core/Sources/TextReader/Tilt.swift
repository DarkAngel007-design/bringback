import CoreGraphics

/// Works out how far a photo is tilted, so that a price can be matched with its item.
///
/// A mistake here is worse than it looks. If the angle is off by a little, every price moves up or
/// down by one row, and the result still looks right.
enum Tilt {
    /// One line as recognised, with its own idea of the slope. A slope is how far the line would sink
    /// from the left edge of the photo to the right one, as a part of the photo's height.
    struct Sample {
        let box: CGRect
        let slope: CGFloat
    }

    static func slope(of samples: [Sample]) -> CGFloat {
        guard let widest = samples.map(\.box.width).max(), widest > 0 else { return 0 }
        // The ends of a line are found to within a part of its height, so a long line gives a much
        // better angle than a short one.
        let weights = samples.map { $0.box.width * $0.box.width }
        let guess = zip(samples, weights).reduce(0) { $0 + $1.0.slope * $1.1 } / weights.reduce(0, +)
        let heights = samples.map(\.box.height).sorted()
        let height = heights[heights.count / 2]
        let doubt = min(height * 0.6 / widest, 0.15)

        // Within that doubt, take the angle at which the lines form the fewest rows, because that is
        // where items and prices meet. Nearer angles come first, so they win if it makes no difference.
        let steps = 40
        var best = (slope: guess, rows: Int.max, spread: CGFloat.infinity)
        for step in 0...steps {
            for side in step == 0 ? [1.0] : [1.0, -1.0] {
                let slope = guess + side * doubt * CGFloat(step) / CGFloat(steps)
                let (rows, spread) = rows(samples.map { $0.box.midY - slope * $0.box.midX }, height: height)
                if rows < best.rows || (rows == best.rows && spread < best.spread * 0.9) {
                    best = (slope, rows, spread)
                }
            }
        }
        return best.slope
    }

    /// How many rows these heights form, and how untidy the rows are.
    private static func rows(_ middles: [CGFloat], height: CGFloat) -> (count: Int, spread: CGFloat) {
        var count = 0
        var spread: CGFloat = 0
        var first = -CGFloat.infinity
        for middle in middles.sorted() {
            if middle - first < height / 2 {
                spread += middle - first
            } else {
                count += 1
                first = middle
            }
        }
        return (count, spread)
    }
}
