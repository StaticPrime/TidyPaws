import Accelerate
import Foundation

/// Groups feature prints that are close together. Every print is compared with every other, in blocks, as one matrix
/// product per pair of blocks with Accelerate: for vectors of length 1 the distance between two follows from their dot
/// product, |a − b|² = 2 − 2 a·b. Then the picture close to the most others is taken with all of them as a group, and
/// the same again with what's left, so every picture in a group is close to the one in its middle, and a chain of
/// pictures each a little different from the last doesn't end up as one group.
enum SimilarGrouping {
    /// How many prints are compared at a time, each way.
    static let block = 256
    /// The most close pictures noted for any one picture, so a folder of thousands of screenshots of one app can't
    /// take all the memory there is.
    static let mostNeighbours = 1_000

    /// The distance between two vectors of length 1.
    static func distance(_ one: [Float], _ other: [Float]) -> Float {
        guard one.count == other.count, !one.isEmpty else { return 2 }
        var dot: Float = 0
        vDSP_dotpr(one, 1, other, 1, &dot, vDSP_Length(one.count))
        return (max(0, 2 - 2 * dot)).squareRoot()
    }

    /// For each vector, the others within `maximumDistance` of it, in order. Every vector must have the same length,
    /// and a length of 1.
    static func neighbours(_ vectors: [[Float]], within maximumDistance: Float, block: Int = block) -> [[Int]] {
        let count = vectors.count
        var neighbours = [[Int]](repeating: [], count: count)
        guard count > 1, let dimension = vectors.first?.count, dimension > 0,
              vectors.allSatisfy({ $0.count == dimension }) else { return neighbours }
        let least = 1 - maximumDistance * maximumDistance / 2
        let block = max(block, 1)
        var rows = [Float]()
        rows.reserveCapacity(count * dimension)
        for vector in vectors { rows += vector }
        let blocks = stride(from: 0, to: count, by: block).map { $0 ..< min($0 + block, count) }
        // Each block turned on its side once, to be multiplied by itself and every block before it.
        let turned: [[Float]] = blocks.map { range in
            var turned = [Float](repeating: 0, count: range.count * dimension)
            rows.withUnsafeBufferPointer { rows in
                vDSP_mtrans(rows.baseAddress! + range.lowerBound * dimension, 1, &turned, 1, vDSP_Length(dimension),
                            vDSP_Length(range.count))
            }
            return turned
        }
        var products = [Float](repeating: 0, count: block * block)
        for (first, rowsHere) in blocks.enumerated() {
            for second in first ..< blocks.count {
                let columns = blocks[second]
                rows.withUnsafeBufferPointer { rows in
                    turned[second].withUnsafeBufferPointer { turned in
                        products.withUnsafeMutableBufferPointer { products in
                            vDSP_mmul(rows.baseAddress! + rowsHere.lowerBound * dimension, 1, turned.baseAddress!, 1,
                                      products.baseAddress!, 1, vDSP_Length(rowsHere.count), vDSP_Length(columns.count),
                                      vDSP_Length(dimension))
                        }
                    }
                }
                products.withUnsafeBufferPointer { products in
                    for row in 0 ..< rowsHere.count {
                        let start = first == second ? row + 1 : 0
                        guard start < columns.count else { continue }
                        let line = products.baseAddress! + row * columns.count
                        // Most pictures are close to nothing: one look at the row's largest product says so.
                        var largest: Float = -.infinity
                        vDSP_maxv(line + start, 1, &largest, vDSP_Length(columns.count - start))
                        guard largest >= least else { continue }
                        let one = rowsHere.lowerBound + row
                        for column in start ..< columns.count where line[column] >= least {
                            let other = columns.lowerBound + column
                            if neighbours[one].count < mostNeighbours { neighbours[one].append(other) }
                            if neighbours[other].count < mostNeighbours { neighbours[other].append(one) }
                        }
                    }
                }
            }
        }
        return neighbours.map { $0.sorted() }
    }

    /// The groups among pictures with these `neighbours`: the picture close to the most others not yet in a group is
    /// taken with them (the first such picture, when several are close to as many), then the same again, until no
    /// picture left is close to another. Each group comes best to keep first, then from better to worse.
    static func groups(neighbours: [[Int]], facts: [KeepScore.Facts]) -> [[Int]] {
        var left = neighbours.map(\.count)
        var taken = [Bool](repeating: false, count: neighbours.count)
        var open = neighbours.indices.filter { left[$0] > 0 }
        var groups: [[Int]] = []
        while let middle = open.max(by: { (left[$0], $1) < (left[$1], $0) }) {
            let members = [middle] + neighbours[middle].filter { !taken[$0] }
            for member in members { taken[member] = true }
            for member in members { for other in neighbours[member] where !taken[other] { left[other] -= 1 } }
            open.removeAll { taken[$0] || left[$0] <= 0 }
            if members.count > 1 { groups.append(KeepScore.ordered(members, facts: facts)) }
        }
        return groups
    }
}

/// Why one picture of several alike is the best to keep: the measure it leads the others on most.
public enum KeepReason: String, Codable, Sendable, CaseIterable {
    case sharpest, bestFaces, bestLooking, mostDetail
    /// It's a photo, where the next best looks like a screenshot or a snapshot of a document.
    case notAScreenshot
    /// They look much the same, and this file is the biggest: saved with the most care.
    case largest
    /// They look much the same, and this one has been here longest.
    case oldest

