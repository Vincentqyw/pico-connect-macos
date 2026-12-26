import Foundation
import CoreGraphics
import ApplicationServices

/// Translates PICO Connect desktop input events (`MotionEvent`, `InputDeviceEvent`)
/// into native macOS `CGEvent` mouse and keyboard events.
///
/// Because macOS advertises `device_os_type = "macOS"`, PICO's `PicoIME` directly sends
/// native macOS Carbon virtual keycodes (`kInputDeviceKeyboardApple`). We also support
/// full translation tables for Windows VK, Android AKEYCODE, and Linux evdev keycodes.
public final class InputInjector: @unchecked Sendable {
    public static let longPressThresholdSeconds: TimeInterval = 0.450
    public static let pressSlopFraction: Float = 0.025

    private enum PressState {
        case pending(startTime: Date, startX: Float, startY: Float, displayID: String)
        case dragging
    }

    private let lock = NSLock()
    private var displayBounds: [String: CGRect] = [:]
    private var pressState: PressState?
    private var lastCursorPoint: CGPoint = .zero
    private var loggedFirstInput = false
    private var loggedAccessibilityWarning = false

    public var onLog: ((String) -> Void)?

    public init() {}

    public static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    public func updateDisplayLayout(_ displays: [MacDisplayDescriptor]) {
        lock.lock()
        displayBounds = Dictionary(uniqueKeysWithValues: displays.map { ($0.displayIDString, $0.bounds) })
        lock.unlock()
    }

    private func noteInputReceived(_ summary: String) {
        let trusted = Self.hasAccessibilityPermission
        var shouldLogFirst = false
        var shouldWarnAccessibility = false
        lock.lock()
        if !loggedFirstInput {
            loggedFirstInput = true
            shouldLogFirst = true
        }
        if !trusted && !loggedAccessibilityWarning {
            loggedAccessibilityWarning = true
            shouldWarnAccessibility = true
        }
        lock.unlock()

        if shouldLogFirst {
            onLog?("[Input] Received first remote input: \(summary) (Accessibility=\(trusted))")
        }
        if shouldWarnAccessibility {
            onLog?("[Input] WARNING: Accessibility permission is NOT granted — macOS silently drops CGEvent mouse/keyboard input! Grant permission in System Settings > Privacy & Security > Accessibility.")
        }
    }

    public func handleMotionEvent(_ event: MotionEventMessage) {
        noteInputReceived("MotionEvent(display=\(event.displayID), action=\(event.actionEvent))")
        // Scroll actions: Android ACTION_SCROLL (8) or axis 9 (VSCROLL) / 10 (HSCROLL)
        if event.axisValue != 0 && (event.actionEvent == 8 || ((event.actionEvent == 2 || event.actionEvent == 7) && (event.axisType == 9 || event.axisType == 10))) {
            let isHorizontal = event.axisType == 10
            let delta = Int32(clamping: event.axisValue)
            postScroll(dx: isHorizontal ? delta : 0, dy: isHorizontal ? 0 : delta)
            return
        }

        handlePointerAction(
            displayID: event.displayID,
            action: event.actionEvent,
            x: event.normalizedX,
            y: event.normalizedY,
            buttons: 0
        )
    }

    public func handleMultiMotionEvent(_ event: MultiMotionEventMessage) {
        noteInputReceived("MultiMotionEvent(display=\(event.displayID), action=\(event.actionMasked), pointers=\(event.pointers.count), buttons=\(event.buttons))")
        guard let pointer = event.pointers.first else { return }
        handlePointerAction(
            displayID: event.displayID,
            action: event.actionMasked,
            x: pointer.xNorm,
            y: pointer.yNorm,
            buttons: event.buttons
        )
    }

    public func handleMultipleTouchEvent(_ event: MultipleTouchEventMessage) {
        noteInputReceived("MultipleTouchEvent(display=\(event.displayID), count=\(event.events.count))")
        for touch in event.events {
            // TouchEvent.eventType: 0=Down, 1=Up, 2=Move, 3=Hover
            let mappedAction: Int32
            switch touch.eventType {
            case 0: mappedAction = 0
            case 1: mappedAction = 1
            case 2: mappedAction = 2
            case 3: mappedAction = 7
            default: continue
            }
            handlePointerAction(
                displayID: event.displayID,
                action: mappedAction,
                x: touch.posX,
                y: touch.posY,
                buttons: 0
            )
        }
    }

