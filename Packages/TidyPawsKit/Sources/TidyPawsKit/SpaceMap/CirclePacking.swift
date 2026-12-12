// Ported from d3-hierarchy's `pack`, `packSiblings` and `packEnclose` (https://github.com/d3/d3-hierarchy).
// Copyright 2010-2021 Mike Bostock. ISC licence.

import Foundation

/// One circle of a bubble chart.
public struct PackedCircle: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var r: Double

    public init(x: Double, y: Double, r: Double) {
        self.x = x
        self.y = y
        self.r = r
    }
}

/// Where the bubbles of one Space Map level go.
public struct CircleLayout: Codable, Sendable, Equatable {
    /// One for each value, in the same order. A value of nothing gets a circle of no size in the middle.
    public var circles: [PackedCircle]
    /// The circle around them all, which fills the box across its shorter side.
    public var enclosing: PackedCircle

    public init(circles: [PackedCircle], enclosing: PackedCircle) {
        self.circles = circles
        self.enclosing = enclosing
    }
}

/// Packs circles whose areas follow their values as tightly as it can, the way d3's `pack` does. Each circle is placed
/// against two already on the outside of the pile, starting from the pair nearest the middle, and moved on along the
/// outside if it would overlap another; then the smallest circle around them all is found (Welzl's algorithm, with the
/// circles in a shuffled order) and everything is scaled to fit. The shuffle uses a fixed sequence, so the same values
/// always give the same picture.
public enum CirclePacking {
    /// Lays out one circle per value in a box `width` by `height`, centred, with `padding` points about kept between
    /// neighbours. Values are best sorted largest first, which gives the familiar look of big bubbles in the middle.
    public static func pack(_ values: [Double], width: Double, height: Double, padding: Double = 0) -> CircleLayout {
        let side = max(0, min(width, height))
        let centreX = width / 2, centreY = height / 2
        let middle = PackedCircle(x: centreX, y: centreY, r: 0)
        let enclosing = PackedCircle(x: centreX, y: centreY, r: side / 2)
        let packed = values.indices.filter { values[$0] > 0 && values[$0].isFinite }
        guard !packed.isEmpty, side > 0 else {
            return CircleLayout(circles: Array(repeating: middle, count: values.count), enclosing: enclosing)
        }

        var random = Random()
        var circles = packed.map { Circle(x: 0, y: 0, r: values[$0].squareRoot()) }
        // Packed once as they are, to learn how big the pile is, so the padding can be given in the pile's own units;
        // then again with every circle grown by the padding, which keeps that much between neighbours.
        var radius = packSiblings(&circles, &random)
        let grow = padding > 0 ? padding * radius / side : 0
        for index in circles.indices { circles[index].r += grow }
        radius = packSiblings(&circles, &random)
        for index in circles.indices { circles[index].r -= grow }
        radius += grow

        let scale = side / (2 * radius)
        var result = Array(repeating: middle, count: values.count)
        for (circle, index) in zip(circles, packed) {
            result[index] = PackedCircle(x: centreX + scale * circle.x, y: centreY + scale * circle.y, r: scale * circle.r)
        }
        return CircleLayout(circles: result, enclosing: enclosing)
    }

    /// The same, in a square `side` points across.
    public static func pack(_ values: [Double], side: Double, padding: Double = 0) -> CircleLayout {
        pack(values, width: side, height: side, padding: padding)
    }

    // MARK: Siblings

    struct Circle: Equatable {
        var x: Double
        var y: Double
        var r: Double
    }

