import Foundation
import SnapAILogic
import os

/// Vision keeps model caches alive after a request. Use one short-lived copy of
/// our executable, before NSApplication starts, with anonymous pipes only.
enum ImageRecognitionWorker {
    typealias Outcome = SnapAIImageTextRecognition.Outcome
    private static let flag = "--snapai-image-ocr"
    static var isWorker: Bool { CommandLine.arguments.dropFirst().elementsEqual([flag]) }

    static func run() -> Int32 {
        do {
            var image = Data()
            while let chunk = try FileHandle.standardInput.read(upToCount: 64 * 1024), !chunk.isEmpty {
                guard image.count + chunk.count <= SnapAIImagePayload.byteLimit else { return 1 }
                image.append(chunk)
            }
            let outcome = SnapAIImageTextRecognition.recognizeText(in: image)
            try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(outcome))
            return 0
        } catch { return 1 }
    }

    static func recognize(_ image: Data,
                          timeout: TimeInterval = SnapAIImageTextRecognition.defaultTimeout) async -> Outcome {
        guard !Task.isCancelled else { return .cancelled }
        guard timeout > 0 else { return .failed(.timedOut) }
        guard image.count <= SnapAIImagePayload.byteLimit else { return .failed(.invalidImage) }
        guard let executable = Bundle.main.executableURL else {
            return SnapAIImageTextRecognition.recognizeText(in: image, timeout: timeout)
        }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = [flag]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Cancellation can close the reader while a large attachment is being written.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            return SnapAIImageTextRecognition.recognizeText(in: image, timeout: timeout)
        }
        do { try process.run() } catch {
            return SnapAIImageTextRecognition.recognizeText(in: image, timeout: timeout)
        }

        let expired = OSAllocatedUnfairLock(initialState: false)
        let watchdog = Task {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            guard process.isRunning else { return }
            expired.withLock { $0 = true }
            process.terminate()
        }
        defer { watchdog.cancel() }
        let result: Outcome? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let outcome: Outcome?
                    do {
                        try input.fileHandleForWriting.write(contentsOf: image)
                        try input.fileHandleForWriting.close()
                        // The worker writes one complete response and exits. EOF also
                        // handles termination during a write without a run-loop wait.
                        let data = try output.fileHandleForReading.readToEnd() ?? Data()
                        outcome = try JSONDecoder().decode(Outcome.self, from: data)
                    } catch {
                        if process.isRunning { process.terminate() }
                        outcome = nil
                    }
                    continuation.resume(returning: outcome)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        if Task.isCancelled { return .cancelled }
        if expired.withLock({ $0 }) { return .failed(.timedOut) }
        return result ?? .failed(.system(domain: "SnapAI.ImageRecognitionWorker", code: 1))
    }
}