    private func handlePointerAction(displayID: String, action: Int32, x: Float, y: Float, buttons: Int32) {
        guard let point = mapNormalizedPoint(displayID: displayID, x: x, y: y) else {
            return
        }
        lastCursorPoint = point

        switch action {
        case 0, 5, 11: // ACTION_DOWN / ACTION_POINTER_DOWN / ACTION_BUTTON_PRESS
            if (buttons & 2) != 0 {
                postMouse(type: .rightMouseDown, point: point, button: .right)
                postMouse(type: .rightMouseUp, point: point, button: .right)
            } else {
                pressState = .pending(startTime: Date(), startX: x, startY: y, displayID: displayID)
                postMouse(type: .mouseMoved, point: point, button: .left)
            }

        case 2: // ACTION_MOVE
            if case .pending(_, let sx, let sy, _) = pressState {
                if abs(x - sx) > Self.pressSlopFraction || abs(y - sy) > Self.pressSlopFraction {
                    pressState = .dragging
                    postMouse(type: .leftMouseDown, point: point, button: .left)
                }
            }
            if case .dragging = pressState {
                postMouse(type: .leftMouseDragged, point: point, button: .left)
            } else {
                postMouse(type: .mouseMoved, point: point, button: .left)
            }

        case 1, 6, 12: // ACTION_UP / ACTION_POINTER_UP / ACTION_BUTTON_RELEASE
            if case .pending(let startTime, _, _, _) = pressState {
                pressState = nil
                let held = Date().timeIntervalSince(startTime)
                if held >= Self.longPressThresholdSeconds {
                    postMouse(type: .rightMouseDown, point: point, button: .right)
                    postMouse(type: .rightMouseUp, point: point, button: .right)
                } else {
                    postMouse(type: .leftMouseDown, point: point, button: .left)
                    postMouse(type: .leftMouseUp, point: point, button: .left)
                }
            } else if case .dragging = pressState {
                pressState = nil
                postMouse(type: .leftMouseUp, point: point, button: .left)
            }

        case 3: // ACTION_CANCEL
            releaseAllButtons()

        case 7, 9: // ACTION_HOVER_MOVE / ACTION_HOVER_ENTER
            postMouse(type: .mouseMoved, point: point, button: .left)

        default:
            break
        }
    }

    public func handleInputDeviceEvent(_ event: InputDeviceEventMessage) {
        noteInputReceived("InputDeviceEvent(type=\(event.type), keycode=\(event.keycode), down=\(event.down))")
        let kind = InputDeviceKind(rawValue: event.type) ?? .none
        switch kind {
        case .mouse:
            if event.keycode == 101, let rel = event.relative {
                // Official PICO wheel event: relative.x = hwheel, relative.y/z = vwheel
                let dy = Int32((rel.y != 0 ? rel.y : rel.z).rounded())
                let dx = Int32(rel.x.rounded())
                postScroll(dx: dx, dy: dy)
                return
            }
            if let rel = event.relative, (rel.x != 0 || rel.y != 0 || rel.z != 0) {
                let next = CGPoint(x: lastCursorPoint.x + CGFloat(rel.x), y: lastCursorPoint.y + CGFloat(rel.y))
                lastCursorPoint = next
                postMouse(type: .mouseMoved, point: next, button: .left)
                if rel.z != 0 {
                    postScroll(dx: 0, dy: Int32(rel.z.rounded()))
                }
            }
            if event.keycode > 0 {
                switch event.keycode {
                case 1, 272:
                    postMouse(type: event.down ? .leftMouseDown : .leftMouseUp, point: lastCursorPoint, button: .left)
                case 2, 273:
                    postMouse(type: event.down ? .rightMouseDown : .rightMouseUp, point: lastCursorPoint, button: .right)
                case 3, 274:
                    postMouse(type: event.down ? .otherMouseDown : .otherMouseUp, point: lastCursorPoint, button: .center)
                default:
                    break
                }
            }

        case .keyboardApple, .keyboardWindows, .keyboardAndroid, .keyboardUInput:
            if let cgKey = Self.mapToMacCGKeyCode(kind: kind, keycode: event.keycode) {
                postKey(keyCode: cgKey, keyDown: event.down)
            }

        case .none:
            break
        }
    }

    public func releaseAllButtons() {
        pressState = nil
        postMouse(type: .leftMouseUp, point: lastCursorPoint, button: .left)
        postMouse(type: .rightMouseUp, point: lastCursorPoint, button: .right)
    }

    public func mapNormalizedPoint(displayID: String, x: Float, y: Float) -> CGPoint? {
        guard x.isFinite, y.isFinite else { return nil }
        let cx = CGFloat(min(max(x, 0), 1))
        let cy = CGFloat(min(max(y, 0), 1))

        lock.lock()
        let rect = displayBounds[displayID] ?? displayBounds.values.first
        lock.unlock()

        let bounds = rect ?? CGDisplayBounds(CGMainDisplayID())
        return CGPoint(
            x: bounds.origin.x + cx * bounds.size.width,
            y: bounds.origin.y + cy * bounds.size.height
        )
    }

    /// Maps PICO Connect keyboard keycodes (Apple Carbon, Windows VK, Android AKEYCODE) to macOS `CGKeyCode`.
    public static func mapToMacCGKeyCode(kind: InputDeviceKind, keycode: Int32) -> CGKeyCode? {
        switch kind {
        case .keyboardApple:
            guard keycode >= 0, keycode <= 0x7F else { return nil }
            return CGKeyCode(keycode)

        case .keyboardWindows:
            return windowsVKToMacCGKeyCode[keycode]

        case .keyboardAndroid:
            return androidToMacCGKeyCode[keycode]

        case .keyboardUInput:
            return evdevToMacCGKeyCode[keycode]

        case .none, .mouse:
            return nil
        }
    }

