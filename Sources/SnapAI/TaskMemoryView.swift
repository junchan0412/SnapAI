import SwiftUI
import SnapAILogic

struct TaskMemoryView: View {
    @ObservedObject var vm: ResultViewModel
    @ObservedObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var session: ConversationSession
    @State private var draft = ""
    @State private var source: String?
    @State private var notes: [TaskMemory]

    init(vm: ResultViewModel, session: ConversationSession) {
        self.vm = vm
        self.settings = vm.settings
        _session = State(initialValue: session)
        _notes = State(initialValue: session.taskMemories ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("追问与任务记忆").font(.title2.weight(.semibold))
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用") {
                    vm.setMemory(project: session.projectID, notes: notes)
                    dismiss()
                }.disabled(vm.isGenerating || vm.conversationSession?.id != session.id || !draft.isEmpty)
            }
            Picker("项目背景", selection: $session.projectID) {
                Text("跟随全局上下文").tag(nil as String?)
                Text("不使用项目背景").tag(Optional(""))
                ForEach(settings.contextProfiles.filter(\.usable)) { Text($0.name).tag(Optional($0.id)) }
                if let id = session.projectID, !id.isEmpty, !settings.contextProfiles.contains(where: { $0.id == id && $0.usable }) {
                    Text("原项目不可用，已停用").tag(Optional(id))
                }
            }.accessibilityLabel("项目背景")
            Text("已启用的记忆会随本会话的追问和重试发送，按会话的历史策略保存。删除记忆不会删除原消息。")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach($notes) { $note in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle("启用", isOn: $note.enabled)
                                Text(note.created, style: .date).foregroundStyle(.secondary)
                                Spacer()
                                Button("删除", role: .destructive) { notes.removeAll { $0.id == note.id } }
                            }
                            Text(note.text).textSelection(.enabled)
                            if let origin = session.messages.first(where: { $0.id == note.sourceID }) {
                                DisclosureGroup(origin.role == .user ? "来源 · 提问" : "来源 · 回答") { Text(origin.content).textSelection(.enabled) }
                            } else { Text("手动添加").font(.caption).foregroundStyle(.secondary) }
                        }.padding(12).snapAIGlassCard()
                    }
                    if notes.isEmpty { Text("记录本次任务的目标、约束或已经确认的结论。") }
                }
            }
            TextEditor(text: $draft).frame(height: 78).scrollContentBackground(.hidden)
                .padding(8).snapAIGlassField().accessibilityLabel("新记忆内容")
            HStack {
                Menu("从对话摘取") {
                    ForEach(session.messages.filter { $0.role != .system && $0.isComplete }) { msg in
                        Button(String(msg.content.prefix(40))) { source = msg.id; draft = String(msg.content.prefix(2000)) }
                    }
                }.accessibilityLabel("从对话摘取").fixedSize().disabled(!draft.isEmpty)
                Text("\(draft.count) / 2000 字").foregroundStyle(.secondary)
                Spacer()
                Button("清空草稿") { draft = ""; source = nil }.disabled(draft.isEmpty)
                Button("加入记忆") {
                    notes.append(TaskMemory(text: draft, sourceID: source))
                    draft = ""; source = nil
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 2000 || notes.count >= 16)
            }
            DisclosureGroup("预览追问系统提示") {
                ScrollView { Text(preview).textSelection(.enabled) }.frame(height: 96)
            }
        }.frame(width: 480, height: 500).padding(20)
    }
    private var preview: String {
        var copy = session
        copy.taskMemories = notes
        return copy.followUpPrompt(settings: settings)
    }
}
