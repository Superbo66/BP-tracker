import Foundation
import HealthKit

final class HealthReader {
    let store = HKHealthStore()
    private let systolic = HKQuantityType.quantityType(forIdentifier: .bloodPressureSystolic)!
    private let diastolic = HKQuantityType.quantityType(forIdentifier: .bloodPressureDiastolic)!
    private let bpType = HKCorrelationType.correlationType(forIdentifier: .bloodPressure)!
    private let weight = HKQuantityType.quantityType(forIdentifier: .bodyMass)!
    private let heart = HKQuantityType.quantityType(forIdentifier: .heartRate)!
    private let resting = HKQuantityType.quantityType(forIdentifier: .restingHeartRate)!
    private let steps = HKQuantityType.quantityType(forIdentifier: .stepCount)!
    private let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis)!

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAccess() async throws {
        // Request the pressure constituents, not the correlation type.
        let types: Set<HKObjectType> = [systolic, diastolic, weight, heart, resting, steps, sleep]
        try await store.requestAuthorization(toShare: [], read: types)
    }

    private func samples(_ type: HKSampleType, start: Date, end: Date) async throws -> [HKSample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, results, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: results ?? []) }
            }
            store.execute(query)
        }
    }

    private func pressures(start: Date, end: Date) async throws -> [BPReading] {
        let raw: [HKCorrelation] = try await withCheckedThrowingContinuation { continuation in
            let query = HKCorrelationQuery(type: bpType, predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate), samplePredicates: nil) { _, results, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: results ?? []) }
            }
            store.execute(query)
        }
        // Never pair independent systolic and diastolic samples by approximation.
        var seen = Set<String>()
        return raw.sorted { $0.startDate < $1.startDate }.compactMap { s in
            let sys = s.objects(for: systolic).compactMap { $0 as? HKQuantitySample }
            let dia = s.objects(for: diastolic).compactMap { $0 as? HKQuantitySample }
            guard sys.count == 1, dia.count == 1 else { return nil }
            let a = sys[0].quantity.doubleValue(for: .millimeterOfMercury())
            let b = dia[0].quantity.doubleValue(for: .millimeterOfMercury())
            guard a.isFinite, b.isFinite, a > b, b > 0, seen.insert(s.uuid.uuidString).inserted else { return nil }
            return BPReading(id: s.uuid.uuidString, date: s.startDate, systolic: a, diastolic: b, source: s.sourceRevision.source.name)
        }
    }

    private func quantities(_ type: HKQuantityType, unit: HKUnit, start: Date, end: Date) async throws -> [TimedValue] {
        let raw = try await samples(type, start: start, end: end)
        return raw.compactMap { s in
            guard let q = s as? HKQuantitySample else { return nil }
            let v = q.quantity.doubleValue(for: unit)
            guard v.isFinite, v > 0 else { return nil }
            return .init(date: q.startDate, value: v)
        }
    }

    private func sleepIntervals(start: Date, end: Date) async throws -> [SleepInterval] {
        let raw = try await samples(sleep, start: start, end: end)
        let asleep = Set([HKCategoryValueSleepAnalysis.asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM].map(\.rawValue))
        return raw.compactMap { s in
            guard let cat = s as? HKCategorySample, asleep.contains(cat.value), cat.endDate > cat.startDate else { return nil }
            return .init(start: cat.startDate, end: cat.endDate)
        }
    }

    private func dailySteps(start: Date, end: Date, calendar: Calendar) async throws -> [TimedValue] {
        // Ask HealthKit for daily totals, rather than summing overlapping Phone/Watch raw samples.
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
            let query = HKStatisticsCollectionQuery(quantityType: steps, quantitySamplePredicate: predicate, options: .cumulativeSum, anchorDate: calendar.startOfDay(for: start), intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, results, error in
                if let error { continuation.resume(throwing: error); return }
                var values: [TimedValue] = []
                results?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    if let sum = statistics.sumQuantity()?.doubleValue(for: .count()), sum.isFinite {
                        values.append(.init(date: statistics.startDate, value: sum))
                    }
                }
                continuation.resume(returning: values)
            }
            store.execute(query)
        }
    }

    func fetch(days: Int, calendar: Calendar = .current) async -> HealthSnapshot {
        let end = Date()
        let today = calendar.startOfDay(for: end)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today)!
        let prior = calendar.date(byAdding: .day, value: -1, to: start)!
        var result = HealthSnapshot()
        do { result.bloodPressure = try await pressures(start: start, end: end) } catch { result.errors.append("血压") }
        do { result.weights = try await quantities(weight, unit: .pound(), start: start, end: end) } catch { result.errors.append("体重") }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        do { result.heartRates = try await quantities(heart, unit: bpm, start: start, end: end) } catch { result.errors.append("心率") }
        do { result.restingHeartRates = try await quantities(resting, unit: bpm, start: start, end: end) } catch { result.errors.append("静息心率") }
        do { result.steps = try await dailySteps(start: prior, end: end, calendar: calendar) } catch { result.errors.append("步数") }
        do { result.sleep = try await sleepIntervals(start: prior, end: end) } catch { result.errors.append("睡眠") }
        return result
    }
}
