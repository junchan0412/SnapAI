import Foundation
import CoreGraphics

public enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case workspace
    case extensions
    case activity
    case workflow
    case context
    case model
    case provider
    case actions
    case history
    case general
    case permission

    public var id: String { rawValue }

    /// 主侧栏展示的导航项（服务商管理为独立工作台，与模型/路由解耦）。
    public static let sidebarSections: [SettingsSection] = [
        .workspace, .context, .history, .model, .provider, .actions, .workflow, .general, .extensions, .activity, .permission
    ]

    /// 对应到主侧栏的规范分区。
    public var sidebarSection: SettingsSection {
        self
    }

    /// 旧 `ai` 分区的持久化/自动化别名。重命名后仍能解析回来。
    public init?(resolvingLegacy rawValue: String) {
        if rawValue == "ai" {
            self = .model
            return
        }
        self.init(rawValue: rawValue)
    }

    public var titleKey: String {
        switch self {
        case .context: return "Context Center"
        case .workflow: return "Workflows"
        case .activity: return "Request Activity"
        case .extensions: return "Extensions"
        case .workspace: return "Workspace"
        case .model: return "AI Model"
        case .provider: return "AI Providers"
        case .actions: return "Actions"
        case .history: return "History"
        case .general: return "General"
        case .permission: return "Permissions"
        }
    }

    public var title: String {
        switch self {
        case .context: return "上下文中心"
        case .workflow: return "任务流"
        case .activity: return "请求记录"
        case .extensions: return "扩展与同步"
        case .workspace: return "工作台"
        case .model: return "模型与路由"
        case .provider: return "AI 服务商"
        case .actions: return "动作与快捷键"
        case .history: return "历史与会话"
        case .general: return "通用与隐私"
        case .permission: return "权限与诊断"
        }
    }

    public var icon: String {
        switch self {
        case .context: return "text.book.closed"
        case .workflow: return "arrow.triangle.branch"
        case .activity: return "waveform.path.ecg"
        case .extensions: return "puzzlepiece.extension"
        case .workspace: return "square.grid.2x2"
        case .model: return "cpu"
        case .provider: return "network"
        case .actions: return "sparkles.rectangle.stack"
        case .history: return "clock.arrow.circlepath"
        case .general: return "slider.horizontal.3"
        case .permission: return "checkmark.shield"
        }
    }

    public var subtitle: String {
        switch self {
        case .context: return "管理项目背景与术语，检查新提问将携带的系统提示"
        case .workflow: return "串联动作，逐步检查和传递结果"
        case .activity: return "查看本次启动以来的模型调用、耗时和重试情况"
        case .extensions: return "管理动作扩展、访问权限与加密同步"
        case .workspace:
            return "提问、处理文本与图片，或继续之前的工作"
        case .model:
            return "工作模型、智能路由策略与用量概览"
        case .provider:
            return "管理服务商端点、密钥、连通性与模型目录"
        case .actions:
            return "全局唤起热键、动作指令模板与写回策略"
        case .history:
            return "搜索历史记录、恢复本地会话与保留策略"
        case .general:
            return "启动与面板行为、跨应用取词、隐私脱敏与同步"
        case .permission:
            return "系统权限状态、热键检测与本地运行诊断"
        }
    }

    public var tabWidth: CGFloat {
        switch self {
        case .context: return 96
        case .workflow: return 96
        case .activity: return 96
        case .extensions: return 96
        case .workspace: return 88
        case .model: return 96
        case .provider: return 96
        case .actions: return 96
        case .history: return 88
        case .general: return 88
        case .permission: return 88
        }
    }
}
