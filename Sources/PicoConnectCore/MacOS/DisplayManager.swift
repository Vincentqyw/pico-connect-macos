import Foundation
import CoreGraphics
import AppKit

/// Represents an active macOS physical or virtual display.
public struct MacDisplayDescriptor: Equatable, Sendable {
    public let cgDisplayID: CGDirectDisplayID
    public let displayIDString: String
    public let name: String
    public let isPrimary: Bool
    public let isVirtual: Bool
    public let bounds: CGRect          // Logical coordinates (points)
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scale: Double
    public let refreshRate: Double

    public func toProtoDisplayInfo() -> DisplayInfo {
        var info = DisplayInfo()
        info.displayID = displayIDString
        info.displayType = isVirtual ? DisplayInfo.typeVirtual : DisplayInfo.typePhysical
        info.displayName = name
        info.refreshRateKhz = Int32((refreshRate * 1000.0).rounded())
        info.isPrimary = isPrimary
        info.connected = true
        info.capturable = true
        info.originX = Float(bounds.origin.x)
        info.originY = Float(bounds.origin.y)
        info.currentResolution = DisplayResolution(
            width: Float(pixelWidth),
            height: Float(pixelHeight),
            scale: scale
        )
        info.supportedResolutions = [
            DisplayResolution(width: Float(pixelWidth), height: Float(pixelHeight), scale: scale),
            DisplayResolution(width: 2560, height: 1440, scale: 1.0),
            DisplayResolution(width: 1920, height: 1080, scale: 1.0),
            DisplayResolution(width: 1280, height: 720, scale: 1.0),
        ]
        return info
    }
}

/// Enumerates and manages macOS displays using CoreGraphics & AppKit.
public final class DisplayManager: @unchecked Sendable {
    private let virtualDisplayManager: VirtualDisplayManager

    public init(virtualDisplayManager: VirtualDisplayManager = VirtualDisplayManager()) {
        self.virtualDisplayManager = virtualDisplayManager
    }

    public func listDisplays() -> [MacDisplayDescriptor] {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        guard displayCount > 0 else { return [] }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount)

        let mainID = CGMainDisplayID()
        let virtualIDs = virtualDisplayManager.activeDisplayIDs()
        let screensByID: [CGDirectDisplayID: NSScreen] = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen in
                guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return nil
                }
                return (CGDirectDisplayID(num.uint32Value), screen)
            }
        )

        var results: [MacDisplayDescriptor] = []
        for (index, id) in displayIDs.enumerated() {
            let bounds = CGDisplayBounds(id)
            let mode = CGDisplayCopyDisplayMode(id)
            let pixelW = mode?.pixelWidth ?? Int(bounds.width)
            let pixelH = mode?.pixelHeight ?? Int(bounds.height)
            let scale = bounds.width > 0 ? Double(pixelW) / Double(bounds.width) : 1.0
            let rawRefresh = mode?.refreshRate ?? 60.0
            let refresh = rawRefresh > 1.0 ? rawRefresh : 60.0
            let isVirtual = virtualIDs.contains(id)
            let screenName = screensByID[id]?.localizedName
                ?? (isVirtual ? "PICO Virtual Display \(index + 1)" : "macOS Display \(index + 1)")

            results.append(
                MacDisplayDescriptor(
                    cgDisplayID: id,
                    displayIDString: String(id),
                    name: screenName,
                    isPrimary: id == mainID,
                    isVirtual: isVirtual,
                    bounds: bounds,
                    pixelWidth: pixelW,
                    pixelHeight: pixelH,
                    scale: max(1.0, scale),
                    refreshRate: refresh
                )
            )
        }
        return results
    }

    public func findDisplay(idString: String) -> MacDisplayDescriptor? {
        let all = listDisplays()
        if let exact = all.first(where: { $0.displayIDString == idString }) {
            return exact
        }
        if idString.isEmpty || idString == "0" {
            return all.first(where: { $0.isPrimary }) ?? all.first
        }
        return nil
    }

    public func addVirtualDisplay(width: Int = 1920, height: Int = 1080, refreshRate: Double = 60.0, hiDPI: Bool = false) -> MacDisplayDescriptor? {
        guard let cgID = virtualDisplayManager.createDisplay(width: width, height: height, refreshRate: refreshRate, hiDPI: hiDPI) else {
            return nil
        }
        // Give WindowServer a brief moment to register the new virtual display in CGGetActiveDisplayList
        Thread.sleep(forTimeInterval: 0.15)
        return findDisplay(idString: String(cgID))
    }

    @discardableResult
    public func removeVirtualDisplay(idString: String) -> Bool {
        guard let raw = UInt32(idString) else { return false }
        return virtualDisplayManager.removeDisplay(displayID: CGDirectDisplayID(raw))
    }

    @discardableResult
    public func setResolution(displayIDString: String, width: Int, height: Int, refreshRate: Double = 60.0) -> Bool {
        guard let raw = UInt32(displayIDString) else { return false }
        let cgID = CGDirectDisplayID(raw)
        if virtualDisplayManager.updateResolution(displayID: cgID, width: width, height: height, refreshRate: refreshRate) {
            return true
        }
        guard let modes = CGDisplayCopyAllDisplayModes(cgID, nil) as? [CGDisplayMode] else {
            return false
        }
        guard let match = modes.first(where: { $0.pixelWidth == width && $0.pixelHeight == height })
            ?? modes.first(where: { $0.width == width && $0.height == height }) else {
            return false
        }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return false }
        CGConfigureDisplayWithDisplayMode(cfg, cgID, match, nil)
        return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
    }

    public func removeAllVirtualDisplays() {
        virtualDisplayManager.removeAll()
    }
}
