import SwiftUI
import Charts
import UniformTypeIdentifiers

@MainActor
final class DashboardModel: ObservableObject {
    private let reader = HealthReader()
    @Published var snapshot = HealthSnapshot()
    @Published var archive: LegacyArchive?
    @Published var days = 30
    @Published var loading = false
    @Published var requestedAccess = false
    @Published var errorMessage: String?
    @Published var lastRefresh: Date?
    var isAvailable: Bool { reader.available }

    func connect() async {
        guard !loading, isAvailable else { return }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            try await reader.requestAccess()
            requestedAccess = true
            snapshot = await reader.fetch(days: days)
            lastRefresh = Date()
        } catch { errorMessage = "无法完成授权请求。请在 iPhone 的健康权限设置中检查后重试。" }
    }

    func refresh() async {
        guard !loading, isAvailable, requestedAccess else { return }
        loading = true
        errorMessage = nil
        snapshot = await reader.fetch(days: days)
        lastRefresh = Date()
        loading = false
    }

    func importArchive(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 25_000_000 {
                throw CocoaError(.fileReadTooLarge)
            }
            let data = try Data(contentsOf: url)
            archive = try LegacyArchive.decode(data, filename: url.lastPathComponent)
            errorMessage = nil
        } catch { errorMessage = "无法读取 BP Tracker 备份，请选择旧 App 导出的 JSON 文件。原备份未修改。" }
    }
}

@main
struct HealthAnalyticsApp: App {
    var body: some Scene {
        WindowGroup { DashboardView() }
    }
}

