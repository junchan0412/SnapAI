import AppKit
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import SnapAILogic

/// 快捷输入面板的状态(含图片内容)
@MainActor
final class QuickInputModel: ObservableObject {
    @Published var text: String = ""
    @Published var actionID: String = ""
    @Published private(set) var imageInput = QuickInputImageInput()
    @Published private(set) var imagePreview: NSImage? = nil
    @Published private(set) var imageWarning: String?
    @Published var isCapturing = false
    @Published var isCropping = false
    /// 发送后短暂为 true,用于在发送按钮上显示「已发送」反馈。
    @Published private(set) var didJustSend = false
    /// 通用瞬时状态(如「诊断已复制」),到期自动清除。
    @Published private(set) var transientStatus: String? = nil
    let settings: AppSettings
    var onSubmit: ((String, AIAction, Data?, String) -> Bool)?

    private var sendFeedbackWork: DispatchWorkItem?
    private var transientWork: DispatchWorkItem?
    private var imageRecognitionTask: Task<Void, Never>?
    private let recognizeText: @Sendable (Data) async -> SnapAIImageTextRecognition.Outcome

    var imageData: Data? { imageInput.imageData }
    var imageMimeType: String { imageInput.mimeType }
    var currentAction: AIAction? {
        let enabled = settings.enabledActions
        return enabled.first { $0.id == actionID } ?? enabled.first
    }

    var canSubmit: Bool {
        guard !isCapturing, !didJustSend, !isCropping, currentAction != nil else { return false }
        return imageInput.canSubmit(prompt: text)
    }

    var imageSubmissionDescription: String {
        switch imageInput.mode {
        case .image: return "仅发送原图"
        case .text: return "仅发送识别文字"
        case .imageAndText: return "原图和识别文字"
        }
    }

    init(settings: AppSettings,
         recognizeText: @escaping @Sendable (Data) async -> SnapAIImageTextRecognition.Outcome = {
             await ImageRecognitionWorker.recognize($0)
         }) {
        self.settings = settings
        self.recognizeText = recognizeText
    }

    deinit { imageRecognitionTask?.cancel() }

