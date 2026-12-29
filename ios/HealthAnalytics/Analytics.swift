import Foundation

struct BPReading: Identifiable, Equatable {
    let id: String
    let date: Date
    let systolic: Double
    let diastolic: Double
    let source: String
    var pulsePressure: Double { systolic - diastolic }
}

struct TimedValue: Equatable {
    let date: Date
    let value: Double
}

struct SleepInterval: Equatable {
    let start: Date
    let end: Date
}

struct HealthSnapshot {
    var bloodPressure: [BPReading] = []
    var weights: [TimedValue] = [] // pounds
    var heartRates: [TimedValue] = [] // bpm
    var restingHeartRates: [TimedValue] = []
    var steps: [TimedValue] = [] // HealthKit daily cumulative values
    var sleep: [SleepInterval] = [] // actual asleep intervals, not in-bed time
    var errors: [String] = []
}

enum PressureMetric: String, CaseIterable, Identifiable {
    case systolic = "收缩压", diastolic = "舒张压", pulse = "脉压差"
    var id: String { rawValue }
    func value(_ bp: BPReading) -> Double {
        switch self {
        case .systolic: return bp.systolic
        case .diastolic: return bp.diastolic
        case .pulse: return bp.pulsePressure
        }
    }
}

struct DailyBP: Identifiable {
    var id: Date { day }
    let day: Date
    let systolic: Double
    let diastolic: Double
    let pulse: Double
    let count: Int
}

struct AssociationPoint: Identifiable {
    var id: Date { day }
    let day: Date
    let x: Double
    let y: Double
}

struct Association: Identifiable {
    var id: String { title }
    let title: String
    let xLabel: String
    let metric: PressureMetric
    let points: [AssociationPoint]
    var r: Double? { Analytics.pearson(points) }
}

struct TimeComparison {
    let days: Int
    let morning: Double?
    let evening: Double?
    var delta: Double? {
        guard let a = morning, let b = evening else { return nil }
        return a - b
    }
}

enum Analytics {
    static func mean(_ xs: [Double]) -> Double? {
        let finite = xs.filter { $0.isFinite }
        guard !finite.isEmpty else { return nil }
        return finite.reduce(0, +) / Double(finite.count)
    }

    static func pearson(_ pairs: [AssociationPoint], minimum: Int = 10) -> Double? {
        let p = pairs.filter { $0.x.isFinite && $0.y.isFinite }
        guard p.count >= minimum, let mx = mean(p.map(\.x)), let my = mean(p.map(\.y)) else { return nil }
        let xx = p.reduce(0.0) { $0 + pow($1.x - mx, 2) }
        let yy = p.reduce(0.0) { $0 + pow($1.y - my, 2) }
        guard xx > 0, yy > 0 else { return nil }
        let xy = p.reduce(0.0) { $0 + ($1.x - mx) * ($1.y - my) }
        return max(-1, min(1, xy / sqrt(xx * yy)))
    }

    static func dayGroups(_ readings: [BPReading], calendar: Calendar) -> [Date: [BPReading]] {
        Dictionary(grouping: readings.filter {
            $0.systolic.isFinite && $0.diastolic.isFinite && $0.systolic > $0.diastolic && $0.diastolic > 0
        }) { calendar.startOfDay(for: $0.date) }
    }

    static func isMorning(_ date: Date, calendar: Calendar) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 4 && hour < 12
    }
    static func isEvening(_ date: Date, calendar: Calendar) -> Bool {
        calendar.component(.hour, from: date) >= 18
    }

    static func dailyBP(_ readings: [BPReading], calendar: Calendar) -> [DailyBP] {
        dayGroups(readings, calendar: calendar).compactMap { day, xs in
            guard let sys = mean(xs.map(\.systolic)), let dia = mean(xs.map(\.diastolic)) else { return nil }
            return DailyBP(day: day, systolic: sys, diastolic: dia, pulse: sys - dia, count: xs.count)
        }.sorted { $0.day < $1.day }
    }

    // All time comparisons use equal weights per paired day, not per reading.
    static func timeComparison(_ readings: [BPReading], metric: PressureMetric, calendar: Calendar) -> TimeComparison {
        let pairs = dayGroups(readings, calendar: calendar).values.compactMap { xs -> (Double, Double)? in
            guard let m = mean(xs.filter { isMorning($0.date, calendar: calendar) }.map(metric.value)),
                  let e = mean(xs.filter { isEvening($0.date, calendar: calendar) }.map(metric.value)) else { return nil }
            return (m,e)
        }
        return TimeComparison(days: pairs.count, morning: mean(pairs.map { $0.0 }), evening: mean(pairs.map { $0.1 }))
    }

    // Overlapping stages or data sources must not count the same sleep minutes twice.
    static func sleepHours(_ intervals: [SleepInterval], from start: Date, to end: Date) -> Double? {
        guard end > start else { return nil }
        let clipped = intervals.compactMap { s -> SleepInterval? in
            let a = max(start, s.start), b = min(end, s.end)
            return b > a ? SleepInterval(start: a, end: b) : nil
        }.sorted { $0.start < $1.start }
        guard let first = clipped.first else { return nil }
        var a = first.start, b = first.end, seconds = 0.0
        for s in clipped.dropFirst() {
            if s.start <= b { b = max(b, s.end) }
            else { seconds += b.timeIntervalSince(a); a = s.start; b = s.end }
        }
        seconds += b.timeIntervalSince(a)
        return seconds / 3600
    }

    static func associations(_ data: HealthSnapshot, metric: PressureMetric, calendar: Calendar) -> [Association] {
        var sleep: [AssociationPoint] = [], steps: [AssociationPoint] = [], weight: [AssociationPoint] = [], resting: [AssociationPoint] = []
        let weights = Dictionary(grouping: data.weights) { calendar.startOfDay(for: $0.date) }
        let rest = Dictionary(grouping: data.restingHeartRates) { calendar.startOfDay(for: $0.date) }
        let stepDays = Dictionary(grouping: data.steps) { calendar.startOfDay(for: $0.date) }
        for (day, xs) in dayGroups(data.bloodPressure, calendar: calendar) {
            let morning = xs.filter { isMorning($0.date, calendar: calendar) }
            guard let y = mean(morning.map(metric.value)),
                  let first = morning.map(\.date).min(),
                  let prior = calendar.date(byAdding: .day, value: -1, to: day) else { continue }
            if let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: prior),
               let x = sleepHours(data.sleep, from: start, to: first) {
                sleep.append(.init(day: day, x: x, y: y))
            }
            if let x = mean((stepDays[prior] ?? []).map(\.value)) {
                steps.append(.init(day: day, x: x, y: y))
            }
            if let x = mean((weights[day] ?? []).map(\.value)) {
                weight.append(.init(day: day, x: x, y: y))
            }
            if let x = mean((rest[day] ?? []).map(\.value)) {
                resting.append(.init(day: day, x: x, y: y))
            }
        }
        func item(_ title: String, _ label: String, _ pts: [AssociationPoint]) -> Association {
            .init(title: title, xLabel: label, metric: metric, points: pts.sorted { $0.day < $1.day })
        }
        return [
            item("前夜睡眠 × 晨间血压", "记录睡眠（小时）", sleep),
            item("前一日步数 × 晨间血压", "步数", steps),
            item("同日体重 × 晨间血压", "体重（lb）", weight),
            item("同日静息心率 × 晨间血压", "静息心率（bpm）", resting)
        ]
    }
}