    private func postMouse(type: CGEventType, point: CGPoint, button: CGMouseButton) {
        guard let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            return
        }
        ev.post(tap: .cghidEventTap)
    }

    private func postScroll(dx: Int32, dy: Int32) {
        guard dx != 0 || dy != 0 else { return }
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else {
            return
        }
        ev.post(tap: .cghidEventTap)
    }

    private func postKey(keyCode: CGKeyCode, keyDown: Bool) {
        guard let ev = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else {
            return
        }
        ev.post(tap: .cghidEventTap)
    }

    // Complete Windows VK -> macOS Carbon CGKeyCode mapping
    private static let windowsVKToMacCGKeyCode: [Int32: CGKeyCode] = [
        0x08: 0x33, // Backspace
        0x09: 0x30, // Tab
        0x0D: 0x24, // Return
        0x14: 0x39, // Caps Lock
        0x1B: 0x35, // Escape
        0x20: 0x31, // Space
        0x21: 0x74, // Page Up
        0x22: 0x79, // Page Down
        0x23: 0x77, // End
        0x24: 0x73, // Home
        0x25: 0x7B, // Left
        0x26: 0x7E, // Up
        0x27: 0x7C, // Right
        0x28: 0x7D, // Down
        0x2E: 0x75, // Forward Delete
        0x30: 0x1D, 0x31: 0x12, 0x32: 0x13, 0x33: 0x14, 0x34: 0x15,
        0x35: 0x17, 0x36: 0x16, 0x37: 0x1A, 0x38: 0x1C, 0x39: 0x19,
        0x41: 0x00, 0x42: 0x0B, 0x43: 0x08, 0x44: 0x02, 0x45: 0x0E,
        0x46: 0x03, 0x47: 0x05, 0x48: 0x04, 0x49: 0x22, 0x4A: 0x26,
        0x4B: 0x28, 0x4C: 0x25, 0x4D: 0x2E, 0x4E: 0x2D, 0x4F: 0x1F,
        0x50: 0x23, 0x51: 0x0C, 0x52: 0x0F, 0x53: 0x01, 0x54: 0x11,
        0x55: 0x20, 0x56: 0x09, 0x57: 0x0D, 0x58: 0x07, 0x59: 0x10, 0x5A: 0x06,
        0x5B: 0x37, 0x5C: 0x36, // L/R Command
        0x70: 0x7A, 0x71: 0x78, 0x72: 0x63, 0x73: 0x76, 0x74: 0x60, 0x75: 0x61,
        0x76: 0x62, 0x77: 0x64, 0x78: 0x65, 0x79: 0x6D, 0x7A: 0x67, 0x7B: 0x6F,
        0xA0: 0x38, 0xA1: 0x3C, // L/R Shift
        0xA2: 0x3B, 0xA3: 0x3E, // L/R Control
        0xA4: 0x3A, 0xA5: 0x3D, // L/R Option
        0xBA: 0x29, 0xBB: 0x18, 0xBC: 0x2B, 0xBD: 0x1B, 0xBE: 0x2F,
        0xBF: 0x2C, 0xC0: 0x32, 0xDB: 0x21, 0xDC: 0x2A, 0xDD: 0x1E, 0xDE: 0x27,
    ]

    private static let androidToMacCGKeyCode: [Int32: CGKeyCode] = [
        7: 0x1D, 8: 0x12, 9: 0x13, 10: 0x14, 11: 0x15,
        12: 0x17, 13: 0x16, 14: 0x1A, 15: 0x1C, 16: 0x19,
        29: 0x00, 30: 0x0B, 31: 0x08, 32: 0x02, 33: 0x0E, 34: 0x03, 35: 0x05,
        36: 0x04, 37: 0x22, 38: 0x26, 39: 0x28, 40: 0x25, 41: 0x2E, 42: 0x2D,
        43: 0x1F, 44: 0x23, 45: 0x0C, 0x46: 0x0F, 0x47: 0x01, 0x48: 0x11, 49: 0x20,
        50: 0x09, 51: 0x0D, 52: 0x07, 53: 0x10, 54: 0x06,
        61: 0x30, 62: 0x31, 66: 0x24, 67: 0x33, 111: 0x35,
    ]

    private static let evdevToMacCGKeyCode: [Int32: CGKeyCode] = [
        1: 0x35, 14: 0x33, 15: 0x30, 28: 0x24, 57: 0x31,
        2: 0x12, 3: 0x13, 4: 0x14, 5: 0x15, 6: 0x17, 7: 0x16, 8: 0x1A, 9: 0x1C, 10: 0x19, 11: 0x1D,
        30: 0x00, 48: 0x0B, 46: 0x08, 32: 0x02, 18: 0x0E, 33: 0x03, 34: 0x05, 35: 0x04,
        23: 0x22, 36: 0x26, 37: 0x28, 38: 0x25, 50: 0x2E, 49: 0x2D, 24: 0x1F, 25: 0x23,
        16: 0x0C, 19: 0x0F, 31: 0x01, 20: 0x11, 22: 0x20, 47: 0x09, 17: 0x0D, 45: 0x07,
        21: 0x10, 44: 0x06,
    ]
}