    /// Never combine an external prompt with a previous attachment or silently change its action.
    func prefill(text incoming: String?, action: AIAction?) throws {
        guard !isCapturing, !isCropping else { throw SnapAIIntentError.draftConflict }
        guard incoming != nil || action != nil else { return }
        if let incoming, incoming.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SnapAIIntentError.emptyInput("预填文本不能为空。打开空白输入框时请省略文本参数。")
        }
        let changesText = incoming.map { $0 != text || imageData != nil } ?? false
        let changesAction = action.map { $0.id != currentAction?.id } ?? false
        if (changesText || changesAction) && (!text.isEmpty || imageData != nil) {
            throw SnapAIIntentError.draftConflict
        }
        if let action { actionID = action.id }
        if let incoming { text = incoming }
    }

    func prefillFromHistory(_ entry: HistoryEntry) throws {
        guard settings.historyContentStorage == .full, let source = entry.reopenSourceText else {
            throw SnapAIIntentError.emptyInput("此记录没有可用的完整原文。")
        }
        let action = settings.enabledActions.first { $0.name == entry.actionName }
        try prefill(text: source, action: action)
        if action == nil { showTransientStatus("原动作不可用，请确认当前动作后再发送。", autoDismiss: 4) }
    }

    func submit() {
        guard !didJustSend, !isCropping else { return }
        guard !isCapturing else {
            showTransientStatus("截图完成后才能发送", autoDismiss: 1.6)
            return
        }
        guard let submission = imageInput.submission(prompt: text) else {
            if imageData != nil && imageInput.mode.requiresRecognition {
                showTransientStatus("请等待文字识别完成，或选择原图发送。", autoDismiss: 2.5)
            }
            return
        }
        guard let act = currentAction else { return }
        if act.usesTranslator && submission.imageData != nil {
            showTransientStatus("请先识别图片并仅发送文字，或改用 AI 翻译。", autoDismiss: 4)
            return
        }
        transientWork?.cancel()
        transientStatus = nil
        guard onSubmit?(submission.text, act, submission.imageData, submission.imageMimeType) == true else {
            if transientStatus == nil { showTransientStatus("已保留草稿") }
            return
        }
        text = ""
        clearImage()
        flashSendConfirmation()
    }

    /// 闪现「已发送」反馈,明确告知用户输入已提交。
    private func flashSendConfirmation() {
        didJustSend = true
        sendFeedbackWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.didJustSend = false }
        sendFeedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }

    /// 展示一条通用瞬时状态(如复制诊断成功),到期自动消失。
    func showTransientStatus(_ text: String, autoDismiss: Double = 1.8) {
        transientWork?.cancel()
        transientStatus = text
        let work = DispatchWorkItem { [weak self] in self?.transientStatus = nil }
        transientWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + autoDismiss, execute: work)
    }

    func clearImage() {
        imageRecognitionTask?.cancel()
        imageRecognitionTask = nil
        imageInput.clear()
        imagePreview = nil
        imageWarning = nil
    }

    func chooseImage() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .webP, .gif]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let payload = SnapAIImagePayload.load(from: url) else {
            showTransientStatus("图片无法读取或过大，请换一张图片。", autoDismiss: 4)
            return
        }
        attachImage(payload)
    }

    func pasteImageFromClipboard() {
        guard let image = NSPasteboard.general
            .readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage else {
            imageWarning = "剪贴板里没有图片。请先复制图片，或点击截图按钮。"
            return
        }
        guard let payload = image.snapAIOptimizedData() else {
            imageWarning = ScreenCaptureFailureDiagnostic(
                reason: .optimizedImageTooLarge,
                permissionGranted: true,
                output: .missing
            ).userMessage
            return
        }
        attachImage(payload)
    }

    func attachImage(_ payload: SnapAIImagePayload) {
        guard let preview = NSImage(data: payload.data) else {
            imageWarning = ScreenCaptureFailureDiagnostic(
                reason: .invalidImage,
                permissionGranted: true,
                output: .missing
            ).userMessage
            return
        }
        imageRecognitionTask?.cancel()
        imageRecognitionTask = nil
        imageInput.attach(data: payload.data, mimeType: payload.mimeType)
        imagePreview = preview
        imageWarning = nil
        if settings.imageOCREnabled { recognizeImageText() }
    }

    func cropImage(_ source: CGImage, selection: CGRect, displaySize: CGSize) -> Bool {
        guard let cropped = ImageCrop.crop(source, selection: selection, displaySize: displaySize),
              let payload = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
                .snapAIOptimizedData() else { return false }
        let mode = imageInput.mode
        attachImage(payload)
        selectImageMode(mode)
        isCropping = false
        return true
    }

    func selectImageMode(_ mode: QuickInputImageMode) {
        imageInput.mode = mode
        if mode.requiresRecognition, imageInput.recognition == .notStarted {
            recognizeImageText()
        }
    }

    func recognizeImageText() {
        guard let data = imageData, let generation = imageInput.beginRecognition() else { return }
        let recognizeText = recognizeText
        imageRecognitionTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            let recognized = await recognizeText(data)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self,
                      self.imageInput.completeRecognition(outcome: recognized, generation: generation) else { return }
                self.imageRecognitionTask = nil
            }
        }
    }
}


/// 管理快捷输入面板
@MainActor
final class QuickInputController: NSObject, NSWindowDelegate {
    private var panel: FloatingPanel?
    let model: QuickInputModel
    private let captureQueue = DispatchQueue(label: "com.snapai.screen-capture", qos: .userInitiated)
    /// 记忆上次面板位置,避免每次都强制居中打断用户习惯的位置。
    private var lastOrigin: NSPoint?

    init(model: QuickInputModel) { self.model = model; super.init() }

    func toggle() {
        if let p = panel, p.isVisible { hide() } else { show() }
    }

