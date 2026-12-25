import AppKit
import NaturalLanguage
import SnapAILogic
import SwiftUI
import Translation

@available(macOS 15.0, *)
@MainActor
final class AppleTranslation {
    private var panel: NSPanel?
    private var continuation: CheckedContinuation<String, Error>?

    func translate(_ text: String, target: TargetLanguage) async throws -> String {
        guard let code = target.code(for: .apple) else { throw ConversationFailure("请选择目标语言。") }
        let destination = Locale.Language(identifier: code)
        let source = NLLanguageRecognizer.dominantLanguage(for: text).map { Locale.Language(identifier: $0.rawValue) }
        if let source, source.languageCode == destination.languageCode,
           code != "zh-Hans" || source.script == destination.script { return text }
        // Installed pairs can run without opening a window, including in Shortcuts.
        if #available(macOS 26.0, *), let source,
           await LanguageAvailability().status(from: source, to: destination) == .installed {
            try Task.checkCancellation()
            let session = TranslationSession(installedSource: source, target: destination)
            return try await session.translate(text).targetText
        }
        // The system needs a live SwiftUI host for language selection and downloads.
        // Automation runs independently of the floating result panel.
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 98),
                                    styleMask: [.titled], backing: .buffered, defer: false)
                self.panel = panel
                panel.title = "Apple 翻译"
                panel.isReleasedWhenClosed = false
                panel.hidesOnDeactivate = false
                panel.level = .floating
                let view = HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("正在翻译为\(target.rawValue)…")
                    Spacer()
                    Button("取消") { [weak self] in self?.finish(.failure(CancellationError())) }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(20)
                .frame(width: 320, height: 98)
                .translationTask(source: nil, target: destination) { [weak self] session in
                    do {
                        let response = try await session.translate(text)
                        self?.finish(.success(response.targetText))
                    } catch {
                        self?.finish(.failure(error))
                    }
                }
                panel.contentView = NSHostingView(rootView: view)
                panel.center()
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        panel?.close()
        panel = nil
        continuation.resume(with: result)
    }
}