    /// Places `circles` side by side around (0, 0), each touching others and none overlapping, and returns the radius
    /// of the circle around them all, which is centred on (0, 0).
    static func packSiblings(_ circles: inout [Circle], _ random: inout Random) -> Double {
        let count = circles.count
        guard count > 0 else { return 0 }
        circles[0].x = 0
        circles[0].y = 0
        guard count > 1 else { return circles[0].r }
        circles[0].x = -circles[1].r
        circles[1].x = circles[0].r
        circles[1].y = 0
        guard count > 2 else { return circles[0].r + circles[1].r }
        place(circles[1], circles[0], &circles[2])

        // The front chain: the circles on the outside of the pile, in a ring, by index.
        var next = Array(repeating: 0, count: count)
        var previous = Array(repeating: 0, count: count)
        var a = 0, b = 1, c = 2
        next[a] = b; previous[c] = b
        next[b] = c; previous[a] = c
        next[c] = a; previous[b] = a

        var index = 3
        placing: while index < count {
            place(circles[a], circles[b], &circles[index])
            c = index
            // Look along the chain both ways from a and b, nearest first by distance along the chain, for a circle the
            // new one overlaps. If there's one, it replaces a or b, and the new circle is placed again.
            var j = next[b], k = previous[a]
            var sj = circles[b].r, sk = circles[a].r
            repeat {
                if sj <= sk {
                    if intersects(circles[j], circles[c]) {
                        b = j
                        next[a] = b
                        previous[b] = a
                        continue placing
                    }
                    sj += circles[j].r
                    j = next[j]
                } else {
                    if intersects(circles[k], circles[c]) {
                        a = k
                        next[a] = b
                        previous[b] = a
                        continue placing
                    }
                    sk += circles[k].r
                    k = previous[k]
                }
            } while j != next[k]

            // It fits: it goes into the chain between a and b.
            previous[c] = a
            next[c] = b
            next[a] = c
            previous[b] = c
            b = c

            // The next circle goes against the pair whose meeting point is nearest the middle.
            var best = score(a, circles, next)
            c = next[c]
            while c != b {
                let candidate = score(c, circles, next)
                if candidate < best {
                    a = c
                    best = candidate
                }
                c = next[c]
            }
            b = next[a]
            index += 1
        }

        // Only the chain can touch the enclosing circle.
        var chain = [circles[b]]
        c = next[b]
        while c != b {
            chain.append(circles[c])
            c = next[c]
        }
        let around = packEnclose(chain, &random)
        for index in circles.indices {
            circles[index].x -= around.x
            circles[index].y -= around.y
        }
        return around.r
    }

    /// Puts `c` against both `a` and `b`, on the side to the left going from `a` to `b`.
    static func place(_ b: Circle, _ a: Circle, _ c: inout Circle) {
        let dx = b.x - a.x, dy = b.y - a.y
        let d2 = dx * dx + dy * dy
        guard d2 != 0 else {
            c.x = a.x + c.r
            c.y = a.y
            return
        }
        let a2 = (a.r + c.r) * (a.r + c.r)
        let b2 = (b.r + c.r) * (b.r + c.r)
        if a2 > b2 {
            let x = (d2 + b2 - a2) / (2 * d2)
            let y = max(0, b2 / d2 - x * x).squareRoot()
            c.x = b.x - x * dx - y * dy
            c.y = b.y - x * dy + y * dx
        } else {
            let x = (d2 + a2 - b2) / (2 * d2)
            let y = max(0, a2 / d2 - x * x).squareRoot()
            c.x = a.x + x * dx - y * dy
            c.y = a.y + x * dy + y * dx
        }
    }

    static func intersects(_ a: Circle, _ b: Circle) -> Bool {
        let dr = a.r + b.r - 1e-6, dx = b.x - a.x, dy = b.y - a.y
        return dr > 0 && dr * dr > dx * dx + dy * dy
    }

    /// How far from the middle a circle and the next one on the chain meet, weighted by their sizes, squared.
    static func score(_ node: Int, _ circles: [Circle], _ next: [Int]) -> Double {
        let a = circles[node], b = circles[next[node]]
        let ab = a.r + b.r
        let dx = (a.x * b.r + b.x * a.r) / ab
        let dy = (a.y * b.r + b.y * a.r) / ab
        return dx * dx + dy * dy
    }

    // MARK: Enclosing

    /// The smallest circle around all of `circles`, found Welzl's way: go through them in a shuffled order, and
    /// whenever one is outside the circle so far, rebuild the circle from the few that must touch it.
    static func packEnclose(_ circles: [Circle], _ random: inout Random) -> Circle {
        var circles = circles
        random.shuffle(&circles)
        var basis: [Circle] = []
        var around: Circle?
        var index = 0
        while index < circles.count {
            let circle = circles[index]
            if let around, enclosesWeak(around, circle) {
                index += 1
                continue
            }
            // It can't happen with real circles, but rounding mustn't leave the loop going round for ever.
            guard let extended = extendBasis(basis, circle) else { return roughlyAround(circles) }
            basis = extended
            around = encloseBasis(basis)
            index = 0
        }
        return around ?? Circle(x: 0, y: 0, r: 0)
    }

    /// The smallest set of circles, `p` among them, whose enclosing circle holds everything in `basis` as well.
    static func extendBasis(_ basis: [Circle], _ p: Circle) -> [Circle]? {
        if enclosesWeakAll(p, basis) { return [p] }
        for i in basis.indices where enclosesNot(p, basis[i]) && enclosesWeakAll(encloseBasis2(basis[i], p), basis) {
            return [basis[i], p]
        }
        guard basis.count >= 2 else { return nil }
        for i in 0..<(basis.count - 1) {
            for j in (i + 1)..<basis.count {
                if enclosesNot(encloseBasis2(basis[i], basis[j]), p),
                   enclosesNot(encloseBasis2(basis[i], p), basis[j]),
                   enclosesNot(encloseBasis2(basis[j], p), basis[i]),
                   enclosesWeakAll(encloseBasis3(basis[i], basis[j], p), basis) {
                    return [basis[i], basis[j], p]
                }
            }
        }
        return nil
    }

