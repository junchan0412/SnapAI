import AppKit
import SwiftUI
import SnapAILogic

struct QuickInputView: View {
    @ObservedObject var model: QuickInputModel
    @ObservedObject private var settings: AppSettings
    var onClose: () -> Void
    var onCapture: (ScreenCaptureMode) -> Void

    @State private var editorHeight: CGFloat = 56
    @State private var confirmClear = false
    @State private var showOCRPreview = false

    let embedded: Bool
    let onHeightChange: (CGFloat) -> Void

    init(model: QuickInputModel, embedded: Bool = false, onClose: @escaping () -> Void, onCapture: @escaping (ScreenCaptureMode) -> Void,
         onHeightChange: @escaping (CGFloat) -> Void) {
        self.embedded = embedded
        self.model = model
        self.settings = model.settings
        self.onClose = onClose
        self.onCapture = onCapture
        self.onHeightChange = onHeightChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                actionMenu
                Divider().frame(height: 14)
                if let action = model.currentAction, action.usesTranslator {
                    Label(action.translationEngine.title, systemImage: "character.bubble").foregroundStyle(.secondary)
                } else {
                    modelMenu
                }
                Spacer(minLength: 4)
                if embedded {
                    if !model.text.isEmpty || model.imagePreview != nil {
                        Button { confirmClear = true } label: { Image(systemName: "eraser") }
                            .buttonStyle(SnapAIIconButtonStyle(size: 26, circular: false))
                            .disabled(model.isCapturing || model.isCropping)
                            .accessibilityLabel("清空草稿").help("清空文字和附件")
                    }
                    Label(settings.privacyPreviewEnabled ? "发送前预览" : "按风险提示", systemImage: "lock.shield")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(SnapAIIconButtonStyle(size: 24, circular: true))
                    .help(SnapAIL10n.string("Close Quick Input (Esc)"))
                    .accessibilityLabel(SnapAIL10n.string("Close Quick Input (Esc)"))
                }
            }
            .padding(.horizontal, 16).padding(.top, 12)
            inputCanvas

            if let preview = model.imagePreview {
                attachmentSection(preview)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }

