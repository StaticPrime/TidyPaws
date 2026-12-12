import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Space Map: packing bubbles")
struct CirclePackingTests {
    /// Sets of sizes like those a folder holds: even, uneven, a giant among crumbs, and a couple of hundred of all sorts.
    static let samples: [[Double]] = {
        var random = CirclePacking.Random()
        let many = (0..<200).map { _ in pow(10, 3 + 6 * random.next()).rounded() }
        return [
            [1, 1, 1],
            [5, 4, 3, 2, 1],
            [1_000_000, 1, 1, 1, 1, 1, 1, 1, 1, 1],
            Array(repeating: 7, count: 40),
            (1...60).map { Double($0 * $0) }.reversed(),
            many.sorted(by: >),
            many,
        ]
    }()

    func distance(_ a: PackedCircle, _ b: PackedCircle) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    @Test("No two circles overlap", arguments: samples)
    func noOverlaps(values: [Double]) {
        let layout = CirclePacking.pack(values, width: 800, height: 800)
        let circles = layout.circles
        let epsilon = 1e-6 * layout.enclosing.r
        for i in circles.indices {
            for j in circles.indices where j > i {
                #expect(distance(circles[i], circles[j]) >= circles[i].r + circles[j].r - epsilon)
            }
        }
    }

    @Test("Every circle lies inside the enclosing one, which fills the box", arguments: samples)
    func inside(values: [Double]) {
        let layout = CirclePacking.pack(values, width: 600, height: 400)
        #expect(layout.enclosing == PackedCircle(x: 300, y: 200, r: 200))
        let epsilon = 1e-6 * layout.enclosing.r
        for circle in layout.circles {
            #expect(distance(circle, layout.enclosing) + circle.r <= layout.enclosing.r + epsilon)
        }
        // At least one circle touches it: the pile is scaled to fit, not merely placed inside.
        let gaps = layout.circles.map { layout.enclosing.r - distance($0, layout.enclosing) - $0.r }
        #expect((gaps.min() ?? 1) < epsilon)
    }

    @Test("Areas follow the values", arguments: samples)
    func areas(values: [Double]) {
        for padding in [0.0, 3.0] {
            let layout = CirclePacking.pack(values, width: 500, height: 500, padding: padding)
            let ratios = zip(layout.circles, values).map { $0.r * $0.r / $1 }
            let first = ratios[0]
            #expect(ratios.allSatisfy { abs($0 - first) <= first * 1e-9 })
        }
    }

    @Test("The same values always give the same picture", arguments: samples)
    func deterministic(values: [Double]) {
        let first = CirclePacking.pack(values, width: 640, height: 480, padding: 2)
        let second = CirclePacking.pack(values, width: 640, height: 480, padding: 2)
        #expect(first == second)
    }

    @Test("Padding keeps neighbours apart; without it they touch")
    func padding() {
        let values = Self.samples[4]
        func closest(_ layout: CircleLayout) -> Double {
            var gap = Double.infinity
            for i in layout.circles.indices {
                for j in layout.circles.indices where j > i {
                    let a = layout.circles[i], b = layout.circles[j]
                    gap = min(gap, distance(a, b) - a.r - b.r)
                }
            }
            return gap
        }
        #expect(abs(closest(CirclePacking.pack(values, width: 800, height: 800))) < 1e-6 * 400)
        #expect(closest(CirclePacking.pack(values, width: 800, height: 800, padding: 4)) > 2)
    }

    @Test("Known layouts: one fills the box, two sit side by side, three equal ones make a triangle")
    func knownLayouts() {
        let one = CirclePacking.pack([42], side: 100)
        #expect(one.circles == [PackedCircle(x: 50, y: 50, r: 50)])

        // Radii 1 and 2 side by side span 6, scaled to the box's 100.
        let two = CirclePacking.pack([1, 4], width: 100, height: 100)
        #expect(abs(two.circles[0].r - 100.0 / 6) < 1e-9)
        #expect(abs(two.circles[1].r - 200.0 / 6) < 1e-9)
        #expect(abs(two.circles[0].x - 100.0 / 6) < 1e-9)
        #expect(abs(two.circles[1].x - (50 + 100.0 / 6)) < 1e-9)
        #expect(two.circles.allSatisfy { abs($0.y - 50) < 1e-9 })

        // Three equal circles, each touching the other two, inside a circle of radius 1 + 2/√3 times theirs.
        let three = CirclePacking.pack([1, 1, 1], side: 100)
        let r = 50 / (1 + 2 / 3.0.squareRoot())
        for circle in three.circles { #expect(abs(circle.r - r) < 1e-9) }
        for i in 0..<3 {
            #expect(abs(distance(three.circles[i], three.circles[(i + 1) % 3]) - 2 * r) < 1e-9)
            #expect(abs(distance(three.circles[i], three.enclosing) - (50 - r)) < 1e-9)
        }
    }

    @Test("Nothing gets a circle of no size in the middle, and the rest are packed as usual")
    func nothing() {
        let layout = CirclePacking.pack([0, 9, -3, .nan, 16], width: 200, height: 100)
        #expect(layout.circles[0] == PackedCircle(x: 100, y: 50, r: 0))
        #expect(layout.circles[2].r == 0)
        #expect(layout.circles[3].r == 0)
        #expect(abs(layout.circles[1].r / layout.circles[4].r - 3.0 / 4) < 1e-9)
        #expect(CirclePacking.pack([], width: 100, height: 100).circles.isEmpty)
        #expect(CirclePacking.pack([0, 0], width: 100, height: 100).circles.allSatisfy { $0.r == 0 })
        #expect(CirclePacking.pack([5], width: 0, height: 100).circles.allSatisfy { $0.r == 0 })
    }

    @Test("The enclosing circle of circles found Welzl's way is the smallest")
    func enclosing() {
        var random = CirclePacking.Random()
        let circles = [CirclePacking.Circle(x: 0, y: 0, r: 1), CirclePacking.Circle(x: 10, y: 0, r: 1),
                       CirclePacking.Circle(x: 5, y: 1, r: 1)]
        let around = CirclePacking.packEnclose(circles, &random)
        #expect(abs(around.x - 5) < 1e-9)
        #expect(abs(around.y) < 1e-9)
        #expect(abs(around.r - 6) < 1e-9)
    }
}