    func show() {
        let view = QuickInputView(model: model, onClose: { [weak self] in self?.hide() },
                                  onCapture: { [weak self] mode in self?.captureScreen(mode: mode) },
                                  onHeightChange: { [weak self] height in self?.fitContent(height) })
        let panel: FloatingPanel
        let hosting: NSHostingView<QuickInputView>
        if let existing = self.panel, let existingHosting = existing.contentView as? NSHostingView<QuickInputView> {
            panel = existing
            hosting = existingHosting
            hosting.rootView = view
        } else {
            hosting = NSHostingView(rootView: view)
            hosting.safeAreaRegions = []
            panel = self.panel ?? FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 140))
            panel.contentView = hosting
            panel.minSize = NSSize(width: 500, height: 124)
            panel.delegate = self
            self.panel = panel
        }
        hosting.layoutSubtreeIfNeeded()
        let fittingSize = hosting.fittingSize
        panel.setContentSize(NSSize(width: max(560, fittingSize.width),
                                    height: max(128, fittingSize.height)))
        if let origin = lastOrigin {
            panel.setFrameOrigin(origin)
        } else if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            let origin = NSPoint(x: vf.midX - panel.frame.width / 2, y: vf.midY + 80)
            panel.setFrameOrigin(origin)
        }
        panel.title = "SnapAI 快捷提问"
        FloatingPanelPresentation.present(panel)
        NSApp.activate(ignoringOtherApps: true)
        if let editor = panel.initialFirstResponder {
            panel.makeFirstResponder(editor)
        }
        installEscMonitor()
    }

    private func fitContent(_ height: CGFloat) {
        guard let panel, panel.isVisible, !panel.inLiveResize else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = max(128, ceil(height))
        guard frame.height != panel.frame.height else { return }
        frame.origin.y = top - frame.height
        panel.setFrame(panel.constrainFrameRect(frame, to: panel.screen), display: true)
    }

    // 窗口移动后记忆位置,下次沿用。
    func windowDidMove(_ notification: Notification) {
        lastOrigin = panel?.frame.origin
    }

    func hide() {
        removeEscMonitor()
        FloatingPanelPresentation.dismiss(panel) { [weak self] in
            self?.panel?.releaseContentWhenIdle { [weak self] in
                guard let model = self?.model else { return true }
                return model.text.isEmpty && model.imageData == nil && !model.isCapturing && !model.isCropping
            }
        }
    }

    /// #3 截图:隐藏所有窗口 → 等300ms → 后台运行 screencapture → 重新显示
    var onCaptureFinished: (() -> Void)?

    func captureScreen(mode: ScreenCaptureMode) {
        guard !model.isCapturing else { return }
        model.isCapturing = true
        guard ScreenCapturePermission.isGranted() else {
            finishScreenCapture(.failure(ScreenCaptureFailureDiagnostic.missingPermission()),
                                visibleWindows: [])
            return
        }
        let visible = NSApp.windows.filter { $0.isVisible }
        visible.forEach { $0.orderOut(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.runScreenCapture(mode: mode, visibleWindows: visible)
        }
    }

    private func runScreenCapture(mode: ScreenCaptureMode, visibleWindows: [NSWindow]) {
        let tmpURL = ScreenCaptureTemporaryFile.makeURL()
        captureQueue.async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = mode.arguments(outputURL: tmpURL)
            let timeout = DispatchWorkItem {
                if proc.isRunning {
                    proc.terminate()
                }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + (mode.isInteractive ? 120 : 15), execute: timeout)

            let result = Result<SnapAIImagePayload?, Error> {
                defer { timeout.cancel() }
                try proc.run()
                proc.waitUntilExit()
                let output = ScreenCaptureOutputSnapshot.make(fileURL: tmpURL)
                if mode.wasCancelled(exitStatus: proc.terminationStatus, outputExists: output.exists) {
                    return nil
                }
                guard proc.terminationStatus == 0 else {
                    throw ScreenCaptureFailureDiagnostic(reason: .commandFailed(proc.terminationStatus),
                                                         permissionGranted: true,
                                                         output: output)
                }
                guard output.exists else {
                    throw ScreenCaptureFailureDiagnostic(reason: .outputMissing,
                                                         permissionGranted: true,
                                                         output: output)
                }
                guard (output.byteCount ?? 0) > 0 else {
                    throw ScreenCaptureFailureDiagnostic(reason: .outputEmpty,
                                                         permissionGranted: true,
                                                         output: output)
                }
                let data: Data
                do {
                    data = try Data(contentsOf: tmpURL, options: .mappedIfSafe)
                } catch {
                    throw ScreenCaptureFailureDiagnostic(reason: .unreadableOutput,
                                                         permissionGranted: true,
                                                         output: output)
                }
                guard let payload = SnapAIImagePayload.load(from: data) else {
                    throw ScreenCaptureFailureDiagnostic(reason: Self.imagePayloadFailureReason(data: data),
                                                         permissionGranted: true,
                                                         output: output)
                }
                return payload
            }
            try? FileManager.default.removeItem(at: tmpURL)

            DispatchQueue.main.async { [weak self, result, visibleWindows] in
                self?.finishScreenCapture(result, visibleWindows: visibleWindows)
            }
        }
    }

    private func finishScreenCapture(_ result: Result<SnapAIImagePayload?, Error>, visibleWindows: [NSWindow]) {
        model.isCapturing = false
        visibleWindows.forEach { $0.makeKeyAndOrderFront(nil) }
        switch result {
        case .success(let payload):
            if let payload {
                model.attachImage(payload)
            } else {
                model.showTransientStatus("已取消截图，草稿保持不变。")
            }
        case .failure(let error):
            presentScreenCaptureFailure(error)
        }
        if let onCaptureFinished { onCaptureFinished() } else { show() }
    }

    private nonisolated static func imagePayloadFailureReason(data: Data) -> ScreenCaptureFailureDiagnostic.Reason {
        NSImage(data: data) == nil ? .invalidImage : .optimizedImageTooLarge
    }

    private func presentScreenCaptureFailure(_ error: Error) {
        let diagnostic = error as? ScreenCaptureFailureDiagnostic
            ?? ScreenCaptureFailureDiagnostic(reason: .unreadableOutput,
                                              permissionGranted: ScreenCapturePermission.isGranted(),
                                              output: .missing)
        let alert = NSAlert()
        alert.messageText = "截图失败"
        alert.informativeText = diagnostic.userMessage
        alert.alertStyle = .warning
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "打开屏幕录制设置")
        alert.addButton(withTitle: "复制诊断")

        switch alert.runModal() {
        case .alertSecondButtonReturn:
            openScreenRecordingSettings()
        case .alertThirdButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(diagnostic.shareableText, forType: .string)
            model.showTransientStatus("诊断已复制到剪贴板")
        default:
            break
        }
    }

    private func openScreenRecordingSettings() {
        NSWorkspace.shared.open(SystemPrivacySettings.screenCaptureURL)
    }

    private var escMonitor: Any?
    private func installEscMonitor() {
        removeEscMonitor()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.window === self.panel, !self.model.isCropping else { return event }
            if let editor = self.panel?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            if event.keyCode == 53 { self.hide(); return nil }
            if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "v", !self.model.isCapturing,
               NSPasteboard.general.availableType(from: [.string]) == nil,
               NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil) {
                self.model.pasteImageFromClipboard()
                return nil
            }
            return event
        }
    }
    private func removeEscMonitor() {
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
    }
}


