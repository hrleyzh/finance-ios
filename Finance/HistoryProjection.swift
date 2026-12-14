import Foundation

struct HistoryProjection {
    static func points(snapshot: Snapshot, currency: String, period: Period) -> [ChartPoint] {
        guard let end = Snapshot.date(snapshot.asOf) else { return [] }
        var values = snapshot.history.compactMap { item -> ChartPoint? in
            guard let date = Snapshot.date(item.date) else { return nil }
            return ChartPoint(id: Int(date.timeIntervalSince1970), date: date,
                              value: snapshot.converted(minor: item.totalMinor, from: item.currency, to: currency))
        }
        let current = snapshot.accounts.reduce(0.0) { $0 + snapshot.converted(minor: $1.amountMinor, from: $1.currency, to: currency) }
        values.removeAll { $0.date == end }
        values.append(ChartPoint(id: Int(end.timeIntervalSince1970), date: end, value: current))
        values.sort { $0.date < $1.date }
        if period == .all { return values }
        let start = period.startDate(ending: end)
        let previous = values.last { $0.date <= start }
        var selected = values.filter { $0.date >= start }
        if let previous, !selected.contains(where: { $0.id == previous.id }) { selected.insert(previous, at: 0) }
        return selected
    }
    /// How many vertices a plot of this width can usefully show: about one every 2.5 points.
    /// More than that costs drawing and scrubbing time without adding visible detail.
    static func pointBudget(width: CGFloat) -> Int {
        width > 0 ? min(max(Int(width / 2.5), 60), 180) : 140
    }

    /// Thins a series to `limit` real points, keeping the first, the last and the peaks and dips
    /// that give the line its shape (largest-triangle-three-buckets). Values are never averaged.
    static func decimated(_ points: [ChartPoint], limit: Int) -> [ChartPoint] {
        guard limit >= 3, points.count > limit else { return points }
        let x = points.map { $0.date.timeIntervalSince1970 }
        let bucket = Double(points.count - 2) / Double(limit - 2)
        var kept = [points[0]]
        var anchor = 0
        for index in 0..<(limit - 2) {
            let start = Int(Double(index) * bucket) + 1
            let end = min(Int(Double(index + 1) * bucket) + 1, points.count - 1)
            let nextEnd = min(Int(Double(index + 2) * bucket) + 1, points.count)
            let next = end..<max(nextEnd, end + 1)
            let meanX = next.reduce(0.0) { $0 + x[$1] } / Double(next.count)
            let meanY = next.reduce(0.0) { $0 + points[$1].value } / Double(next.count)
            var best = start, bestArea = -1.0
            for candidate in start..<max(end, start + 1) {
                let area = abs((x[anchor] - meanX) * (points[candidate].value - points[anchor].value)
                               - (x[anchor] - x[candidate]) * (meanY - points[anchor].value))
                if area > bestArea { bestArea = area; best = candidate }
            }
            kept.append(points[best])
            anchor = best
        }
        kept.append(points[points.count - 1])
        return kept
    }
    static func domain(_ points: [ChartPoint]) -> ClosedRange<Double> {
        let low = points.map(\.value).min() ?? 0
        let high = points.map(\.value).max() ?? 0
        let padding = max((high-low)*0.08, max(abs(high)*0.005, 1))
        return (low-padding)...(high+padding)
    }
}
