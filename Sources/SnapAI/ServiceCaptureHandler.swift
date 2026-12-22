import SnapAILogic
import AppKit

@MainActor
extension AppDelegate {
    func installServicesProvider() {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    @objc(handleSnapAIService:userData:error:)
    func handleSnapAIService(_ pasteboard: NSPasteboard,
                             userData: String?,
                             error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let serviceInvocationTarget = currentCaptureTargetApp()
        let action = actionForAutomation(query: userData)
        guard let action else {
            error.pointee = "请在 SnapAI 的「动作与快捷键」中启用对应名称的动作。" as NSString
            showSettings(section: .actions)
            return
        }
        guard let text = serviceText(from: pasteboard) else {
            triggerCapturedSelection(action: action,
                                     preferredTarget: serviceInvocationTarget,
                                     forceDismissTransientUIBeforeCopy: true)
            return
        }
        previousApp = serviceInvocationTarget
        previousSelectionSnapshot = TextCapture.selectionSnapshot(matching: text,
                                                                   targetApp: serviceInvocationTarget)
        previousCaptureMethod = .service
        recordTextCaptureOutcome(TextCaptureOutcome(text: text,
                                                    method: .service,
                                                    accessibilityAttempted: false,
                                                    clipboardAttempted: false,
                                                    failureReason: nil,
                                                    pasteboardReasonCode: nil,
                                                    clipboardWaitAttempts: 0))
        runQuickInput(text: text,
                      action: action,
                      originalText: text,
                      autoReplaceEnabled: AutomationWriteBackPolicy.capturedSelection(action: action).autoReplaceEnabled,
                      captureMethod: .service,
                      sourceContext: SelectionSourceContext.make(appName: previousApp?.localizedName))
    }

    func serviceText(from pasteboard: NSPasteboard) -> String? {
        ServicePasteboardText.text(from: pasteboard)
    }
}
