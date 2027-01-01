import SwiftUI
import SnapAILogic
import UniformTypeIdentifiers

struct ExtensionCenter: View {
    @ObservedObject var settings: AppSettings
    let commit: () -> Void
    @ObservedObject var session: SyncSession
    @State private var pending: ExtensionPack?
    @State private var grants: Set<ExtensionPack.Permission> = []
    @State private var removing: InstalledPack?
    @State private var notice = ""
    @Binding var sync: Bool

    var body: some View {
        VStack(spacing: 14) {
            Picker("管理范围", selection: $sync) {
                Text("动作扩展").tag(false)
                Text("加密同步").tag(true)
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("管理范围")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if sync {
                        EncryptedSyncView(settings: settings, session: session, commit: commit)
                    } else {
                        HStack {
                            Text("已安装 \(settings.extensions.count) 个扩展").font(.headline)
                            Spacer()
                            Button("翻译扩展") { review(Data(ExtensionPack.translationExample.utf8)) }
                            Button("查看示例") { review(Data(ExtensionPack.example.utf8)) }
                            Button("安装或升级…", action: choose).buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                        }
                        Text("翻译扩展可直接调用 Apple、微软和谷歌翻译。其他模板可使用当前模型路由。")
                            .font(.callout).foregroundStyle(.secondary)
                        if !notice.isEmpty { Text(notice).foregroundStyle(.orange) }
                        if settings.extensions.isEmpty {
                            ContentUnavailableView("尚未安装动作扩展", systemImage: "puzzlepiece.extension", description: Text("打开示例，查看拟定标题和整理待办的提示词，再选择要授予的权限。"))
                        }
                        ForEach(settings.extensions) { item in
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Label(item.pack.name, systemImage: "puzzlepiece.extension").font(.headline)
                                    Text("v\(item.pack.version)").foregroundStyle(.secondary)
                                    Spacer()
                                    Button("卸载") { removing = item }
                                    Toggle("启用", isOn: Binding(get: { item.enabled }, set: { value in
                                        update(item.id) { $0.enabled = value }
                                    })).toggleStyle(.switch).accessibilityLabel("启用" + item.pack.name)
                                }
                                details(item.pack)
                                ForEach([ExtensionPack.Permission.automation, .history], id: \.self) { permission in
                                    if item.pack.permissions.contains(permission) {
                                        Toggle(title(permission), isOn: Binding(get: { item.granted.contains(permission) }, set: { flag in
                                            update(item.id) { pack in
                                                if flag { pack.granted.insert(permission) } else { pack.granted.remove(permission) }
                                            }
                                        }))
                                    }
                                }
                            }.padding(16).snapAIGlassCard()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 20)
            }
        }.padding(22)
        .sheet(item: $pending) { pack in
            VStack(alignment: .leading, spacing: 12) {
                Text("检查扩展 · \(pack.name) v\(pack.version)").font(.headline)
                Text("请先检查模板和权限。扩展不能运行脚本或指定网络地址。升级会替换相同标识的模板，并重新授权。")
                let previousPermissions = settings.extensions.first { $0.id == pack.id }?.granted ?? []
                let addedPermissions = pack.permissions.subtracting(previousPermissions)
                let removedPermissions = previousPermissions.subtracting(pack.permissions)
                Text("对比已安装授权：新增 " + (addedPermissions.isEmpty ? "无" : addedPermissions.map { title($0) }.sorted().joined(separator: "、"))
                     + "；移除 " + (removedPermissions.isEmpty ? "无" : removedPermissions.map { title($0) }.sorted().joined(separator: "、")))
                    .font(.caption).foregroundStyle(.secondary)
                Text("模型调用发送输入到当前路由；自动化允许链接/任务流调用；历史权限只按本机保留策略保存。可逐项授权。")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        details(pack)
                        ForEach(ExtensionPack.Permission.allCases, id: \.self) { permission in
                            if pack.permissions.contains(permission) {
                                Toggle(title(permission), isOn: Binding(get: { grants.contains(permission) }, set: { flag in
                                    if flag { grants.insert(permission) } else { grants.remove(permission) }
                                }))
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Button("复制 JSON") {
                        guard let data = try? JSONEncoder().encode(pack) else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
                    }
                    Spacer()
                    Button("取消") { pending = nil }.keyboardShortcut(.cancelAction)
                    Button("确认安装") {
                        do { try settings.install(pack, grants: grants); commit(); notice = "" }
                        catch { notice = error.localizedDescription }
                        pending = nil
                    }.disabled(!pack.requiredPermissions.isSubset(of: grants))
                }
            }.padding(20).frame(width: 510, height: 420)
        }
        .confirmationDialog("卸载此扩展？引用它的任务流会保留并提示动作不可用。",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { pack in
            Button("卸载", role: .destructive) { settings.extensions.removeAll { $0.id == pack.id }; commit() }
        }
    }

    private func title(_ permission: ExtensionPack.Permission) -> String {
        switch permission {
        case .model: return "允许使用当前模型处理输入（必需）"
        case .apple: return "使用 Apple 本机翻译（必需）"
        case .microsoft: return "向微软翻译发送待译文字（必需）"
        case .google: return "向谷歌翻译发送待译文字（必需）"
        case .automation: return "允许快捷指令、链接与任务流调用"
        case .history: return "允许按本机历史策略保存结果"
        }
    }
    private func details(_ pack: ExtensionPack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pack.id).foregroundStyle(.secondary).textSelection(.enabled)
            ForEach(pack.commands) { command in
                DisclosureGroup(command.name) {
                    Text(pack.actionID(command)).textSelection(.enabled).font(.caption)
                    if let engine = command.translationEngine {
                        Text(engine.title + " · " + (command.targetLanguage ?? .auto).rawValue)
                        if pending == nil && engine.isCloud {
                            TranslationEngineSettings(engine: engine).id(engine)
                        }
                    }
                    Text(command.prompt).textSelection(.enabled)
                }
            }
        }
    }
    private func update(_ id: String, _ change: (inout InstalledPack) -> Void) {
        guard let i = settings.extensions.firstIndex(where: { $0.id == id }) else { return }
        change(&settings.extensions[i])
        commit()
    }
    private func review(_ data: Data) {
        grants = []
        do { pending = try ExtensionPack.parse(data) }
        catch { notice = "无法导入，请检查扩展格式、大小和权限声明。" }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            review(try handle.read(upToCount: 256_001) ?? Data())
        } catch { notice = "无法读取该扩展文件。" }
    }
}
