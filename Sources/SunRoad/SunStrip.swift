import SwiftUI
import ZendureCore

/// La frise de Soleil : production et consommation sur quatre jours, mesurées
/// avant maintenant, prévues après. La glisser déplace le temps de la scène.
struct SunStrip: View {
    let timeline: SunTimeline
    let nights: [ClosedRange<Date>]
    /// Instant montré par la scène.
    let date: Date
    let onSelect: (Date) -> Void

    private static let labelHeight: CGFloat = 15

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                SunStripCurves(timeline: timeline, nights: nights, labelHeight: Self.labelHeight)
                    .equatable()
                playhead(width: geometry.size.width, height: geometry.size.height - Self.labelHeight)
            }
            .contentShape(Rectangle())
            .focusable()
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onSelect(Self.date(at: drag.location.x, width: geometry.size.width, in: timeline.window))
            })
        }
        .onMoveCommand { direction in
            switch direction {
            case .left: step(-1)
            case .right: step(1)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Moment affiché dans la scène"))
        .accessibilityValue(Text(date, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute()))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
        .help(Text("Glissez pour déplacer le temps ; flèches gauche et droite pour avancer par quart d'heure."))
    }

    private func step(_ count: Double) {
        onSelect(Self.clamp(date.addingTimeInterval(count * SunTimeline.step), to: timeline.window))
    }

    private func playhead(width: CGFloat, height: CGFloat) -> some View {
        let x = Self.x(of: date, width: width, in: timeline.window)
        return ZStack(alignment: .top) {
            Capsule().fill(Color.primary).frame(width: 2, height: height)
            Circle().fill(Color.primary).frame(width: 9, height: 9).offset(y: -3)
        }
        .frame(width: 9)
        .offset(x: x - 4.5)
        .allowsHitTesting(false)
    }

    static func x(of date: Date, width: CGFloat, in window: ClosedRange<Date>) -> CGFloat {
        let length = window.upperBound.timeIntervalSince(window.lowerBound)
        guard length > 0 else { return 0 }
        return width * min(max(date.timeIntervalSince(window.lowerBound) / length, 0), 1)
    }

    /// Instant sous le pointeur, arrondi à cinq minutes.
    static func date(at x: CGFloat, width: CGFloat, in window: ClosedRange<Date>) -> Date {
        guard width > 0 else { return window.lowerBound }
        let length = window.upperBound.timeIntervalSince(window.lowerBound)
        let offset = Double(min(max(x / width, 0), 1)) * length
        return clamp(window.lowerBound.addingTimeInterval((offset / 300).rounded() * 300), to: window)
    }

    /// La borne haute est exclue : rien n'est prévu au-delà du dernier quart d'heure.
    static func clamp(_ date: Date, to window: ClosedRange<Date>) -> Date {
        min(max(date, window.lowerBound), window.upperBound.addingTimeInterval(-300))
    }
}

/// Les courbes seules : `Equatable`, elles ne se redessinent pas quand seule la
/// tête de lecture bouge.
private struct SunStripCurves: View, Equatable {
    let timeline: SunTimeline
    let nights: [ClosedRange<Date>]
    let labelHeight: CGFloat

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.timeline.samples == rhs.timeline.samples && lhs.timeline.window == rhs.timeline.window
            && lhs.timeline.now == rhs.timeline.now && lhs.nights == rhs.nights
    }

    var body: some View {
        Canvas { context, size in
            let window = timeline.window
            let height = size.height - labelHeight
            let peak = timeline.peak * 1.08
            func x(_ date: Date) -> CGFloat { SunStrip.x(of: date, width: size.width, in: window) }
            func y(_ watts: Double) -> CGFloat { height * (1 - max(watts, 0) / peak) }

            for night in nights {
                let x0 = x(night.lowerBound), x1 = x(night.upperBound)
                context.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: height)),
                             with: .color(.black.opacity(context.environment.colorScheme == .dark ? 0.28 : 0.07)))
            }

            for (forecast, run) in runs(\.solar) {
                var line = Path()
                line.addLines(run.map { CGPoint(x: x($0.0), y: y($0.1)) })
                var area = line
                area.addLine(to: CGPoint(x: x(run[run.count - 1].0), y: height))
                area.addLine(to: CGPoint(x: x(run[0].0), y: height))
                area.closeSubpath()
                context.fill(area, with: .color(EnergyPalette.solar.opacity(forecast ? 0.16 : 0.42)))
                context.stroke(line, with: .color(EnergyPalette.solar),
                               style: StrokeStyle(lineWidth: 1.5, dash: forecast ? [3, 3] : []))
            }
            for (forecast, run) in runs(\.home) {
                var line = Path()
                line.addLines(run.map { CGPoint(x: x($0.0), y: y($0.1)) })
                context.stroke(line, with: .color(EnergyPalette.home),
                               style: StrokeStyle(lineWidth: 1.2, dash: forecast ? [3, 3] : []))
            }

            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: height))
            baseline.addLine(to: CGPoint(x: size.width, y: height))
            context.stroke(baseline, with: .color(.primary.opacity(0.2)), lineWidth: 0.5)

            if window.contains(timeline.now) {
                var now = Path()
                now.move(to: CGPoint(x: x(timeline.now), y: 0))
                now.addLine(to: CGPoint(x: x(timeline.now), y: height))
                context.stroke(now, with: .color(.primary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }

            // Un libellé par jour, centré sur la part visible de ce jour.
            let calendar = Calendar.current
            var day = calendar.startOfDay(for: window.lowerBound)
            while day < window.upperBound {
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                let x0 = x(max(day, window.lowerBound)), x1 = x(min(next, window.upperBound))
                if day > window.lowerBound {
                    var tick = Path()
                    tick.move(to: CGPoint(x: x0, y: 0))
                    tick.addLine(to: CGPoint(x: x0, y: size.height))
                    context.stroke(tick, with: .color(.primary.opacity(0.15)), lineWidth: 0.5)
                }
                let label = context.resolve(Text(verbatim: Self.title(day, now: timeline.now))
                    .font(.caption2).foregroundStyle(.secondary))
                if label.measure(in: size).width < x1 - x0 - 4 {
                    context.draw(label, at: CGPoint(x: (x0 + x1) / 2, y: size.height), anchor: .bottom)
                }
                day = next
            }
        }
        .accessibilityHidden(true)
    }

    /// Suites continues d'une série : coupées par les trous et au passage du
    /// mesuré au prévu.
    private func runs(_ value: KeyPath<SunTimeline.Sample, Double?>) -> [(Bool, [(Date, Double)])] {
        var result: [(Bool, [(Date, Double)])] = []
        var open = false
        for sample in timeline.samples {
            guard let watts = sample[keyPath: value] else { open = false; continue }
            if open, let last = result.last, last.0 == sample.isForecast {
                result[result.count - 1].1.append((sample.date, watts))
            } else {
                result.append((sample.isForecast, [(sample.date, watts)]))
                open = true
            }
        }
        return result.filter { $0.1.count > 1 }
    }

    /// « Hier », « Aujourd'hui », « Demain », sinon « jeu. 17 ».
    private static func title(_ day: Date, now: Date) -> String {
        let calendar = Calendar.current
        let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day
        switch distance {
        case -1: return String(localized: "Hier")
        case 0: return String(localized: "Aujourd'hui")
        case 1: return String(localized: "Demain")
        default: return day.formatted(.dateTime.weekday(.abbreviated).day())
        }
    }
}
