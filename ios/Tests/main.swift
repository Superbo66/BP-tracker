import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
func date(_ day: Int, _ hour: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
}
func bp(_ day: Int, _ hour: Int, _ sys: Double, _ dia: Double) -> BPReading {
    .init(id: "\(day)-\(hour)-\(sys)", date: date(day,hour), systolic: sys, diastolic: dia, source: "Synthetic")
}
func close(_ value: Double?, _ expected: Double, _ message: String) {
    precondition(value.map { abs($0 - expected) < 0.00001 } == true, message)
}
let readings = [bp(1,7,130,90), bp(1,8,140,90), bp(1,20,120,80), bp(2,7,150,95), bp(2,22,125,85), bp(3,7,200,100)]
let daily = Analytics.dailyBP(readings, calendar: calendar)
precondition(daily.count == 3)
close(daily[0].pulse, 130.0/3, "Paired pressure mean")
let comparison = Analytics.timeComparison(readings, metric: .systolic, calendar: calendar)
precondition(comparison.days == 2)
close(comparison.morning, 142.5, "Morning day weights")
close(comparison.evening, 122.5, "Evening day weights")
close(comparison.delta, 20, "Paired delta")
let sleep = [SleepInterval(start: date(1,22), end: date(2,2)), SleepInterval(start: date(2,0), end: date(2,6)), SleepInterval(start: date(2,6), end: date(2,9))]
close(Analytics.sleepHours(sleep, from: date(1,18), to: date(2,7)), 9, "Sleep merge and cutoff")
precondition(Analytics.sleepHours([], from: date(1,18), to: date(2,7)) == nil)
var s = HealthSnapshot()
s.bloodPressure = readings
s.sleep = sleep
s.steps = [.init(date: date(1,0), value: 1000)]
let a = Analytics.associations(s, metric: .diastolic, calendar: calendar)
precondition(a[0].points.count == 1 && a[1].points.count == 1)
close(a[0].points[0].x, 9, "No future sleep")
close(a[1].points[0].x, 1000, "Previous day steps")
precondition(a[2].points.isEmpty && a[3].points.isEmpty)
precondition(a[0].r == nil)
let pairs = (1...10).map { AssociationPoint(day: date($0,0), x: Double($0), y: Double($0) * 3) }
close(Analytics.pearson(pairs), 1, "Perfect correlation")
precondition(Analytics.pearson(Array(pairs.prefix(9))) == nil)
precondition(Analytics.pearson(pairs.map { .init(day: $0.day, x: 4, y: $0.y) }) == nil)
let archive = try LegacyArchive.decode(Data("""
[{"id":1,"type":"morning","date":"2026-12-01","time":"07:00","sys":135,"dia":88,"measureContext":"rest","medTiming":"before"},
{"id":2,"type":"night","date":"2026-12-01","time":"20:00","sys":120,"dia":80,"measureContext":"rest","medTiming":"after"},
{"id":3,"type":"morning","date":"2026-12-01","time":"08:00","sys":180,"dia":95,"measureContext":"post-exercise","medTiming":"after"}]
""".utf8), filename: "synthetic.json")
let med = archive.pairedRestingMedication(metric: .diastolic)
precondition(med.days == 1)
close(med.morning, 88, "Before")
close(med.evening, 80, "After")
print("PASS: 19 synthetic analytics assertions")
