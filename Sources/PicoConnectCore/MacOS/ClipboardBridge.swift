import Foundation
import AppKit

/// Bidirectional macOS clipboard (`NSPasteboard.general`) bridge with echo suppression.
public final class ClipboardBridge: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.pico.connect.clipboard", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var lastChangeCount: Int = 0
    private var lastInjectedText: String?

    public var onLocalClipboardChanged: ((String) -> Void)?

    public init() {
        self.lastChangeCount = NSPasteboard.general.changeCount
    }

    public func start() {
        stop()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500))
        t.setEventHandler { [weak self] in
            self?.pollPasteboard()
        }
        t.resume()
        timer = t
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    public func applyRemoteText(_ text: String) {
        guard !text.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            self?.lastInjectedText = text
            self?.lastChangeCount = pb.changeCount
        }
    }

    private func pollPasteboard() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let pb = NSPasteboard.general
            let count = pb.changeCount
            guard count != self.lastChangeCount else { return }
            self.lastChangeCount = count
            guard let text = pb.string(forType: .string), !text.isEmpty else { return }
            if text == self.lastInjectedText {
                self.lastInjectedText = nil
                return
            }
            self.onLocalClipboardChanged?(text)
        }
    }
}