struct DashboardView: View {
    @StateObject private var model = DashboardModel()
    @State private var metric: PressureMetric = .diastolic
    @State private var importing = false
    @Environment(\.colorScheme) private var colorScheme
    private let blue = Color(red: 0.21, green: 0.36, blue: 0.49)
    private let teal = Color(red: 0.13, green: 0.49, blue: 0.43)
    private var calendar: Calendar { .current }
    private var daily: [DailyBP] { Analytics.dailyBP(model.snapshot.bloodPressure, calendar: calendar) }
    private var comparison: TimeComparison { Analytics.timeComparison(model.snapshot.bloodPressure, metric: metric, calendar: calendar) }
    private var associations: [Association] { Analytics.associations(model.snapshot, metric: metric, calendar: calendar) }
    private func number(_ v: Double?, decimals: Int = 1) -> String {
        guard let v, v.isFinite else { return "—" }
        return v.formatted(.number.precision(.fractionLength(decimals)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sourceCard
                    Picker("分析时间", selection: $model.days) {
                        Text("7 天").tag(7); Text("30 天").tag(30); Text("90 天").tag(90)
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.loading)
                    .onChange(of: model.days) { _, _ in Task { await model.refresh() } }
                    pressureCard
                    Picker("分析指标", selection: $metric) {
                        ForEach(PressureMetric.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    comparisonCard
                    VStack(alignment: .leading, spacing: 5) {
                        Text("关联分析").font(.title2.bold())
                        Text("仅比较有双方数据的日期，每天等权。图表不代表因果关系。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(associations) { association in
                        associationCard(association)
                    }
                    historyCard
                    Text("所有分析在设备上进行。不上传数据，不改变用药，不替代医生评估。HealthKit 没有返回数据时，可能是记录缺失或未授权。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(18)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("个人健康分析")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await model.refresh() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { model.importArchive(url) }
            }
        }
        .tint(blue)
    }

    private var sourceCard: some View {
        panel {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 34)).foregroundStyle(teal)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Apple Health").font(.headline)
                    if let last = model.lastRefresh {
                        Text("最近读取：\(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("授权后读取血压、体重、心率、睡眠及步数").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if model.loading { ProgressView() }
            }
            if !model.isAvailable {
                Text("当前设备不支持 HealthKit。请在 iPhone 上运行。").font(.footnote)
            } else {
                Button {
                    Task { if model.requestedAccess { await model.refresh() } else { await model.connect() } }
                } label: {
                    Label(model.requestedAccess ? "刷新健康数据" : "连接 Apple Health（只读）", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(model.loading)
            }
            if let error = model.errorMessage { Text(error).font(.footnote).foregroundStyle(.orange) }
            if !model.snapshot.errors.isEmpty {
                Text("部分数据读取失败：\(model.snapshot.errors.joined(separator: "、"))").font(.footnote).foregroundStyle(.orange)
            }
            if model.requestedAccess && model.snapshot.bloodPressure.isEmpty {
                Text("没有可读取的完整血压记录。请检查健康 App 中有无数据，以及收缩压和舒张压权限。").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var pressureCard: some View {
        panel {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("血压概览").font(.headline)
                    Text("按日平均 · mmHg").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(daily.count) 天 / \(model.snapshot.bloodPressure.count) 次").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number(Analytics.mean(daily.map(\.systolic)), decimals: 0)) / \(number(Analytics.mean(daily.map(\.diastolic)), decimals: 0))")
                    .font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("mmHg").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                metricCell("脉压差", number(Analytics.mean(daily.map(\.pulse))), "mmHg")
                Divider().frame(height: 44)
                metricCell("体重", number(model.snapshot.weights.max(by: {$0.date < $1.date})?.value), "lb · 最近")
                Divider().frame(height: 44)
                metricCell("心率", number(model.snapshot.heartRates.max(by: {$0.date < $1.date})?.value, decimals: 0), "bpm · 最近")
            }
            if daily.isEmpty {
                Text("尚无血压数据").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart(daily) { d in
                    LineMark(x: .value("日期", d.day), y: .value("血压", d.systolic), series: .value("指标", "收缩压"))
                        .foregroundStyle(by: .value("指标", "收缩压"))
                    PointMark(x: .value("日期", d.day), y: .value("血压", d.systolic))
                        .foregroundStyle(by: .value("指标", "收缩压"))
                    LineMark(x: .value("日期", d.day), y: .value("血压", d.diastolic), series: .value("指标", "舒张压"))
                        .foregroundStyle(by: .value("指标", "舒张压"))
                    PointMark(x: .value("日期", d.day), y: .value("血压", d.diastolic))
                        .foregroundStyle(by: .value("指标", "舒张压"))
                }
                .chartForegroundStyleScale(["收缩压": blue, "舒张压": teal])
                .chartYScale(domain: min(40, (daily.map(\.diastolic).min() ?? 40) - 5)...max(180, (daily.map(\.systolic).max() ?? 180) + 5))
                .frame(height: 190)
            }
        }
    }

    private var comparisonCard: some View {
        panel {
            Text("晨间与晚间 · \(metric.rawValue)").font(.headline)
            Text("仅使用同日早晚都有测量的日期").font(.caption).foregroundStyle(.secondary)
            HStack {
                metricCell("晨间 04–12 时", number(comparison.morning), "mmHg")
                Divider().frame(height: 48)
                metricCell("晚间 18–24 时", number(comparison.evening), "mmHg")
            }
            Text("晨间－晚间：\(number(comparison.delta)) mmHg · \(comparison.days) 个配对日")
                .font(.footnote).foregroundStyle(.secondary)
            Text("按测量时间分组，不代表静息或用药前后。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func associationCard(_ a: Association) -> some View {
        panel {
            HStack {
                Text(a.title).font(.headline)
                Spacer()
                Text("\(a.points.count) 天").font(.caption).foregroundStyle(.secondary)
            }
            if let r = a.r {
                Text("相关系数 r = \(number(r, decimals: 2))")
                    .font(.title3.bold()).monospacedDigit()
                Text("描述性线性相关；不能用于判断原因或调整用药。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("数据不足或数值无变化，暂不计算相关系数。至少需 10 个配对日。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !a.points.isEmpty {
                Chart(a.points) { p in
                    PointMark(x: .value(a.xLabel, p.x), y: .value(a.metric.rawValue, p.y))
                        .foregroundStyle(teal.opacity(0.8))
                        .symbolSize(35)
                }
                .chartXAxisLabel(a.xLabel)
                .chartYAxisLabel("\(a.metric.rawValue) (mmHg)")
                .chartXScale(domain: .automatic(includesZero: false))
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 160)
            }
        }
    }

    private var historyCard: some View {
        panel {
            Text("旧版记录 · 单独分析").font(.headline)
            Text("可读取 BP Tracker JSON 备份，不写入或重复统计到 Apple Health。此预览仅保留本次会话中的导入数据，原文件不修改。")
                .font(.footnote).foregroundStyle(.secondary)
            Button { importing = true } label: {
                Label("选择 JSON 备份", systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
            if let archive = model.archive {
                Text("\(archive.records.count) 条历史记录 · \(archive.filename)")
                    .font(.caption).foregroundStyle(.secondary)
                let c = archive.pairedRestingMedication(metric: metric)
                HStack {
                    metricCell("服药前静息", number(c.morning), "mmHg")
                    Divider().frame(height: 48)
                    metricCell("服药后静息", number(c.evening), "mmHg")
                }
                Text("同日配对 · \(c.days) 天；原记录须明确标记静息及服药先后。早晚、运动及其他因素仍可能影响结果。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("移除此会话的历史数据", role: .destructive) { model.archive = nil }.font(.caption)
            }
        }
    }

    private func metricCell(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }
}
