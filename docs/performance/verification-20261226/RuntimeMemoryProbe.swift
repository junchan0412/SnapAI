import AppKit
import Foundation
import SnapAILogic

@main struct Probe {
  @MainActor static func sample(_ phase: String) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    precondition(status == KERN_SUCCESS)
    #if AFTER
      if phase == "worker" {
        guard let log = ProcessInfo.processInfo.environment["SNAPAI_PROBE_WORKER_LOG"] else { return }
        let target = URL(fileURLWithPath: log)
        try! Data("worker \(info.phys_footprint) \(info.ledger_phys_footprint_peak)\n".utf8).write(to: target)
        return
      }
    #endif
    print(phase, info.phys_footprint, info.ledger_phys_footprint_peak)
    fflush(stdout)
  }
  @MainActor static func main() {
    #if AFTER
      if ImageRecognitionWorker.isWorker {
        let status = ImageRecognitionWorker.run()
        sample("worker")
        exit(status)
      }
    #endif
    let app = NSApplication.shared
    let root = URL(fileURLWithPath: CommandLine.arguments[1])
    let token = UUID().uuidString
    let s = AppSettings()
    s.persistenceDefaults = UserDefaults(suiteName: "com.snapai.release-smoke." + token)!
    s.persistenceHistoryStore = HistoryStore(url: root.appendingPathComponent("test.sqlite"))
    s.providers = []
    s.iCloudSyncEnabled = false
    s.onboardingDone = true
    s.resultPanelDismissMode = .alwaysKeep
    s.imageOCREnabled = false
    s.typewriterSpeed = .off
    s.actions = [AIAction(name: "Probe", prompt: "{{text}}", saveHistory: false)]
    let host = AppDelegate(settings: s, launchSmokeDirectory: root, launchSmokeToken: token)
    app.delegate = host
    Task { @MainActor in
      func pause(_ ms: Int = 500) async {
        try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
      }
      await pause()
      sample("idle")
      if CommandLine.arguments[2] == "image" {
        let url = root.deletingLastPathComponent().appendingPathComponent("input.png")
        for i in 1...5 {
          let p = autoreleasepool { () -> SnapAIImagePayload in
            #if AFTER
              return SnapAIImagePayload.load(from: url)!
            #else
              return NSImage(contentsOf: url)!.snapAIOptimizedData()!
            #endif
          }
          host.quickInputModel.attachImage(p)
          await pause(120)
          sample("attach-" + String(i))
          print("bytes", p.data.count)
          if i == 5 {
            let start = ContinuousClock.now
            #if AFTER
              let result = await ImageRecognitionWorker.recognize(p.data)
            #else
              let result = SnapAIImageTextRecognition.recognizeText(in: p.data)
            #endif
            print("elapsed", start.duration(to: .now))
            guard case .recognized(let text) = result else { fatalError("OCR") }
            print(
              "ocr", text.text.split(separator: "\n").count, text.text.contains("memory fixture"))
            sample("ocr")
          }
          host.quickInputModel.clearImage()
          await pause(200)
          sample("clear-" + String(i))
        }
      } else {
        for i in 1...5 {
          host.quickInput.show()
          await pause(350)
          sample("quick-" + String(i))
          host.quickInput.hide()
          await pause(300)
        }
        let vm: ResultViewModel = host.resultVM
        vm.action = s.actions[0]
        vm.sourceText = "test"
        vm.isStreaming = CommandLine.arguments[2] == "stream"
        host.panelController.show()
        await pause()
        sample("result")
        for i in 1...200 {
          let block =
            "## Chapter " + String(i)
            + "\n\n固定的中文段落 **重点** with inline code \u{60}answer\u{60} and a short test sentence.\n\n"
          if let delta = vm.streamingCoordinator.appendContentToken(block, extractsThinkTags: false)
          {
            vm.outputState.append(delta)
          }
          if i % 10 == 0 {
            vm.outputState.flush()
            await pause(40)
          }
        }
        _ = vm.streamingCoordinator.finish()
        vm.outputState.flush()
        vm.isStreaming = false
        await pause(1500)
        precondition(vm.completeText == vm.output && vm.output.contains("Chapter 200"))
        sample("long")
        host.panelController.hide()
        await pause(600)
        sample("closed")
        await pause(12000)
        sample("rest")
        host.panelController.show()
        await pause()
        precondition(vm.output.contains("Chapter 200"))
        sample("reopen")
        host.panelController.hide()
      }
      await pause(1000)
      sample("end")
      app.terminate(nil)
    }
    withExtendedLifetime(host) { app.run() }
  }
}