// MARK: - NSImage 扩展

struct SnapAIImagePayload {
    var data: Data
    var mimeType: String

    static let pixelLimit = 1600
    static let byteLimit = 2_500_000

    static func load(from url: URL) -> Self? {
        optimized(CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary))
    }

    static func load(from data: Data) -> Self? {
        optimized(CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary))
    }

    // 对大图先做整数倍降采样，保留至少 1600 像素供最终缩放。
    // 需要旋转、镜像，或解码器忽略采样参数时，改用带方向变换的缩略图。
    private static func optimized(_ source: CGImageSource?) -> Self? {
        guard let source, CGImageSourceGetCount(source) > 0 else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        if let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
           (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
           let width = info[kCGImagePropertyPixelWidth] as? Int,
           let height = info[kCGImagePropertyPixelHeight] as? Int,
           let factor = [8, 4, 2].first(where: { max(width, height) >= pixelLimit * $0 }),
           let reduced = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceSubsampleFactor: factor,
                                                                        kCGImageSourceShouldCache: false] as CFDictionary),
           max(reduced.width, reduced.height) <= pixelLimit * 2 {
            return NSImage(cgImage: reduced, size: NSSize(width: reduced.width, height: reduced.height)).snapAIOptimizedData()
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)).snapAIOptimizedData()
    }
}

