import SwiftUI
import SnapAILogic

extension EncryptedSync.Scope {
    var title: String {
        switch self {
        case .actions: return "动作、快捷键、收藏和任务流"
        case .contexts: return "上下文包与全局提示词"
        case .routing: return "自动路由策略与回退偏好"
        }
    }
}

@MainActor
final class SyncSession: ObservableObject {
    typealias Scope = EncryptedSync.Scope
    typealias Snapshot = EncryptedSync.Snapshot
    @Published var scopes: Set<Scope> = [] {
        didSet {
            if scopes.isEmpty { automatic = false; timer?.cancel() }
            for scope in oldValue.subtracting(scopes) {
                conflicts[scope] = nil
                conflictLocal[scope] = nil
                baseline[scope] = nil
            }
        }
    }
    @Published var folder: URL? { didSet { key = nil; scopes = [] } }
    @Published var key: Data? { didSet { reset() } }
    @Published var conflicts: [Scope: [Snapshot]] = [:]
    @Published var notice = ""
    @Published var busy = false
    @Published var automatic = false
    private var baseline: [Scope: Snapshot] = [:]
    private var conflictLocal: [Scope: Data] = [:]
    private var timer: Task<Void, Never>?
    private func reset() {
        automatic = false
        timer?.cancel()
        conflicts = [:]
        conflictLocal = [:]
        baseline = [:]
        notice = ""
    }
    var ready: Bool { !scopes.isEmpty && folder != nil && key != nil && !busy }

    func schedule(settings: AppSettings, commit: @escaping () -> Void) {
        timer?.cancel()
        guard automatic else { return }
        timer = Task { [weak self, weak settings] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let settings, let self, self.automatic else { return }
                guard !settings.iCloudSyncEnabled else { self.automatic = false; return }
                self.sync(settings, commit: commit)
            }
        }
    }

    func sync(_ settings: AppSettings, choice: (Scope, Snapshot?)? = nil, commit: @escaping () -> Void) {
        guard ready, let folder, let key, !settings.iCloudSyncEnabled else { return }
        busy = true
        notice = "正在检查同步目录…"
        Task {
            defer { busy = false }
            do {
                let tracked = Set(baseline.values.map { $0.id })
                let all = try await Task.detached { try EncryptedSync.read(folder, key: key, tracking: tracked) }.value
                for scope in Scope.allCases where scopes.contains(scope) {
                    guard !settings.iCloudSyncEnabled else { throw ConversationFailure("请先关闭旧版同步。") }
                    if let choice, choice.0 != scope { continue }
                    let heads = all.filter { $0.scope == scope }
                    let local = try EncryptedSync.capture(scope, settings: settings)
                    var decision = EncryptedSync.decide(local: local, heads: heads, baseline: baseline[scope]?.id,
                                                        previous: baseline[scope]?.content)
                    var chosen = heads.first
                    if let choice, scope == choice.0 {
                        guard heads.map(\.id) == conflicts[scope]?.map(\.id), local == conflictLocal[scope],
                              choice.1 == nil || heads.contains(where: { $0.id == choice.1?.id }) else {
                            conflicts[scope] = heads
                            conflictLocal[scope] = local
                            notice = "本机或云盘已变化，请重新选择。"
                            return
                        }
                        chosen = heads.first { $0.id == choice.1?.id }
                        decision = chosen == nil ? .push : .pull
                    }
                    switch decision {
                    case .conflict:
                        conflicts[scope] = heads
                        conflictLocal[scope] = local
                        continue
                    case .equal: baseline[scope] = chosen
                    case .pull:
                        guard let chosen else { throw ConversationFailure("未找到所选版本。") }
                        try EncryptedSync.apply(chosen.content, scope: scope, settings: settings)
                        guard settings.save() else {
                            try EncryptedSync.apply(local, scope: scope, settings: settings)
                            throw ConversationFailure("本机保存失败。")
                        }
                        commit()
                        if heads.count == 1 { baseline[scope] = chosen; break }
                        fallthrough
                    case .push:
                        let snapshot = try EncryptedSync.capture(scope, settings: settings)
                        baseline[scope] = try await Task.detached {
                            try EncryptedSync.publish(snapshot, scope: scope, folder: folder, key: key, replacing: heads)
                        }.value
                    }
                    conflicts[scope] = nil
                    conflictLocal[scope] = nil
                }
                notice = conflicts.keys.contains(where: scopes.contains) ? "有不同版本，等待选择。" : "已与目录同步 · " + Date().formatted(date: .omitted, time: .standard)
            } catch let error as ConversationFailure {
                notice = error.localizedDescription
            } catch {
                notice = "同步未完成。请检查配对密钥、目录读写权限和云盘文件下载状态。"
            }
        }
    }
}

