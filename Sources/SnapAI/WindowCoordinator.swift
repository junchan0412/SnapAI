import AppKit
import SwiftUI
import SnapAILogic

@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    let workspaceInput: QuickInputController
    private let settingsNavigation: SettingsNavigationModel
    private let settingsWindowPinState = SettingsWindowPinState()
    private let onSettingsChange: () -> Void
    private let onPinStateChange: () -> Void
    private let onTryQuickInput: () -> Void
    var onShowDock: (() -> Void)?
    var onInstallMainMenu: (() -> Void)?
    var onReopenHistoryEntry: ((HistoryEntry) -> Void)?
    var onResumeConversation: ((ConversationSession) -> Void)?
    var hotKeyFailuresProvider: () -> [String] = { [] }
    var textCaptureStatusProvider: () -> String = { "就绪" }
    var writeBackStatusProvider: () -> String = { "就绪" }
    var recentAIRequestStatusProvider: () -> String = { "none" }

    private var settingsWindow: NSWindow?
    private var settingsWindowPinned = false
    private var onboardingWindow: NSWindow?

    init(settings: AppSettings,
         onSettingsChange: @escaping () -> Void,
         onPinStateChange: @escaping () -> Void = {},
         onTryQuickInput: @escaping () -> Void = {}) {
        self.settings = settings
        workspaceInput = QuickInputController(model: QuickInputModel(settings: settings))
        settingsNavigation = SettingsNavigationModel(settings: settings)
        self.onSettingsChange = onSettingsChange
        self.onPinStateChange = onPinStateChange
        self.onTryQuickInput = onTryQuickInput
        super.init()
        workspaceInput.onCaptureFinished = { [weak self] in
            self?.settingsWindow?.makeKeyAndOrderFront(nil)
        }
    }

    #if DEBUG || SNAPAI_PREVIEW
    func previewEncryptedSync() {
        settingsNavigation.showEncryptedSync = true
        showSettings(section: .extensions)
    }
    #endif

    var hasOpenMainWindow: Bool {
        [settingsWindow, onboardingWindow].compactMap { $0 }.contains { $0.isVisible || $0.isMiniaturized }
    }

    var selectedSettingsSection: SettingsSection {
        settingsNavigation.selectedSection
    }

    var isSettingsWindowPinned: Bool {
        settingsWindowPinned
    }

    func closeMainWindows() {
        settingsWindow?.close()
        onboardingWindow?.close()
    }

    func openSettings() {
        showSettings(section: settingsNavigation.selectedSection)
    }

    func showHistory(matching criteria: HistoryFilterCriteria) {
        showSettings(section: .history)
        settingsNavigation.history?.criteria = criteria
    }

    func showGeneralSettings(_ group: GeneralSettingsGroup) {
        if group == .context { showSettings(section: .context); return }
        settingsNavigation.generalGroup = group
        showSettings(section: .general)
    }

    func showSettings(section: SettingsSection) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            onShowDock?()
            onInstallMainMenu?()
        }
        settingsNavigation.select(section)
        if let window = settingsWindow {
            if window.contentViewController == nil {
                window.contentViewController = makeSettingsContentController()
            }
            applySettingsWindowPinnedState(to: window)
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(contentViewController: makeSettingsContentController())
        window.title = "SnapAI"
        window.identifier = NSUserInterfaceItemIdentifier("SnapAI.SettingsWindow")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.delegate = self
        window.setContentSize(NSSize(width: 1040, height: 700))
        window.minSize = NSSize(width: 920, height: 620)
        applySettingsWindowPinnedState(to: window)
        window.center()
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    func toggleSettingsWindowPinnedAndShow() {
        setSettingsWindowPinned(!settingsWindowPinned)
        showSettings(section: settingsNavigation.selectedSection)
    }

    func setSettingsWindowPinned(_ pinned: Bool) {
        settingsWindowPinned = pinned
        settingsWindowPinState.isPinned = pinned
        if let settingsWindow {
            applySettingsWindowPinnedState(to: settingsWindow)
            settingsWindow.makeKeyAndOrderFront(nil)
            if pinned {
                settingsWindow.orderFrontRegardless()
            }
        }
        onPinStateChange()
    }

    func showOnboarding() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            onShowDock?()
            onInstallMainMenu?()
        }
        if let window = onboardingWindow {
            if window.contentViewController == nil {
                window.contentViewController = makeOnboardingContentController()
            }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(contentViewController: makeOnboardingContentController())
        window.title = "欢迎使用 SnapAI"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setContentSize(NSSize(width: 660, height: 560))
        window.minSize = NSSize(width: 580, height: 520)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        onboardingWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        guard closedWindow === settingsWindow || closedWindow === onboardingWindow else { return }
        let otherMainWindowOpen = [settingsWindow, onboardingWindow].compactMap { $0 }
            .contains { $0 !== closedWindow && ($0.isVisible || $0.isMiniaturized) }
        if closedWindow === onboardingWindow && !settings.onboardingDone {
            settings.onboardingDone = true
            settings.save()
            onSettingsChange()
        }
        NSApp.setActivationPolicy(otherMainWindowOpen ? .regular : .accessory)
        DispatchQueue.main.async { [weak self, weak closedWindow] in
            guard let self, let closedWindow else { return }
            guard closedWindow === self.settingsWindow || closedWindow === self.onboardingWindow else { return }
            guard !closedWindow.isVisible else { return }
            closedWindow.contentViewController = nil
            if closedWindow === self.settingsWindow { self.settingsNavigation.releaseHistory() }
        }
    }

    private func makeSettingsContentController() -> NSViewController {
        let view = SettingsView(
            settings: settings,
            navigation: settingsNavigation,
            workspaceInput: workspaceInput,
            onChange: onSettingsChange,
            pinState: settingsWindowPinState,
            onPinChange: { [weak self] newValue in
                self?.setSettingsWindowPinned(newValue)
            },
            onReopenHistory: { [weak self] entry in
                self?.onReopenHistoryEntry?(entry)
            },
            onResumeConversation: { [weak self] session in
                self?.onResumeConversation?(session)
            },
            hotKeyFailures: hotKeyFailuresProvider,
            textCaptureStatus: textCaptureStatusProvider,
            writeBackStatus: writeBackStatusProvider,
            recentAIRequestStatus: recentAIRequestStatusProvider
        )
        return NSHostingController(rootView: view)
    }

    private func makeOnboardingContentController() -> NSViewController {
        let view = OnboardingView(settings: settings) { [weak self] in
            guard let self else { return }
            self.settings.onboardingDone = true
            self.settings.save()
            self.showSettings(section: .workspace)
            self.onboardingWindow?.close()
            self.onSettingsChange()
        } openSettings: { [weak self] in
            self?.showSettings(section: .provider)
        } onTryQuickInput: { [weak self] in
            self?.onTryQuickInput()
        }
        return NSHostingController(rootView: view)
    }

    private func applySettingsWindowPinnedState(to window: NSWindow) {
        window.level = settingsWindowPinned ? .floating : .normal
    }
}
