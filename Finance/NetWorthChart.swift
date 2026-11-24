import SwiftUI

struct ChartMorphState: Equatable { let points: [PlotPoint]; let domain: ClosedRange<Double>; let start: Date }

/// The line and area, drawn as two paths in one `Canvas`. Scrubbing never changes its inputs, so
/// SwiftUI skips it entirely while a finger moves; only `ChartSelectionOverlay` redraws. During a
/// range morph each frame rebuilds a couple of paths rather than hundreds of chart marks.
struct NetWorthPlot: View, Equatable {
    let target: [PlotPoint]
    let domain: ClosedRange<Double>
    let morph: ChartMorphState?
    let showsLatestMarker: Bool

    var body: some View {
        TimelineView(.animation(paused: morph == nil)) { context in
            let progress = morph.map { ChartMorph.progress(elapsed: context.date.timeIntervalSince($0.start)) } ?? 1
            let plot = morph.map { ChartMorph.points(from: $0.points, to: target, progress: progress) } ?? target
            let domain = morph.map { ChartMorph.domain(from: $0.domain, to: self.domain, progress: progress) } ?? self.domain
            Canvas { context, size in
                let rect = PlotGeometry.plotRect(in: size)
                let vertices = plot.map { PlotGeometry.location(of: $0, domain: domain, in: rect) }
                guard let first = vertices.first, let last = vertices.last else { return }
                let line = PlotGeometry.monotonePath(through: vertices)
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: rect.maxY))
                area.addLine(to: CGPoint(x: first.x, y: rect.maxY))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [Theme.accent.opacity(0.22), Theme.accent.opacity(0)]),
                                                         startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
                context.stroke(line, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if showsLatestMarker {
                    let radius = PlotGeometry.dotDiameter / 2
                    context.fill(Path(ellipseIn: CGRect(x: last.x - radius, y: last.y - radius, width: radius * 2, height: radius * 2)),
                                 with: .color(Theme.accent))
                }
            }
            .padding(-PlotGeometry.bleed)
        }
        .transaction { $0.animation = nil }
    }
}

/// Maps plot points to the drawing rectangle and builds the curve through them.
enum PlotGeometry {
    static let dotDiameter: CGFloat = 5.6
    /// Canvases clip to their bounds, so they extend this far past the layout frame to keep the
    /// end dot and the line's round caps whole at the edges.
    static let bleed: CGFloat = 4

    static func plotRect(in canvas: CGSize) -> CGRect {
        CGRect(origin: .zero, size: canvas).insetBy(dx: bleed, dy: bleed)
    }

    static func location(of point: PlotPoint, domain: ClosedRange<Double>, in rect: CGRect) -> CGPoint {
        let span = domain.upperBound - domain.lowerBound
        let fraction = span > 0 ? (point.value - domain.lowerBound) / span : 0.5
        return CGPoint(x: rect.minX + point.position * rect.width, y: rect.maxY - fraction * rect.height)
    }

    /// A monotone cubic through every vertex (the same rule as Swift Charts' `.monotone`): it
    /// rounds corners without overshooting, so peaks stay true and the scrub dot sits on the line.
    static func monotonePath(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            if points.count == 2 { path.addLine(to: points[1]) }
            return path
        }
        let n = points.count
        let widths = (0..<n - 1).map { points[$0 + 1].x - points[$0].x }
        let slopes = (0..<n - 1).map { widths[$0] > 0 ? (points[$0 + 1].y - points[$0].y) / widths[$0] : 0 }
        var tangents = [CGFloat](repeating: 0, count: n)
        for i in 1..<n - 1 {
            let (h0, h1, s0, s1) = (widths[i - 1], widths[i], slopes[i - 1], slopes[i])
            guard h0 + h1 > 0 else { continue }
            let p = (s0 * h1 + s1 * h0) / (h0 + h1)
            let sign: (CGFloat) -> CGFloat = { $0 < 0 ? -1 : 1 }
            tangents[i] = (sign(s0) + sign(s1)) * min(abs(s0), abs(s1), 0.5 * abs(p))
        }
        tangents[0] = (3 * slopes[0] - tangents[1]) / 2
        tangents[n - 1] = (3 * slopes[n - 2] - tangents[n - 2]) / 2
        for i in 0..<n - 1 {
            let a = points[i], b = points[i + 1], third = widths[i] / 3
            path.addCurve(to: b, control1: CGPoint(x: a.x + third, y: a.y + third * tangents[i]),
                          control2: CGPoint(x: b.x - third, y: b.y - third * tangents[i + 1]))
        }
        return path
    }
}

/// The scrub rule and dot, drawn directly in the plot's coordinates.
struct ChartSelectionOverlay: View {
    let point: PlotPoint?
    let domain: ClosedRange<Double>

    var body: some View {
        Canvas { context, size in
            guard let point else { return }
            let rect = PlotGeometry.plotRect(in: size)
            let location = PlotGeometry.location(of: point, domain: domain, in: rect)
            var rule = Path()
            rule.move(to: CGPoint(x: location.x, y: rect.minY))
            rule.addLine(to: CGPoint(x: location.x, y: rect.maxY))
            context.stroke(rule, with: .color(Theme.rule), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            let radius = PlotGeometry.dotDiameter / 2
            context.fill(Path(ellipseIn: CGRect(x: location.x - radius, y: location.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(Theme.accent))
        }
        .padding(-PlotGeometry.bleed)
        .allowsHitTesting(false)
    }
}

/// Start and end dates at rest; while scrubbing, the selected date sits under the finger.
struct ChartDateRow: View {
    let start: String
    let end: String
    let selected: (label: String, position: Double)?

    var body: some View {
        GeometryReader { geometry in
            if let selected {
                let x = selected.position * geometry.size.width
                Text(selected.label).fixedSize()
                    .position(x: min(max(x, 24), geometry.size.width - 24), y: geometry.size.height / 2)
            } else {
                HStack { Text(start); Spacer(); Text(end) }
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(height: 14)
        .font(Theme.caption).foregroundStyle(.secondary).monospacedDigit()
    }
}