extension NSImage {
    /// 转换为适合 API 上传的图片数据,限制像素和字节数,避免请求体过大。
    func snapAIOptimizedData(maxPixel: CGFloat = CGFloat(SnapAIImagePayload.pixelLimit),
                             maxBytes: Int = SnapAIImagePayload.byteLimit,
                             maxEncodedBytes: Int = AIClient.maxEncodedImagePayloadBytes) -> SnapAIImagePayload? {
        for pixelLimit in [maxPixel, 1200, 900, 640] {
            let candidate: SnapAIImagePayload? = autoreleasepool {
                guard let resized = snapAIResized(maxPixel: pixelLimit) else { return nil }
                if let png = resized.snapAIImageData(type: .png),
                   png.count <= maxBytes,
                   Self.snapAIEncodedPayloadFits(data: png,
                                                 mimeType: "image/png",
                                                 maxEncodedBytes: maxEncodedBytes) {
                    return SnapAIImagePayload(data: png, mimeType: "image/png")
                }
                for quality in [0.82, 0.68, 0.52, 0.42] {
                    if let jpeg = resized.snapAIImageData(type: .jpeg, compression: quality),
                       jpeg.count <= maxBytes,
                       Self.snapAIEncodedPayloadFits(data: jpeg,
                                                     mimeType: "image/jpeg",
                                                     maxEncodedBytes: maxEncodedBytes) {
                        return SnapAIImagePayload(data: jpeg, mimeType: "image/jpeg")
                    }
                }
                return nil
            }
            if let candidate { return candidate }
        }
        return autoreleasepool {
            guard let fallback = snapAIResized(maxPixel: 640)?
                .snapAIImageData(type: .jpeg, compression: 0.36) else { return nil }
            guard fallback.count <= maxBytes,
                  Self.snapAIEncodedPayloadFits(data: fallback,
                                                mimeType: "image/jpeg",
                                                maxEncodedBytes: maxEncodedBytes) else {
                return nil
            }
            return SnapAIImagePayload(data: fallback, mimeType: "image/jpeg")
        }
    }

    private static func snapAIEncodedPayloadFits(data: Data,
                                                 mimeType: String,
                                                 maxEncodedBytes: Int) -> Bool {
        AIClient.encodedImagePayloadByteCount(dataByteCount: data.count,
                                              mimeType: mimeType) <= maxEncodedBytes
    }

    private func snapAIResized(maxPixel: CGFloat) -> NSImage? {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let largest = max(width, height)
        let scale = largest > maxPixel ? maxPixel / largest : 1
        let targetSize = NSSize(width: max(1, floor(width * scale)),
                                height: max(1, floor(height * scale)))
        guard let context = CGContext(data: nil, width: Int(targetSize.width), height: Int(targetSize.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(origin: .zero, size: targetSize))
        guard let resized = context.makeImage() else { return nil }
        return NSImage(cgImage: resized, size: targetSize)
    }

    private func snapAIImageData(type: NSBitmapImageRep.FileType,
                                 compression: Double = 0.8) -> Data? {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        var properties: [NSBitmapImageRep.PropertyKey: Any] = [:]
        if type == .jpeg {
            properties[.compressionFactor] = compression
        }
        return rep.representation(using: type, properties: properties)
    }
}