    /// What the review says about it, beside the picture.
    public var note: String {
        switch self {
        case .sharpest: "Best to keep: the sharpest of these."
        case .bestFaces: "Best to keep: faces came out best in this one."
        case .bestLooking: "Best to keep: the best looking of these."
        case .mostDetail: "Best to keep: the most detailed of these."
        case .notAScreenshot: "Best to keep: a photo, not a screenshot."
        case .largest: "Best to keep: they look much the same, and this is the biggest file."
        case .oldest: "Best to keep: they look much the same, and this one has been here longest."
        }
    }
}

/// Picks which of several pictures alike is best to keep, on sharpness, how well faces came out, how good it looks
/// (macOS 15 and later) and how many pixels it has, each judged only against the others, so a measure on which they
/// barely differ decides nothing. A screenshot or a snapshot of a document loses to a photo. When they look the same on
/// every measure, the biggest file is kept, then the oldest.
enum KeepScore {
    struct Facts: Equatable {
        var path: String
        var sharpness: Double
        var faceQuality: Double?
        var aesthetics: Double?
        var isUtility: Bool?
        var pixels: Int
        var size: Int64
        var modified: Date

        init(path: String, sharpness: Double, faceQuality: Double? = nil, aesthetics: Double? = nil,
             isUtility: Bool? = nil, pixels: Int, size: Int64, modified: Date) {
            self.path = path
            self.sharpness = sharpness
            self.faceQuality = faceQuality
            self.aesthetics = aesthetics
            self.isUtility = isUtility
            self.pixels = pixels
            self.size = size
            self.modified = modified
        }

        init(_ print: ImagePrint) {
            self.init(path: print.path, sharpness: print.sharpness, faceQuality: print.faceQuality,
                      aesthetics: print.aesthetics, isUtility: print.isUtility, pixels: print.analysis.pixels,
                      size: print.size, modified: print.modified)
        }
    }

    /// How much each measure counts.
    static let weights: [KeepReason: Double] = [.sharpest: 0.35, .bestFaces: 0.25, .bestLooking: 0.25, .mostDetail: 0.15]
    static let utilityWeight = 0.15

    /// Each picture's place on each measure, from 0 for the worst of them to 1 for the best; nothing for a measure on
    /// which they don't really differ.
    static func parts(_ facts: [Facts]) -> [[KeepReason: Double]] {
        var parts = [[KeepReason: Double]](repeating: [:], count: facts.count)
        func spread(_ reason: KeepReason, _ values: [Double], least: Double) {
            guard let low = values.min(), let high = values.max(), high - low >= least else { return }
            for (index, value) in values.enumerated() { parts[index][reason] = (value - low) / (high - low) }
        }
        // Sharpness and pixels count by how many times more, not how much more.
        spread(.sharpest, facts.map { log(max($0.sharpness, 1e-9)) }, least: log(1.1))
        spread(.mostDetail, facts.map { log(Double(max($0.pixels, 1))) }, least: log(1.05))
        if facts.contains(where: { $0.faceQuality != nil }) {
            spread(.bestFaces, facts.map { $0.faceQuality ?? 0 }, least: 0.05)
        }
        if facts.contains(where: { $0.aesthetics != nil }) {
            spread(.bestLooking, facts.map { $0.aesthetics ?? -1 }, least: 0.05)
        }
        return parts
    }

    /// Each picture's score among the others: higher is better to keep.
    static func scores(_ facts: [Facts]) -> [Double] {
        let parts = parts(facts)
        let someUseful = facts.contains { $0.isUtility == true } && facts.contains { $0.isUtility != true }
        return facts.indices.map { index in
            let measured = parts[index].reduce(0) { $0 + (weights[$1.key] ?? 0) * $1.value }
            return measured - (someUseful && facts[index].isUtility == true ? utilityWeight : 0)
        }
    }

    /// Whether `one` is better to keep than `other`, given their scores.
    static func isBetter(_ one: (Double, Facts), than other: (Double, Facts)) -> Bool {
        if abs(one.0 - other.0) > 1e-9 { return one.0 > other.0 }
        if one.1.size != other.1.size { return one.1.size > other.1.size }
        if one.1.modified != other.1.modified { return one.1.modified < other.1.modified }
        return one.1.path < other.1.path
    }

    /// Where the best to keep is among `facts`.
    static func best(of facts: [Facts]) -> Int {
        let scores = scores(facts)
        return facts.indices.min { isBetter((scores[$0], facts[$0]), than: (scores[$1], facts[$1])) } ?? 0
    }

    /// `members` (indices into `facts`) from best to keep to worst, judged among themselves.
    static func ordered(_ members: [Int], facts: [Facts]) -> [Int] {
        let scores = scores(members.map { facts[$0] })
        return members.indices.sorted { isBetter((scores[$0], facts[members[$0]]), than: (scores[$1], facts[members[$1]])) }
            .map { members[$0] }
    }

    /// Why the first of `facts` is best to keep: the measure it leads the next best on most, weighed.
    static func reason(_ facts: [Facts]) -> KeepReason {
        guard facts.count > 1 else { return .oldest }
        let parts = parts(facts)
        let scores = scores(facts)
        let runnerUp = facts.indices.dropFirst().max { scores[$0] < scores[$1] } ?? 1
        let leads = KeepReason.allCases.compactMap { reason -> (KeepReason, Double)? in
            guard let weight = weights[reason], let mine = parts[0][reason] else { return nil }
            return (reason, weight * (mine - (parts[runnerUp][reason] ?? 0)))
        }
        if let lead = leads.max(by: { $0.1 < $1.1 }), lead.1 > 0 { return lead.0 }
        if facts[0].isUtility != true, facts[runnerUp].isUtility == true { return .notAScreenshot }
        return facts[0].size > facts[runnerUp].size ? .largest : .oldest
    }
}
