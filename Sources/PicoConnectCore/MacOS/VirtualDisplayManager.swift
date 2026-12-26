import Foundation
import CoreGraphics
#if canImport(CGVirtualDisplayBridge)
import CGVirtualDisplayBridge
#endif

/// Manages macOS virtual displays via `CGVirtualDisplayBridge` (replaces Linux KWin/PipeWire/EVDI virtual outputs).
public final class VirtualDisplayManager: @unchecked Sendable {
    private let lock = NSLock()
    private var handles: [CGDirectDisplayID: PicoVirtualDisplayHandle] = [:]
    private var nextSerial: UInt32 = 1001

    public init() {}

    public static var isSupported: Bool {
        PicoVirtualDisplayHandle.isSupported()
    }

    public func activeDisplayIDs() -> Set<CGDirectDisplayID> {
        lock.lock()
        defer { lock.unlock() }
        return Set(handles.keys)
    }

    public func createDisplay(
        name: String? = nil,
        width: Int = 1920,
        height: Int = 1080,
        refreshRate: Double = 60.0,
        hiDPI: Bool = false
    ) -> CGDirectDisplayID? {
        lock.lock()
        let serial = nextSerial
        nextSerial += 1
        let index = handles.count + 1
        lock.unlock()

        let displayName = name ?? "PICO Virtual \(index)"
        guard let handle = PicoVirtualDisplayHandle.create(
            withName: displayName,
            width: UInt(max(640, width)),
            height: UInt(max(480, height)),
            refreshRate: max(30.0, refreshRate),
            hiDPI: hiDPI,
            serialNum: serial
        ) else {
            return nil
        }

        let id = handle.displayID
        guard id != kCGNullDirectDisplay else {
            handle.invalidate()
            return nil
        }

        lock.lock()
        handles[id] = handle
        lock.unlock()
        return id
    }

    @discardableResult
    public func updateResolution(
        displayID: CGDirectDisplayID,
        width: Int,
        height: Int,
        refreshRate: Double = 60.0,
        hiDPI: Bool = false
    ) -> Bool {
        lock.lock()
        let handle = handles[displayID]
        lock.unlock()
        guard let handle else { return false }
        return handle.updateResolutionWidth(
            UInt(max(640, width)),
            height: UInt(max(480, height)),
            refreshRate: max(30.0, refreshRate),
            hiDPI: hiDPI
        )
    }

    @discardableResult
    public func removeDisplay(displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        let handle = handles.removeValue(forKey: displayID)
        lock.unlock()
        guard let handle else { return false }
        handle.invalidate()
        return true
    }

    public func removeAll() {
        lock.lock()
        let all = Array(handles.values)
        handles.removeAll()
        lock.unlock()
        for h in all {
            h.invalidate()
        }
    }

    deinit {
        removeAll()
    }
}
