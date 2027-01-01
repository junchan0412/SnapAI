import AppKit
import ApplicationServices
import SwiftUI
import SnapAILogic

struct TargetCapabilityView: View {
    @State private var selectedPID: pid_t = 0
    @State private var report = "请选择目标应用。只读取能力，不复制选区、不写回、不发送模型请求。"
    private var applications: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("目标应用能力检查").font(.headline)
            Picker("目标应用", selection: $selectedPID) {
                Text("请选择").tag(pid_t(0))
                ForEach(applications, id: \.processIdentifier) { app in
                    Text(app.localizedName ?? "未知应用").tag(app.processIdentifier)
                }
            }
            Button("只读检查") { inspect() }.disabled(selectedPID == 0)
            Text(report).font(.callout).textSelection(.enabled)
        }.padding(14).snapAIGlassCard()
    }

    private func inspect() {
        guard AXIsProcessTrusted() else { report = "辅助功能未授权。此检查不会弹出授权请求。"; return }
        let application = AXUIElementCreateApplication(selectedPID)
        AXUIElementSetMessagingTimeout(application, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            report = "目标未暴露焦点元素。AX 能力未知，复制兜底未测试，自动写回不能保证。"
            return
        }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        let hasSelectedRange = TextCapture.selectedRange(in: element) != nil
        var names: CFArray?
        let attributes = AXUIElementCopyAttributeNames(element, &names) == .success ? names as? [String] : nil
        let exposesSelectedText = attributes?.contains(kAXSelectedTextAttribute as String) == true
        let exposesValue = attributes?.contains(kAXValueAttribute as String) == true
        let axPath = exposesSelectedText ? "选区直读接口已声明" : hasSelectedRange && exposesValue
            ? "可尝试通过选区范围与值读取" : "未发现选区读取路径；实际取词可能使用复制兜底"
        var valueSettable = DarwinBoolean(false)
        let writable = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueSettable) == .success && valueSettable.boolValue
        report = "选区：\(hasSelectedRange ? "检测到选择范围" : "未检测到选择范围")\nAX：\(axPath)\n复制兜底：未测试，不发送 ⌘C\n自动写回：\(writable && hasSelectedRange ? "具备 AX 写入条件，仍需核验目标与选区" : "未确认，未尝试写入或粘贴")"
    }
}
