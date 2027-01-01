import SnapAILogic
import SwiftUI
import UniformTypeIdentifiers

struct ActivityView: View {
    @ObservedObject var journal: RequestJournal
    @State private var scope: RequestJournal.Status?
    @State private var notice = ""
    @State private var clearing = false
    private var rows: [RequestJournal.Entry] { journal.entries.filter { scope == nil || $0.status == scope } }
    private func title(_ status: RequestJournal.Status) -> String {
        switch status { case .succeeded: return "成功"; case .cancelled: return "取消"; case .failed: return "失败" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("请求状态", selection: $scope) {
                    Text("全部").tag(nil as RequestJournal.Status?)
                    ForEach(RequestJournal.Status.allCases, id: \.self) { Text(title($0)).tag(Optional($0)) }
                }.labelsHidden().accessibilityLabel("请求状态").pickerStyle(.segmented).frame(width: 260)
                Spacer()
                Button("导出匿名 JSON…", action: export).disabled(rows.isEmpty)
                Button("清空全部") { clearing = true }.disabled(journal.entries.isEmpty)
            }
            Text("仅在内存保留最近 200 次主面板与自动化请求。导出当前筛选，模型用编号代替，不包含正文或端点。")
                .font(.callout).foregroundStyle(.secondary)
            if !notice.isEmpty { Text(notice).font(.callout) }
            if rows.isEmpty {
                ContentUnavailableView("暂无匹配的请求", systemImage: "waveform.path.ecg")
            } else {
                Text("\(rows.count) 次请求，平均用时 \(rows.map(\.elapsedMS).reduce(0,+) / max(1, rows.count)) ms").font(.headline)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rows) { entry in
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.id.uuidString).textSelection(.enabled)
                                    if let selected = entry.selectedRoute { Text("首选：" + selected) }
                                    if let summary = entry.routeSummary { Text(summary) }
                                    if let first = entry.firstTokenMS { Text("首字用时 \(first) ms") }
                                    ForEach(entry.routes.indices, id: \.self) { i in
                                        let hop = entry.routes[i]
                                        Text("\(i+1). \(hop.provider ?? (hop.local ? "本机" : "远程")) / \(hop.model)  \(hop.state)  \(hop.durationMS.map { "\($0) ms" } ?? "")  \(hop.fallback ?? "")")
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).font(.callout).padding(8)
                            } label: {
                                HStack {
                                    Text(title(entry.status)).foregroundStyle(entry.status == .failed ? Color.orange : .primary)
                                    if entry.retry { Text("重试").foregroundStyle(.secondary) }
                                    Text(entry.routes.last?.model ?? "无可用路由").lineLimit(1)
                                    Spacer()
                                    Text("\(entry.elapsedMS) ms").monospacedDigit()
                                    Text(entry.start, style: .time).foregroundStyle(.secondary)
                                }
                            }.padding(14).snapAIGlassCard()
                        }
                    }
                }
            }
        }.padding(24)
        .snapAIConfirmDestructive(isPresented: $clearing, title: "清空请求记录", message: "不影响会话和历史记录。") {
            journal.clear(); notice = ""
        }
    }
    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SnapAI-Requests.json"
        let snapshot = rows
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try RequestJournal.export(snapshot).write(to: url, options: .atomic); notice = "已导出 \(snapshot.count) 条记录" }
        catch { notice = "写入失败，请选择可写的位置。" }
    }
}