    static func enclosesNot(_ a: Circle, _ b: Circle) -> Bool {
        let dr = a.r - b.r, dx = b.x - a.x, dy = b.y - a.y
        return dr < 0 || dr * dr < dx * dx + dy * dy
    }

    /// Whether `a` holds `b`, allowing for rounding.
    static func enclosesWeak(_ a: Circle, _ b: Circle) -> Bool {
        let dr = a.r - b.r + max(a.r, b.r, 1) * 1e-9, dx = b.x - a.x, dy = b.y - a.y
        return dr > 0 && dr * dr > dx * dx + dy * dy
    }

    static func enclosesWeakAll(_ a: Circle, _ basis: [Circle]) -> Bool {
        basis.allSatisfy { enclosesWeak(a, $0) }
    }

    static func encloseBasis(_ basis: [Circle]) -> Circle {
        switch basis.count {
        case 1: basis[0]
        case 2: encloseBasis2(basis[0], basis[1])
        default: encloseBasis3(basis[0], basis[1], basis[2])
        }
    }

    /// The smallest circle around two circles: along the line through their centres.
    static func encloseBasis2(_ a: Circle, _ b: Circle) -> Circle {
        let x21 = b.x - a.x, y21 = b.y - a.y, r21 = b.r - a.r
        let l = (x21 * x21 + y21 * y21).squareRoot()
        return Circle(x: (a.x + b.x + x21 / l * r21) / 2, y: (a.y + b.y + y21 / l * r21) / 2, r: (l + a.r + b.r) / 2)
    }

    /// The circle touching three circles from outside (Apollonius' problem), solved as a quadratic in its radius.
    static func encloseBasis3(_ a: Circle, _ b: Circle, _ c: Circle) -> Circle {
        let x1 = a.x, y1 = a.y, r1 = a.r
        let x2 = b.x, y2 = b.y, r2 = b.r
        let x3 = c.x, y3 = c.y, r3 = c.r
        let a2 = x1 - x2, a3 = x1 - x3
        let b2 = y1 - y2, b3 = y1 - y3
        let c2 = r2 - r1, c3 = r3 - r1
        let d1 = x1 * x1 + y1 * y1 - r1 * r1
        let d2 = d1 - x2 * x2 - y2 * y2 + r2 * r2
        let d3 = d1 - x3 * x3 - y3 * y3 + r3 * r3
        let ab = a3 * b2 - a2 * b3
        let xa = (b2 * d3 - b3 * d2) / (ab * 2) - x1
        let xb = (b3 * c2 - b2 * c3) / ab
        let ya = (a3 * d2 - a2 * d3) / (ab * 2) - y1
        let yb = (a2 * c3 - a3 * c2) / ab
        let qa = xb * xb + yb * yb - 1
        let qb = 2 * (r1 + xa * xb + ya * yb)
        let qc = xa * xa + ya * ya - r1 * r1
        let r = -(abs(qa) > 1e-6 ? (qb + (qb * qb - 4 * qa * qc).squareRoot()) / (2 * qa) : qc / qb)
        return Circle(x: x1 + xa + xb * r, y: y1 + ya + yb * r, r: r)
    }

    /// A circle around all of `circles` that's big enough, if not the smallest.
    static func roughlyAround(_ circles: [Circle]) -> Circle {
        guard !circles.isEmpty else { return Circle(x: 0, y: 0, r: 0) }
        var x = 0.0, y = 0.0
        for circle in circles {
            x += circle.x
            y += circle.y
        }
        x /= Double(circles.count)
        y /= Double(circles.count)
        var r = 0.0
        for circle in circles {
            let dx = circle.x - x, dy = circle.y - y
            r = max(r, (dx * dx + dy * dy).squareRoot() + circle.r)
        }
        return Circle(x: x, y: y, r: r)
    }

    // MARK: Shuffling

    /// The linear congruential generator d3 uses (the "Numerical Recipes" constants), starting from 1 each time, so the
    /// same values always give the same layout.
    struct Random {
        private var state: UInt64 = 1

        mutating func next() -> Double {
            state = (1_664_525 &* state &+ 1_013_904_223) & 0xFFFF_FFFF
            return Double(state) / 4_294_967_296
        }

        /// Fisher–Yates, from the end.
        mutating func shuffle<T>(_ array: inout [T]) {
            var remaining = array.count
            while remaining > 0 {
                let pick = Int(next() * Double(remaining))
                remaining -= 1
                array.swapAt(remaining, pick)
            }
        }
    }
}
