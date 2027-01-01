import SwiftUI
import AppKit
import SnapAILogic

final class PermissionHealthModel: ObservableObject {
    @Published var snapshot: PermissionHealthSnapshot
    private let readSnapshot: (Bool) -> PermissionHealthSnapshot

    init(settings: AppSettings,
         hotKeyFailures: @escaping () -> [String],
         textCaptureStatus: @escaping () -> String,
         writeBackStatus: @escaping () -> String,
         recentAIRequestStatus: @escaping () -> String) {
        readSnapshot = { includeSigning in
            PermissionHealthSnapshot.make(settings: settings,
                                          hotKeyFailures: hotKeyFailures(),
                                          textCaptureStatus: textCaptureStatus(),
                                          writeBackStatus: writeBackStatus(),
                                          recentAIRequestStatus: recentAIRequestStatus(),
                                          installLogStatus: UpdateChecker.latestInstallLogStatus().permissionHealthStatus,
                                          includeSigningSummary: includeSigning)
        }
        snapshot = readSnapshot(false)
    }

    func refresh(includeSigningSummary: Bool) {
        snapshot = readSnapshot(includeSigningSummary)
    }

    func fullSnapshot() -> PermissionHealthSnapshot { readSnapshot(true) }
}

struct PermissionHealthView: View {
    @StateObject var model: PermissionHealthModel
    let onNavigateToModels: () -> Void