            if let warning = model.imageWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(SnapAIUI.Typography.metaText)
                    .foregroundStyle(SnapAIUI.StatusColor.warning)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let status = model.transientStatus, !model.didJustSend {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            if model.currentAction == nil {
                Label("请先在设置中启用至少一个动作。", systemImage: "info.circle")
                    .font(SnapAIUI.Typography.metaText)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            SnapAIFormDivider(inset: 0)
            bottomControlBar
        }
        .frame(minWidth: 500, idealWidth: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        .onChange(of: model.imagePreview) { showOCRPreview = false }
        .frame(maxHeight: embedded ? nil : .infinity, alignment: .top)
        .background {
            if embedded { RoundedRectangle(cornerRadius: 16).fill(SnapAIUI.Surface.content) }
            else { Color.clear.snapAIFloatingPanelSurface() }
        }
        .overlay {
            if embedded { RoundedRectangle(cornerRadius: 16).strokeBorder(SnapAIUI.Surface.border).allowsHitTesting(false) }
        }
        .snapAIConfirmDestructive(isPresented: $confirmClear, title: "清空草稿", message: "将移除工作台中的文字和附件。") {
            model.text = ""
            model.clearImage()
        }
        .sheet(isPresented: $model.isCropping) {
            if let preview = model.imagePreview {
                QuickInputCropView(image: preview,
                                   onCancel: { model.isCropping = false },
                                   onConfirm: model.cropImage)
            }
        }
    }

    // MARK: - 无边框灵动输入区

    private var inputCanvas: some View {
        let placeholderText = model.imagePreview == nil
            ? SnapAIL10n.string("Ask a question, or paste text…")
            : SnapAIL10n.string("What would you like to know about this image?")
        let minimum: CGFloat = embedded ? 96 : 56
        return ZStack(alignment: .topLeading) {
            QuickPromptEditor(
                text: $model.text,
                measuredHeight: $editorHeight,
                minHeight: minimum,
                pasteImage: { if !model.isCapturing { model.pasteImageFromClipboard() } },
                onSubmit: { if model.canSubmit { model.submit() } }
            )
            .frame(height: Swift.max(minimum, editorHeight))

            if model.text.isEmpty {
                Text(placeholderText)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    // MARK: - 紧凑图片与 OCR 条

    private func attachmentSection(_ preview: NSImage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(nsImage: preview)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(SnapAIUI.Surface.border, lineWidth: 0.6)
                    }
                    .accessibilityLabel("已附加图片的预览")

                VStack(alignment: .leading, spacing: 3) {
                    ocrStatusSummary
                    Text(model.imageSubmissionDescription)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Picker("本次图片发送方式", selection: Binding(
                    get: { model.imageInput.mode },
                    set: model.selectImageMode
                )) {
                    ForEach(QuickInputImageMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 176)
                .accessibilityLabel("本次图片发送方式")

                Button(action: { model.isCropping = true }) {
                    Image(systemName: "crop")
                }
                .buttonStyle(SnapAIIconButtonStyle(size: 26, circular: false))
                .help("裁剪图片")
                .accessibilityLabel("裁剪图片附件")

                Button(action: model.clearImage) {
                    Image(systemName: "trash")
                }
                .buttonStyle(SnapAIIconButtonStyle(size: 26, circular: false))
                .help("移除图片")
                .accessibilityLabel("移除图片附件")
            }

            ocrDetailRow
        }
        .padding(10)
        .snapAIGlassCard(radius: 9)
    }

    @ViewBuilder
    private var ocrStatusSummary: some View {
        switch model.imageInput.recognition {
        case .notStarted:
            HStack(spacing: 6) {
                Text("已添加图片")
                    .font(.system(size: 12, weight: .medium))
                Button("识别图中文字", action: model.recognizeImageText)
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
        case .recognizing:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("正在识别文字…")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        case .ready(let text):
            HStack(spacing: 6) {
                Label("已识别 \(text.count) 字", systemImage: "text.viewfinder")
                    .font(.system(size: 11.5, weight: .medium))
                Button(showOCRPreview ? "收起" : "查看文字") { showOCRPreview.toggle() }
                    .buttonStyle(.link)
            }
        case .unavailable, .failed:
            Button("重新识别文字", action: model.recognizeImageText)
                .buttonStyle(.link)
        }
    }

    @ViewBuilder
    private var ocrDetailRow: some View {
        if let failure = model.imageInput.recognition.failureMessage {
            HStack {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(SnapAIUI.StatusColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                if model.imageInput.mode.requiresRecognition {
                    Button("改发原图") { model.selectImageMode(.image) }
                }
            }
            .font(.callout)
        }
        if case .ready(let text) = model.imageInput.recognition, showOCRPreview {
            ScrollView {
                Text(text)
                    .font(SnapAIUI.Typography.metaText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 76)
            .snapAIGlassField(radius: 6)
            .accessibilityLabel("本机识别的文字")
        }
    }

    // MARK: - 底部一体化工具条（动作切换 + 模型切换 + 截图粘贴 + 发送）

    private var bottomControlBar: some View {
        HStack(spacing: 6) {
            Button(action: model.chooseImage) {
                Image(systemName: "paperclip")
            }
            .buttonStyle(SnapAIIconButtonStyle(size: 28, circular: false))
            .disabled(model.isCapturing)
            .help("从文件添加图片")
            .accessibilityLabel("从文件添加图片")
            screenshotMenu
            pasteImageButton

            if !model.text.isEmpty {
                Text("\(model.text.count) 字").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    SnapAIKeycap(text: "⇧↩")
                    Text("换行")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Color.clear.frame(width: 0, height: 0)
            }

            Button { model.submit() } label: {
                HStack(spacing: 5) {
                    Text(model.didJustSend ? SnapAIL10n.string("Sent") : SnapAIL10n.string("Send"))
                    Image(systemName: model.didJustSend ? "checkmark" : "arrow.up")
                        .font(.system(size: 10.5, weight: .bold))
                }
            }
            .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
            .fixedSize()
            .disabled(!model.canSubmit)
            .help(SnapAIL10n.string("Send Prompt (Return)"))
            .accessibilityLabel(model.didJustSend ? SnapAIL10n.string("Sent") : SnapAIL10n.string("Send Prompt (Return)"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .snapAIChrome()
    }

    private var actionMenu: some View {
        Menu {
            ForEach(settings.enabledActions) { action in
                Button {
                    model.actionID = action.id
                } label: {
                    if action.id == model.currentAction?.id {
                        Label(action.name, systemImage: "checkmark")
                    } else {
                        Label(action.name, systemImage: action.icon.isEmpty ? "wand.and.stars" : action.icon)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.currentAction.flatMap { $0.icon.isEmpty ? nil : $0.icon } ?? "sparkles")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text(model.currentAction?.name ?? "动作")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 84, alignment: .leading)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .disabled(settings.enabledActions.isEmpty)
        .help(model.currentAction?.name ?? "切换提问动作")
        .accessibilityLabel("当前动作：\(model.currentAction?.name ?? "未选择")")
    }

    private var modelMenu: some View {
        let entries = settings.switchableEntries
        let title = settings.model.isEmpty ? "选择模型" : settings.model
        return Menu {
            if entries.isEmpty {
                Text("暂无可用模型（请先在设置中配置供应商）")
            } else {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, item in
                    Button {
                        settings.activate(providerID: item.provider.id,
                                          model: item.model,
                                          recordManualPreference: true)
                    } label: {
                        let isCurrent = item.provider.id == settings.activeProvider?.id && item.model == settings.model
                        if isCurrent {
                            Label("\(item.provider.name) · \(item.model)", systemImage: "checkmark")
                        } else {
                            Text("\(item.provider.name) · \(item.model)")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: embedded ? 228 : 145, alignment: .leading)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help(settings.modelSelectionTitle)
        .accessibilityLabel("当前模型：\(title)")
    }

    private var screenshotMenu: some View {
        Menu {
            ForEach(ScreenCaptureMode.allCases) { mode in
                Button(mode.title) { onCapture(mode) }
            }
        } label: {
            Group {
                if model.isCapturing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "camera.viewfinder")
                }
            }
            .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isCapturing)
        .help("截取选区、窗口或屏幕附加到提问")
        .accessibilityLabel("截图范围")
    }

    private var pasteImageButton: some View {
        Button(action: model.pasteImageFromClipboard) {
            Image(systemName: "photo.on.rectangle.angled")
        }
        .buttonStyle(SnapAIIconButtonStyle(size: 26, circular: false))
        .disabled(model.isCapturing)
        .help("粘贴剪贴板图片")
        .accessibilityLabel(SnapAIL10n.string("Paste Image"))
    }
}
