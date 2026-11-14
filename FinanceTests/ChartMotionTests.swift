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

    func testDecimationKeepsEndsExtremesAndRealPoints() {
        let day: TimeInterval = 86_400
        var points = (0..<400).map { ChartPoint(id: $0, date: Date(timeIntervalSince1970: Double($0) * day), value: 100 + Double($0 % 7)) }
        points[137] = ChartPoint(id: 137, date: points[137].date, value: 900)
        points[260] = ChartPoint(id: 260, date: points[260].date, value: -400)
        let thinned = HistoryProjection.decimated(points, limit: 120)
        XCTAssertEqual(thinned.count, 120)
        XCTAssertEqual(thinned.first?.id, 0)
        XCTAssertEqual(thinned.last?.id, 399)
        XCTAssertTrue(thinned.contains { $0.id == 137 })
        XCTAssertTrue(thinned.contains { $0.id == 260 })
        XCTAssertEqual(thinned.map(\.id), thinned.map(\.id).sorted())
        for point in thinned { XCTAssertEqual(point.value, points[point.id].value) }
        XCTAssertEqual(HistoryProjection.decimated(Array(points.prefix(50)), limit: 120).count, 50)
        XCTAssertEqual(HistoryProjection.pointBudget(width: 0), 140)
        XCTAssertEqual(HistoryProjection.pointBudget(width: 350), 140)
        XCTAssertEqual(HistoryProjection.pointBudget(width: 1_000), 180)
    }
}