    private var snapshot: PermissionHealthSnapshot { model.snapshot }
    private let healthColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]
    @StateObject private var feedback = ResultOperationCoordinator()
    @State private var showSystemDetails = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SnapAIUI.looseSpacing) {
                permissionsGroup
                if !snapshot.recoverySuggestions.isEmpty {
                    recoverySuggestionPanel
                }

                runtimeHealthGroup
                TargetCapabilityView()
                diagnosticsDisclosureGroup
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SnapAIUI.edgePadding)
        }
        .snapAIScrollEdge()
        .overlay(alignment: .bottom) {
            ResultOperationFeedbackHost(coordinator: feedback)
                .frame(maxWidth: 460)
                .padding(14)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh(includeSigningSummary: showSystemDetails)
        }
    }

    private var toolbarActions: some View {
        HStack(spacing: 8) {
            Button {
                model.refresh(includeSigningSummary: showSystemDetails)
            } label: {
                Label("重新检测", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SnapAISecondaryButtonStyle(compact: true))

            Menu {
                Button("复制精简诊断", systemImage: "doc.on.clipboard") {
                    copyDiagnostics(full: false)
                }
                Button("复制完整诊断", systemImage: "doc.on.doc") {
                    copyDiagnostics(full: true)
                }
            } label: {
                Label("复制诊断", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
            .fixedSize()
        }
    }

    // MARK: - 系统权限组

    private var permissionsGroup: some View {
        SnapAISectionGroup("macOS 系统授权") {
            toolbarActions
        } content: {
            SnapAISettingRow(
                title: "辅助功能权限",
                subtitle: "用于无感读取选中文字与将润色结果写回原应用；快捷提问无需此权限。",
                icon: snapshot.accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                iconTint: snapshot.accessibilityGranted ? SnapAIUI.StatusColor.success : SnapAIUI.StatusColor.warning
            ) {
                HStack(spacing: 8) {
                    SnapAISemanticPill(title: snapshot.accessibilityGranted ? "已授权" : "未授权",
                                       systemImage: snapshot.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.circle",
                                       tone: snapshot.accessibilityGranted ? .success : .warning)
                    Button(snapshot.accessibilityGranted ? "查看设置" : "前往授权") {
                        openPrivacyPane(.accessibility)
                    }
                    .buttonStyle(snapshot.accessibilityGranted
                                 ? AnyButtonStyle(SnapAISecondaryButtonStyle(compact: true))
                                 : AnyButtonStyle(SnapAIPrimaryButtonStyle(compact: true)))
                }
            }

            SnapAIFormDivider()

            SnapAISettingRow(
                title: "屏幕录制权限（按需可选）",
                subtitle: "仅在使用快捷提问的截图功能时需要；剪贴板粘贴图片无需此权限。",
                icon: "camera.viewfinder",
                iconTint: snapshot.screenCaptureGranted ? SnapAIUI.StatusColor.success : .secondary
            ) {
                HStack(spacing: 8) {
                    SnapAISemanticPill(title: snapshot.screenCaptureGranted ? "已授权" : "按需授权",
                                       systemImage: snapshot.screenCaptureGranted ? "checkmark.circle.fill" : "minus.circle",
                                       tone: snapshot.screenCaptureGranted ? .success : .neutral)
                    Button("打开设置") {
                        openPrivacyPane(.screenCapture)
                    }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    // MARK: - 运行健康概览网格

    private var runtimeHealthGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("运行健康检测")
                .font(SnapAIUI.Typography.sectionTitle)
                .padding(.horizontal, 2)

            LazyVGrid(columns: healthColumns, alignment: .leading, spacing: 10) {
                healthCard("全局快捷键",
                           snapshot.hotKeyFailures.isEmpty,
                           snapshot.hotKeyFailures.isEmpty ? "所有已启用动作快捷键均正常生效" : snapshot.hotKeyFailures.joined(separator: "；"),
                           actionTitle: "重新检测") {
                    model.refresh(includeSigningSummary: showSystemDetails)
                }
                healthCard("AI 配置有效（调用权限另验）",
                           snapshot.requestReadyProviderCount > 0,
                           snapshot.requestReadinessStatusLine,
                           actionTitle: "配置模型与服务") {
                    onNavigateToModels()
                }
                healthCard("API 密钥存储",
                           snapshot.enabledProviderCount > 0 && snapshot.enabledProviderMissingAPIKeyCount == 0,
                           snapshot.apiKeyHealthStatusLine,
                           actionTitle: "管理密钥") {
                    onNavigateToModels()
                }
                healthCard("登录自启动",
                           snapshot.launchAtLogin,
                           snapshot.launchAtLogin ? "登录系统后自动常驻菜单栏" : "当前未开启开机自启",
                           optional: true,
                           actionTitle: snapshot.launchAtLogin ? "关闭自启" : "开启自启") {
                    if !LoginItem.setEnabled(!snapshot.launchAtLogin) {
                        feedback.showError("未能更改自启动设置，请在系统设置的「登录项与扩展」中检查 SnapAI。")
                    }
                    model.refresh(includeSigningSummary: showSystemDetails)
                }
            }
        }
    }

    private var recoverySuggestionPanel: some View {
        SnapAISectionGroup("建议优先处理") {
            Button {
                copyRecoverySuggestions()
            } label: {
                Label("复制建议", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(snapshot.recoverySuggestions, id: \.self) { suggestion in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SnapAIUI.StatusColor.warning)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.title)
                                .font(SnapAIUI.Typography.bodyText.weight(.medium))
                            Text(suggestion.detail)
                                .font(SnapAIUI.Typography.metaText)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(14)
        }
    }

    private var diagnosticsDisclosureGroup: some View {
        SnapAISectionGroup("技术诊断详情（不含原文与密钥）") {
            EmptyView()
        } content: {
            DisclosureGroup(isExpanded: $showSystemDetails) {
                VStack(alignment: .leading, spacing: 12) {
                    SnapAIFormDivider(inset: 0)
                    detailLine("应用版本", "\(snapshot.appVersion) · macOS \(snapshot.macOSVersion)")
                    detailLine("安装路径", "\(snapshot.installPath)（可写：\(snapshot.installDirectoryWritable ? "是" : "否")）")
                    detailLine("隔离与签名", "\(snapshot.quarantineStatus) · \(snapshot.signingSummary)", lineLimit: 3)
                    detailLine("当前模型", "\(snapshot.activeModel) · \(snapshot.workModeTitle)")
                    detailLine("最近请求", snapshot.recentAIRequestStatus, lineLimit: 3)
                    detailLine("取词 / 写回", "取词：\(snapshot.textCaptureStatus) · 写回：\(snapshot.writeBackStatus)")
                    detailLine("隐私与数据库", "脱敏：\(redactionStatusText) · 历史库：\(snapshot.historyStoreStatus)", lineLimit: 2)
                    installLogLine()
                }
                .font(SnapAIUI.Typography.metaText)
                .padding(.top, 8)
            } label: {
                Text("展开查看版本、签名、数据库与最近请求状态")
                    .font(SnapAIUI.Typography.bodyText)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .onChange(of: showSystemDetails) { _, expanded in
                if expanded {
                    model.refresh(includeSigningSummary: true)
                }
            }
        }
    }

    private var redactionStatusText: String {
        let state = snapshot.redactionEnabled ? "开启" : "关闭"
        return "\(state)（\(snapshot.redactionRuleCount) 条）"
    }

    private func copyDiagnostics(full: Bool) {
        feedback.copy(text: full ? model.fullSnapshot().diagnosticText : snapshot.briefDiagnosticText,
                      successMessage: full ? "完整诊断已复制" : "精简诊断已复制",
                      emptyMessage: "暂无诊断信息，请重新检测。")
    }

    private func copyRecoverySuggestions() {
        feedback.copy(text: snapshot.recoverySuggestionClipboardText,
                      successMessage: "修复建议已复制", emptyMessage: "当前没有修复建议。")
    }

    private func copyInstallLogPath() {
        guard snapshot.latestInstallLogAvailable else { return }
        feedback.copy(text: snapshot.latestInstallLogPath,
                      successMessage: "日志路径已复制", emptyMessage: "没有找到安装日志。")
    }

    private func revealInstallLog() {
        guard snapshot.latestInstallLogAvailable else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: snapshot.latestInstallLogPath)])
    }

    private func openPrivacyPane(_ pane: SystemPrivacyPane) {
        NSWorkspace.shared.open(SystemPrivacySettings.url(for: pane))
    }

    private func healthCard(_ title: String,
                            _ ok: Bool,
                            _ note: String,
                            optional: Bool = false,
                            actionTitle: String,
                            action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: ok ? "checkmark.circle.fill" : optional ? "minus.circle" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? SnapAIUI.StatusColor.success : optional ? .secondary : SnapAIUI.StatusColor.warning)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(SnapAIUI.Typography.bodyText.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(note)
                .font(SnapAIUI.Typography.metaText)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 30, alignment: .topLeading)
            Button(actionTitle, action: action)
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(13)
        .snapAIGlassCard()
    }

    private func detailLine(_ title: String, _ value: String, lineLimit: Int = 2) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func installLogLine() -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text("更新日志")
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(snapshot.latestInstallLogPath)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if snapshot.latestInstallLogAvailable {
                Button("复制路径") { copyInstallLogPath() }
                    .buttonStyle(.link)
                Button("在访达中显示") { revealInstallLog() }
                    .buttonStyle(.link)
            }
        }
    }
}

private struct AnyButtonStyle: ButtonStyle {
    private let _makeBody: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        _makeBody = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        _makeBody(configuration)
    }
}
