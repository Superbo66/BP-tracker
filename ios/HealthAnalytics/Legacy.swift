import Foundation

// An optional read-only BP Tracker backup. Never merged into HealthKit samples.
struct LegacyRecord: Decodable {
    let id: Double?
    let type: String
    let date: String
    let time: String
    let weight: Double?
    let sys: Double?
    let dia: Double?
    let hr: Double?
    let medTaken: String?
    let measureContext: String?
    let medTiming: String?
    let note: String?
}

struct LegacyArchive {
    let records: [LegacyRecord]
    let filename: String
    let snapshotDate: Date

    static func decode(_ data: Data, filename: String) throws -> LegacyArchive {
        guard data.count <= 25_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let entries = try JSONDecoder().decode([LegacyRecord].self, from: data)
        let valid = entries.filter { e in
            ["morning", "night", "medicine"].contains(e.type)
                && e.date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
                && e.time.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil
        }
        guard valid.count == entries.count else { throw CocoaError(.fileReadCorruptFile) }
        return .init(records: valid, filename: filename, snapshotDate: Date())
    }

    func pairedRestingMedication(metric: PressureMetric) -> TimeComparison {
        // Exact duplicates in one archive are collapsed by ID; distinct readings remain.
        var seen = Set<Double>()
        let group = Dictionary(grouping: records.filter { r in
            guard r.type != "medicine", r.measureContext == "rest",
                  let sys = r.sys, let dia = r.dia, sys.isFinite, dia.isFinite, sys > dia, dia > 0 else { return false }
            guard let id = r.id else { return true }
            return seen.insert(id).inserted
        }, by: \.date)
        func value(_ r: LegacyRecord) -> Double? {
            guard let sys = r.sys, let dia = r.dia else { return nil }
            switch metric {
            case .systolic: return sys
            case .diastolic: return dia
            case .pulse: return sys - dia
            }
        }
        let pairs = group.values.compactMap { xs -> (Double, Double)? in
            guard let before = Analytics.mean(xs.filter { $0.medTiming == "before" }.compactMap(value)),
                  let after = Analytics.mean(xs.filter { $0.medTiming == "after" }.compactMap(value)) else { return nil }
            return (before, after)
        }
        return .init(days: pairs.count, morning: Analytics.mean(pairs.map { $0.0 }), evening: Analytics.mean(pairs.map { $0.1 }))
    }
}
