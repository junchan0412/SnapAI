import SnapAILogic
import SwiftUI

@MainActor
final class WorkflowRun: ObservableObject {
    enum Phase: Equatable {
        case idle, running, review, stopped, failed(String), done
    }
    typealias Execute = @MainActor (ActionWorkflow.Step, String) async throws -> String
    @Published var input = ""
    @Published var value = ""
    @Published private(set) var phase = Phase.idle
    @Published private(set) var outputs: [String] = []
    struct Detail {
        let input: String
        let milliseconds: Int
    }
    private(set) var details: [Detail] = []
    @Published var selectedID: UUID?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private(set) var plan: ActionWorkflow?
    var index: Int { outputs.count }

    func start(_ flow: ActionWorkflow, execute: @escaping Execute) {
        guard phase == .idle, !flow.steps.isEmpty, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        value = input
        plan = flow
        advance(execute: execute)
    }

    func advance(execute: @escaping Execute) {
        guard let plan, phase != .running, phase != .done, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let token = UUID()
        generation = token
        phase = .running
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == token { task = nil } }
            while index < plan.steps.count {
                let step = plan.steps[index]
                do {
                    try Task.checkCancellation()
                    let started = ProcessInfo.processInfo.systemUptime
                    let submitted = value
                    let next = try await execute(step, submitted)
                    guard generation == token else { return }
                    guard !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SnapAIIntentError.emptyResponse }
                    details.append(Detail(input: submitted, milliseconds: Int((ProcessInfo.processInfo.systemUptime - started) * 1000)))
                    outputs.append(next)
                    value = next
                    if step.review && index < plan.steps.count { phase = .review; return }
                } catch {
                    guard generation == token else { return }
                    phase = .failed(SnapAIIntentError.normalized(error).message)
                    return
                }
            }
            phase = .done
        }
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        phase = .stopped
    }

    func reset() {
        stop()
        plan = nil
        details = []
        outputs = []
        value = ""
        phase = .idle
    }
}

