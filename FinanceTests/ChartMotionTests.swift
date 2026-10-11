import XCTest
@testable import Finance

final class ChartMotionTests: XCTestCase {
    private let source = [
        PlotPoint(id: 0, position: 0, value: 20),
        PlotPoint(id: 1, position: 0.2, value: 70),
        PlotPoint(id: 2, position: 1, value: 40),
    ]
    private let target = [
        PlotPoint(id: 0, position: 0, value: 80),
        PlotPoint(id: 1, position: 0.7, value: 10),
        PlotPoint(id: 2, position: 0.9, value: 60),
        PlotPoint(id: 3, position: 1, value: 50),
    ]

    func testDifferentRangeLengthsKeepStableTopologyAndIntermediateGeometry() {
        let start = ChartMorph.points(from: source, to: target, progress: 0)
        let middle = ChartMorph.points(from: source, to: target, progress: 0.5)
        let end = ChartMorph.points(from: source, to: target, progress: 1)
        XCTAssertEqual(start.map(\.id), middle.map(\.id))
        XCTAssertEqual(middle.map(\.id), end.map(\.id))
        XCTAssertEqual(start.map(\.position), end.map(\.position))
        XCTAssertNotEqual(middle, start)
        XCTAssertNotEqual(middle, end)
        for point in middle {
            let from = ChartMorph.value(at: point.position, in: source)
            let to = ChartMorph.value(at: point.position, in: target)
            XCTAssertEqual(point.value, (from + to) / 2, accuracy: 1e-9)
        }
        XCTAssertEqual(ChartMorph.domain(from: 10...80, to: 0...100, progress: 0.5), 5...90)
    }

    func testInterruptedMorphStartsOnTheVisibleCurveAndScale() {
        let progress = ChartMorph.progress(elapsed: 0.12)
        let visible = ChartMorph.points(from: source, to: target, progress: progress)
        let visibleDomain = ChartMorph.domain(from: 10...80, to: 0...100, progress: progress)
        let next = [PlotPoint(id: 0, position: 0, value: 100), PlotPoint(id: 1, position: 0.4, value: 30), PlotPoint(id: 2, position: 1, value: 90)]
        let restarted = ChartMorph.points(from: visible, to: next, progress: 0)
        for point in restarted {
            XCTAssertEqual(point.value, ChartMorph.value(at: point.position, in: visible), accuracy: 1e-9)
        }
        XCTAssertEqual(ChartMorph.domain(from: visibleDomain, to: 20...110, progress: 0), visibleDomain)
    }

    func testSpringHasRealIntermediateFramesBeforeSettling() {
        let samples = (0...12).map { ChartMorph.progress(elapsed: ChartMorph.duration * Double($0) / 12) }
        XCTAssertEqual(samples.first, 0)
        XCTAssertEqual(samples.last, 1)
        XCTAssertGreaterThan(Set(samples.filter { $0 > 0 && $0 < 1 }).count, 5)
        XCTAssertTrue(zip(samples, samples.dropFirst()).allSatisfy { pair in pair.0 <= pair.1 })
    }
}
