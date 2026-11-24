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

    func testDrawnCurvePassesThroughEveryVertexWithoutOvershoot() {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 200)
        let vertices = target.map { PlotGeometry.location(of: $0, domain: 0...100, in: rect) }
        XCTAssertEqual(vertices[0], CGPoint(x: 0, y: 40))
        XCTAssertEqual(vertices[3], CGPoint(x: 300, y: 100))
        let path = PlotGeometry.monotonePath(through: vertices)
        var ends: [CGPoint] = []
        path.forEach { element in
            switch element {
            case .move(let point), .line(let point): ends.append(point)
            case .curve(let point, _, _): ends.append(point)
            default: break
            }
        }
        XCTAssertEqual(ends, vertices)
        let bounds = path.boundingRect
        XCTAssertGreaterThanOrEqual(bounds.minY, vertices.map(\.y).min()! - 0.5)
        XCTAssertLessThanOrEqual(bounds.maxY, vertices.map(\.y).max()! + 0.5)
    }

    func testDayParsingMatchesTheCalendar() {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        var day = formatter.date(from: "1999-12-25")!
        for _ in 0..<12_000 {
            XCTAssertEqual(Snapshot.date(formatter.string(from: day)), day)
            day = day.addingTimeInterval(86_400)
        }
        for bad in ["2026-02-29", "2100-02-29", "2026-13-01", "2026-00-10", "2026-04-31", "2026-4-01", "2026-04-01T", "２０２６-04-01", "0000-01-01"] {
            XCTAssertNil(Snapshot.date(bad), bad)
        }
        XCTAssertNotNil(Snapshot.date("2024-02-29"))
        XCTAssertNotNil(Snapshot.date("2000-02-29"))
    }
}