struct EncryptedSyncView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var session: SyncSession
    let commit: () -> Void
    @State private var resolution: Resolution?
    private struct Resolution: Identifiable {
        let id = UUID()
        let scope: EncryptedSync.Scope
        let cloud: EncryptedSync.Snapshot?
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("通过云盘同步").font(.headline)
            Text("在 iCloud Drive 或其他云盘中选择独立文件夹。首次使用在本机生成密钥文件，单独安全传给另一台 Mac。每次启动需重新选择文件和范围。")
            if settings.iCloudSyncEnabled {
                Text("请先在通用与隐私中关闭旧版 iCloud 配置同步。旧版云端副本不会自动删除。")
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("选择云盘目录…") { select(folder: true) }
                Text(session.folder?.lastPathComponent ?? "未连接").lineLimit(1).help(session.folder?.path ?? "")
                Spacer()
                Button("新建密钥…", action: generate).disabled(session.folder == nil)
                Button("选择密钥…") { select(folder: false) }.disabled(session.folder == nil)
                Text(session.key == nil ? "未配对" : "密钥已载入")
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(EncryptedSync.Scope.allCases, id: \.self) { scope in
                    Toggle(scope.title, isOn: Binding(get: { session.scopes.contains(scope) }, set: { flag in
                        if flag { session.scopes.insert(scope) } else { session.scopes.remove(scope) }
                    }))
                    if let heads = session.conflicts[scope], session.scopes.contains(scope) {
                        Text("存在不同版本。选择后将以该版本为准，替换本机和同步目录中这一组配置。")
                            .font(.callout).foregroundStyle(.orange)
                        Button("保留本机版本") { resolution = Resolution(scope: scope, cloud: nil) }
                        ForEach(heads) { item in
                            Button("采用云盘版本 · \(item.date.formatted()) · \(item.id.uuidString.prefix(6))") {
                                resolution = Resolution(scope: scope, cloud: item)
                            }
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14).snapAIGlassCard()
            Text("不含服务商密钥、扩展授权、会话、统计或本机路由限制。云盘保留加密历史快照，上传进度由云盘客户端管理。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Toggle("本次启动每分钟同步", isOn: $session.automatic)
                    .disabled(!session.ready && !session.automatic)
                    .onChange(of: session.automatic) { session.schedule(settings: settings, commit: commit) }
                Spacer()
                Button("断开") { session.folder = nil }.disabled(session.folder == nil)
                Button("立即同步") { session.sync(settings, commit: commit) }
                    .buttonStyle(SnapAIPrimaryButtonStyle(compact: true)).disabled(!session.ready)
            }
            Text(session.notice).font(.callout)
        }.disabled(session.busy || settings.iCloudSyncEnabled)
        .alert("确认替换同步配置？", isPresented: Binding(get: { resolution != nil }, set: { if !$0 { resolution = nil } }), presenting: resolution) { item in
            Button("取消", role: .cancel) {}
            Button(item.cloud == nil ? "保留本机版本" : "采用云盘版本", role: .destructive) {
                session.sync(settings, choice: (item.scope, item.cloud), commit: commit)
            }
        } message: { item in
            Text(item.scope.title + (item.cloud == nil ? "将以本机为准，其他设备同步时会收到此版本。" : "将被所选云盘版本替换，本机尚未同步的修改会丢失。"))
        }
    }

    private func generate() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SnapAI-\(UUID().uuidString.prefix(6)).snapkey"
        panel.message = "请保存到云盘以外的本机目录。密钥丢失后不能恢复加密快照。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let folder = session.folder else { return }
        do {
            session.key = try EncryptedSync.createKey(at: url, outside: folder)
        } catch { session.notice = error.localizedDescription }
    }

    private func select(folder: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if folder { session.folder = url; return }
        guard let directory = session.folder,
              (try? EncryptedSync.validateKeyLocation(url.resolvingSymlinksInPath(), outside: directory)) != nil,
              (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 32,
              let data = try? Data(contentsOf: url), data.count == 32 else { session.notice = "请选择 SnapAI 生成的 .snapkey 文件。"; return }
        session.key = data
    }
}
