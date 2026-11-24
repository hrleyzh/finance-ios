import SwiftUI

/// The single page: greeting and currency, headline balance, chart, range picker and breakdown.
struct DashboardView: View {
    @EnvironmentObject private var store: SnapshotStore
    let snapshot: Snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currency = "CAD"
    @State private var period: Period
    @State private var selectedIndex: Int?
    @State private var chartPoints: [ChartPoint]
    @State private var plotPoints: [PlotPoint]
    @State private var plotWidth: CGFloat = 0
    @State private var morph: ChartMorphState?
    /// Ranges the history fills. Derived from the whole history, so it is computed when the
    /// snapshot changes rather than on every body pass (which runs on each scrubbed point).
    @State private var availablePeriods: [Period]
    @GestureState private var isScrubbing = false

    init(snapshot: Snapshot) {
        self.snapshot = snapshot
        let periods = Self.availablePeriods(for: snapshot)
        let initial = Self.defaultPeriod(in: periods)
        _availablePeriods = State(initialValue: periods)
        _period = State(initialValue: initial)
        let points = HistoryProjection.decimated(HistoryProjection.points(snapshot: snapshot, currency: "CAD", period: initial),
                                                 limit: HistoryProjection.pointBudget(width: 0))
        _chartPoints = State(initialValue: points)
        _plotPoints = State(initialValue: ChartMorph.plotted(points))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    headline
                }
                VStack(spacing: 18) {
                    chart
                    Picker("Time range", selection: $period) {
                        ForEach(availablePeriods) { range in Text(range.label).tag(range).accessibilityLabel(range.title) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .onChange(of: period) { _, _ in updatePoints() }
                    .onChange(of: snapshot) { _, _ in
                        availablePeriods = Self.availablePeriods(for: snapshot)
                        if !availablePeriods.contains(period) { period = Self.defaultPeriod(in: availablePeriods) }
                        updatePoints()
                    }
                }
                BreakdownCard(rows: snapshot.breakdown(in: currency))
            }
            .padding(.horizontal, Theme.pagePadding).padding(.top, Theme.pagePadding).padding(.bottom, Theme.sectionSpacing)
        }
        .refreshable { await store.refresh() }
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(Theme.background)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: currency)
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 12) {
            Text(Format.greeting()).font(Theme.title)
                .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            Spacer(minLength: 0)
            Picker("Currency", selection: $currency) {
                Text("USD").tag("USD")
                Text("CAD").tag("CAD")
            }
            .pickerStyle(.segmented).frame(width: 116)
            .onChange(of: currency) { _, _ in updatePoints() }
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Format.money(displayedBalance))
                .font(Theme.headline).monospacedDigit()
                .contentTransition(.numericText(value: displayedBalance))
                .animation(numberAnimation, value: displayedBalance)
                .minimumScaleFactor(0.65).lineLimit(1)
                .accessibilityAction(named: Text("Refresh snapshot")) { Task { await store.refresh() } }
            HStack(spacing: 5) {
                Image(systemName: changeAmount < 0 ? "arrow.down.right" : "arrow.up.right").font(.caption.weight(.semibold))
                rollingNumber(hasComparison ? Format.money(changeAmount) : "—", value: changeAmount)
                rollingNumber(hasComparison ? Format.percent(changePercent) : "", value: changePercent)
                Text(period.label).font(Theme.label).foregroundStyle(.secondary)
            }
            .foregroundStyle(changeAmount < 0 ? Theme.loss : Theme.gain)
        }
    }

    private func rollingNumber(_ text: String, value: Double) -> some View {
        Text(text).font(Theme.number(.subheadline)).monospacedDigit()
            .contentTransition(.numericText(value: value))
            .animation(numberAnimation, value: value)
    }

    private var chart: some View {
        VStack(spacing: 12) {
            ZStack {
                NetWorthPlot(target: plotPoints, domain: chartDomain, morph: morph, showsLatestMarker: selectedIndex == nil)
                    .equatable()
                ChartSelectionOverlay(point: selectedIndex.map { plotPoints[$0] }, domain: chartDomain)
            }
            .frame(height: 205)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { plotWidth = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isScrubbing) { _, scrubbing, _ in scrubbing = true }
                .onChanged { scrub(to: $0.location.x) })
            .onChange(of: isScrubbing) { _, scrubbing in if !scrubbing { selectedIndex = nil } }
            .task(id: morph?.start) {
                guard let start = morph?.start else { return }
                try? await Task.sleep(for: .seconds(ChartMorph.duration))
                if morph?.start == start { morph = nil }
            }
            .onChange(of: selectedIndex) { oldIndex, newIndex in
                if let newIndex, newIndex != oldIndex { AppHaptics.selection() }
            }
            .accessibilityLabel("Net worth history for \(period.title)")
            ChartDateRow(start: Format.monthYear.format(chartPoints.first?.date ?? endDate), end: Format.shortDate.format(endDate),
                         selected: selectedIndex.map { (Format.shortDate.format(chartPoints[$0].date), plotPoints[$0].position) })
        }
    }

    // MARK: Values

    private var endDate: Date { Snapshot.date(snapshot.asOf) ?? Date() }
    private var chartDomain: ClosedRange<Double> { HistoryProjection.domain(chartPoints) }
    private var displayedBalance: Double { selectedIndex.map { chartPoints[$0].value } ?? snapshot.total(in: currency) }
    private var changeAmount: Double { displayedBalance - (chartPoints.first?.value ?? displayedBalance) }
    private var changePercent: Double {
        guard let start = chartPoints.first?.value, start != 0 else { return 0 }
        return changeAmount / abs(start) * 100
    }
    private var hasComparison: Bool { chartPoints.count > 1 && chartPoints.first?.value != 0 }
    /// Numbers track the finger instantly while scrubbing and roll only when
    /// the selection is released or the range, currency or snapshot changes.
    private var numberAnimation: Animation? { reduceMotion || selectedIndex != nil ? nil : .easeInOut(duration: 0.2) }

    // MARK: Ranges and selection

    private static func availablePeriods(for snapshot: Snapshot) -> [Period] {
        Period.available(history: HistoryProjection.points(snapshot: snapshot, currency: "USD", period: .all))
    }
    private static func defaultPeriod(in available: [Period]) -> Period {
        return available.contains(.ytd) ? .ytd : available.last ?? .all
    }

    private func updatePoints() {
        if !reduceMotion {
            let now = Date()
            if let morph {
                let progress = ChartMorph.progress(elapsed: now.timeIntervalSince(morph.start))
                self.morph = ChartMorphState(points: ChartMorph.points(from: morph.points, to: plotPoints, progress: progress),
                                             domain: ChartMorph.domain(from: morph.domain, to: chartDomain, progress: progress), start: now)
            } else {
                morph = ChartMorphState(points: plotPoints, domain: chartDomain, start: now)
            }
        }
        chartPoints = HistoryProjection.decimated(HistoryProjection.points(snapshot: snapshot, currency: currency, period: period),
                                                  limit: HistoryProjection.pointBudget(width: plotWidth))
        plotPoints = ChartMorph.plotted(chartPoints)
        selectedIndex = nil
    }

    /// Snaps the finger to the nearest drawn point and only writes state when that point changes,
    /// so a moving finger doesn't invalidate the page on every frame.
    private func scrub(to x: CGFloat) {
        guard plotWidth > 0, !plotPoints.isEmpty else { return }
        let index = ChartMorph.nearestIndex(to: min(max(x / plotWidth, 0), 1), in: plotPoints)
        if index != selectedIndex { selectedIndex = index }
    }
}