struct WorkflowView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var run: WorkflowRun
    let commit: () -> Void
    @State private var deleting = false
    @State private var copied = false
    private var editing: Bool { run.phase == .idle }
    private var selected: ActionWorkflow? {
        run.plan ?? settings.workflows.first { $0.id == run.selectedID } ?? settings.workflows.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    if let flow = selected {
                        Picker("任务流", selection: Binding(get: { flow.id }, set: { run.selectedID = $0 })) {
                            ForEach(settings.workflows) { Text($0.name.isEmpty ? "未命名" : $0.name).tag($0.id) }
                        }.frame(maxWidth: 280).accessibilityLabel("选择任务流")
                    }
                    Spacer()
                    Button("新建任务流", systemImage: "plus") { create([]) }
                        .disabled(settings.workflows.count >= 40)
                    if selected != nil {
                        Button("删除", systemImage: "trash", role: .destructive) { deleting = true }
                    }
                }.disabled(!editing)
                if let flow = selected {
                    steps(flow).disabled(!editing)
                    console(flow)
                } else {
                    ContentUnavailableView {
                        Label("把几个动作串起来", systemImage: "arrow.triangle.branch")
                    } description: {
                        Text("试试先总结，再检查摘要，最后翻译。每一步都沿用动作的模型和隐私设置。")
                    } actions: {
                        Button("创建总结与翻译示例") {
                            create([AIAction.summarizeName, AIAction.translateName].compactMap { name in
                                settings.automationActions.first { $0.name == name }.map { .init(actionID: $0.id, review: true) }
                            })
                        }.disabled(![AIAction.summarizeName, AIAction.translateName].allSatisfy { name in settings.automationActions.contains { $0.name == name } })
                    }.frame(minHeight: 320)
                }
            }.padding(24)
        }
        .snapAIConfirmDestructive(isPresented: $deleting, title: "删除任务流", message: "动作本身会保留。") {
            if let id = selected?.id { settings.workflows.removeAll { $0.id == id }; run.selectedID = nil; commit() }
        }
    }

    private func create(_ steps: [ActionWorkflow.Step]) {
        let flow = ActionWorkflow(name: steps.isEmpty ? "新任务流" : "总结与翻译", steps: steps)
        settings.workflows.append(flow)
        run.selectedID = flow.id
        commit()
    }

    private func modify(_ flow: ActionWorkflow, _ body: (inout ActionWorkflow) -> Void) {
        guard editing, let i = settings.workflows.firstIndex(where: { $0.id == flow.id }), settings.workflows[i] == flow else { return }
        var next = flow
        body(&next)
        settings.workflows[i] = next
        commit()
    }

    private func steps(_ flow: ActionWorkflow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("完整请求隐私预览：\(settings.privacyPreviewEnabled ? "已开启" : "未开启")。传递前确认仅审核步骤输出，不会改变此开关。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("名称", text: Binding(get: { flow.name }, set: { name in modify(flow) { $0.name = String(name.prefix(80)) } }))
                .font(.headline).textFieldStyle(.plain).accessibilityLabel("任务流名称")
            ForEach(Array(flow.steps.enumerated()), id: \.element.id) { i, step in
                if i > 0 { Image(systemName: "arrow.down").foregroundStyle(.secondary).padding(.leading, 9) }
                HStack {
                    Image(systemName: i < run.index ? "checkmark.circle.fill" : "\(i+1).circle")
                        .font(.title2).foregroundStyle(Color.accentColor)
                    Picker("第 \(i+1) 步", selection: Binding(get: { step.actionID }, set: { id in modify(flow) { $0.steps[i].actionID = id } })) {
                        if !settings.automationActions.contains(where: { $0.id == step.actionID }) { Text("动作缺失或停用").tag(step.actionID) }
                        ForEach(settings.automationActions) { Text($0.name).tag($0.id) }
                    }.labelsHidden().accessibilityLabel("第 \(i+1) 步动作")
                    if i+1 < flow.steps.count {
                        Toggle("传递前确认", isOn: Binding(get: { step.review }, set: { flag in modify(flow) { $0.steps[i].review = flag } }))
                            .help("暂停流程供你检查或编辑本步输出。下一步仍会按全局隐私设置检查完整请求，两种确认独立。")
                    }
                    Button { modify(flow) { $0.steps.swapAt(i, i-1) } } label: { Image(systemName: "arrow.up") }
                        .disabled(i == 0).accessibilityLabel("上移第 \(i+1) 步")
                    Button { modify(flow) { $0.steps.swapAt(i, i+1) } } label: { Image(systemName: "arrow.down") }
                        .disabled(i+1 == flow.steps.count).accessibilityLabel("下移第 \(i+1) 步")
                    Button { modify(flow) { $0.steps.remove(at: i) } } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("移除第 \(i+1) 步")
                }.padding(10).snapAIGlassField()
                if settings.automationActions.first(where: { $0.id == step.actionID })?.usesTranslator != true {
                    Picker("首选模型", selection: Binding(get: { step.model }, set: { model in
                        modify(flow) { $0.steps[i].model = model }
                    })) {
                        Text("跟随动作").tag(ActionWorkflow.Model?.none)
                        if let model = step.model, !model.available(in: settings) {
                            Text("模型不可用 · " + model.name).tag(Optional(model))
                        }
                        ForEach(settings.providers.filter { $0.isEnabled }) { provider in
                            ForEach(provider.enabledModelNames, id: \.self) { name in
                                Text(provider.name + " / " + name).tag(Optional(ActionWorkflow.Model(providerID: provider.id, name: name)))
                            }
                        }
                    }.accessibilityLabel("第 \(i+1) 步首选模型").padding(.leading, 38)
                }

            }
            Menu("添加步骤") {
                ForEach(settings.automationActions) { action in
                    Button(action.name) { modify(flow) { $0.steps.append(.init(actionID: action.id, review: true)) } }
                }
            }.disabled(settings.automationActions.isEmpty || flow.steps.count >= 24).fixedSize().accessibilityLabel("添加任务流步骤")
            if settings.automationActions.isEmpty { Text("请先在动作与快捷键中启用动作。") }
        }.padding(16).snapAIGlassCard()
    }

    private func available(_ step: ActionWorkflow.Step) -> Bool {
        guard let action = settings.automationActions.first(where: { $0.id == step.actionID }) else { return false }
        return action.usesTranslator || (step.model?.available(in: settings) ?? true)
    }

    private func console(_ flow: ActionWorkflow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(editing ? "输入原文" : run.phase == .done ? "最终结果" : "第 \(run.index + 1) 步输入").font(.headline)
                Spacer()
                switch run.phase {
                case .idle:
                    Button("开始运行") { run.start(flow, execute: execute) }
                        .disabled(flow.steps.isEmpty || !flow.steps.allSatisfy(available) || blank(run.input))
                        .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                case .running:
                    ProgressView().controlSize(.small)
                    Button("取消运行") { run.stop() }
                case .done:
                    Button(copied ? "已复制" : "复制结果") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(run.value, forType: .string)
                    }
                default:
                    Button(run.phase == .review ? "确认并继续" : "从本步重试") { run.advance(execute: execute) }
                        .disabled(blank(run.value))
                }
                if !editing && run.phase != .running { Button("结束并返回") { copied = false; run.reset() } }
            }
            if case .failed(let message) = run.phase { Text(message).foregroundStyle(.orange) }
            if run.phase == .review { Text("检查上一步的结果，可修改后再传给下一步。") }
            if run.phase == .done || run.phase == .running {
                Text(run.value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextEditor(text: editing ? $run.input : $run.value).scrollContentBackground(.hidden)
                    .frame(minHeight: 90).padding(8).snapAIGlassField().accessibilityLabel("任务流输入")
            }
            Text("每步将文本发给该动作选用的模型，沿用隐私确认与历史策略。仅在本次运行期间保留进度。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(run.outputs.indices, id: \.self) { index in
                let detail = run.details[index]
                DisclosureGroup("第 \(index + 1) 步 · \(detail.milliseconds) 毫秒") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("输入").font(.headline)
                        Text(detail.input).textSelection(.enabled)
                        Text("原始输出").font(.headline)
                        Text(run.outputs[index]).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(16).snapAIGlassCard()
    }

    private func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @MainActor private func execute(_ step: ActionWorkflow.Step, _ input: String) async throws -> String {
        guard let app = NSApp.delegate as? AppDelegate else { throw SnapAIIntentError.appUnavailable("应用尚未就绪。") }
        let id = step.actionID
        guard app.actionForAutomation(query: id)?.id == id else { throw SnapAIIntentError.actionUnavailable }
        return try await app.runAutomationAction(actionQuery: id, text: input, model: step.model)
    }
}
