import Foundation
import CoreGraphics
import ApplicationServices

/// Emitted macOS input actions from `InputInjector`, exposed for deterministic unit testing
/// and decoupled from live `CGEvent.post` calls.
public enum InjectedInputAction: Equatable, Sendable {
    case mouseMove(CGPoint)
    case mouseDown(CGMouseButton, CGPoint, clickState: Int64)
    case mouseUp(CGMouseButton, CGPoint, clickState: Int64)
    case mouseDragged(CGMouseButton, CGPoint)
    case scroll(dx: Int32, dy: Int32, pixelUnits: Bool)
    case key(keyCode: CGKeyCode, keyDown: Bool, flags: UInt64)
}

/// Translates PICO Connect desktop input events (`MotionEvent`, `MultiMotionEvent`,
/// `MultipleTouchEvent`, `InputDeviceEvent`) into native macOS `CGEvent` mouse, scroll,
/// and keyboard events.
///
/// Supports two bare-hand interaction modes (switchable live):
/// - **Indirect Trackpad (`trackpad`)**: Ideal for bare hands without awkward raycast aiming.
///   Hover is ignored so hand movement never yanks the cursor; pinch-and-slide glides the cursor
///   relatively with smooth acceleration; quick pinch = left click; double-pinch & drag = left drag;
///   long pinch = right click.
/// - **Direct (`direct`)**: Raycast / gaze-assisted absolute pointing with EMA jitter smoothing
///   and two-stage early pinch-slop locking so pinching never jerks the cursor off small targets.
///
/// Both modes support multi-finger / two-hand gestures:
/// - **Two-finger tap** → instant right click
/// - **Two-finger drag** → smooth macOS pixel scrolling (vertical & horizontal)
/// - **Two-finger pinch in/out** → zoom (`⌘+` / `⌘-`)
/// - **Three-finger swipe** → macOS Spaces (`Ctrl+Left/Right`), Mission Control (`Ctrl+Up`), App Exposé (`Ctrl+Down`)
public final class InputInjector: @unchecked Sendable {
    public static let longPressThresholdSeconds: TimeInterval = 0.450
    public static let doubleTapWindowSeconds: TimeInterval = 0.350
    public static let twoFingerTapMaxSeconds: TimeInterval = 0.350

    // Two-stage pinch slop (matching pico-connect-linux measurements for bare-hand pinch jerk)
    public static let directSlopEarlyFraction: Float = 0.050
    public static let directSlopEarlyDuration: TimeInterval = 0.150
    public static let directSlopFraction: Float = 0.025

    // Trackpad mode slop (slightly tighter so intentional cursor gliding feels instant)
    public static let trackpadSlopEarlyFraction: Float = 0.028
    public static let trackpadSlopEarlyDuration: TimeInterval = 0.100
    public static let trackpadSlopFraction: Float = 0.014

    // Multi-finger thresholds (normalized display fractions)
    public static let pinchZoomStepFraction: Float = 0.045
    public static let threeFingerSwipeThreshold: Float = 0.080

    private enum PressState {
        case directPending(startTime: Date, startX: Float, startY: Float, originPoint: CGPoint, displayID: String)
        case directDragging
        case trackpadPending(startTime: Date, startX: Float, startY: Float, lastX: Float, lastY: Float, displayID: String)
        case trackpadMoving(lastX: Float, lastY: Float, displayID: String)
        case trackpadPendingDrag(startTime: Date, startX: Float, startY: Float, lastX: Float, lastY: Float, displayID: String)
        case trackpadDragging(lastX: Float, lastY: Float, displayID: String)
    }

    private struct MultiTouchState {
        var maxFingers: Int
        var startTime: Date
        var startCentroidX: Float
        var startCentroidY: Float
        var lastCentroidX: Float
        var lastCentroidY: Float
        var lastDistance: Float
        var zoomAccumulator: Float
        var didScrollOrZoom: Bool
        var didThreeFingerSwipe: Bool
    }

    private let lock = NSLock()
    private var displayBounds: [String: CGRect] = [:]
    private var unionDisplayBounds: CGRect = CGDisplayBounds(CGMainDisplayID())

    private var gestureMode: PointerGestureMode
    private var trackpadSensitivity: Double
    private var naturalScroll: Bool

    private var pressState: PressState?
    private var multiTouchState: MultiTouchState?
    private var suppressSinglePointerUntilUp = false

    private var lastCursorPoint: CGPoint = .zero
    private var hasInitializedCursor = false
    private var smoothedDirectPoint: CGPoint?
    private var lastQuickTapTime: Date?
    private var lastQuickTapPoint: CGPoint = .zero
    /// Bit 0 = left-hand A/X held, bit 1 = right-hand A/X held. PICO maps the
    /// controller A/X button to a held right mouse button on the streamed desktop.
    private var axHeldMask: Int32 = 0

    private var loggedFirstInput = false
    private var loggedAccessibilityWarning = false
    private var loggedInputKinds: Set<String> = []
    private var accessibilityChecked = false
    private var accessibilityTrusted = false
    private let traceAllInput = ProcessInfo.processInfo.environment["PICO_INPUT_TRACE"] == "1"

    private let clock: () -> Date
    private let eventSink: ((InjectedInputAction) -> Void)?

    public var onLog: ((String) -> Void)?

    public init(
        gestureMode: PointerGestureMode = .trackpad,
        trackpadSensitivity: Double = 1.5,
        naturalScroll: Bool = true,
        clock: @escaping () -> Date = { Date() },
        eventSink: ((InjectedInputAction) -> Void)? = nil
    ) {
        self.gestureMode = gestureMode
        self.trackpadSensitivity = min(max(0.5, trackpadSensitivity), 3.0)
        self.naturalScroll = naturalScroll
        self.clock = clock
        self.eventSink = eventSink
    }

    public static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    public func updateGestureSettings(mode: PointerGestureMode, sensitivity: Double, naturalScroll: Bool) {
        lock.lock()
        let modeChanged = self.gestureMode != mode
        self.gestureMode = mode
        self.trackpadSensitivity = min(max(0.5, sensitivity), 3.0)
        self.naturalScroll = naturalScroll
        if modeChanged {
            self.pressState = nil
            self.multiTouchState = nil
            self.smoothedDirectPoint = nil
            self.suppressSinglePointerUntilUp = false
        }
        lock.unlock()
        if modeChanged {
            onLog?("[Input] Gesture mode switched to \(mode.rawValue) (sensitivity=\(String(format: "%.1f", sensitivity))x)")
        }
    }

    public func updateDisplayLayout(_ displays: [MacDisplayDescriptor]) {
        lock.lock()
        displayBounds = Dictionary(uniqueKeysWithValues: displays.map { ($0.displayIDString, $0.bounds) })
        if let first = displays.first?.bounds {
            unionDisplayBounds = displays.dropFirst().reduce(first) { $0.union($1.bounds) }
        } else {
            unionDisplayBounds = CGDisplayBounds(CGMainDisplayID())
        }
        lock.unlock()
    }

    /// Test helper to configure display bounds directly without querying live CoreGraphics displays.
    public func setDisplayBoundsForTesting(_ boundsByDisplayID: [String: CGRect], initialCursor: CGPoint? = nil) {
        lock.lock()
        displayBounds = boundsByDisplayID
        if let first = boundsByDisplayID.values.first {
            unionDisplayBounds = boundsByDisplayID.values.dropFirst().reduce(first) { $0.union($1) }
        }
        if let cursor = initialCursor {
            lastCursorPoint = cursor
            hasInitializedCursor = true
        }
        lock.unlock()
    }

    public var currentCursorPoint: CGPoint {
        lock.lock()
        defer { lock.unlock() }
        return lastCursorPoint
    }

    private func ensureCursorInitializedLocked() {
        guard !hasInitializedCursor else { return }
        hasInitializedCursor = true
        if eventSink == nil, let live = CGEvent(source: nil)?.location {
            lastCursorPoint = live
        } else {
            lastCursorPoint = CGPoint(x: unionDisplayBounds.midX, y: unionDisplayBounds.midY)
        }
    }

    private func noteInputReceived(_ summary: String) {
        guard eventSink == nil else { return }
        let kind = String(summary.prefix(while: { $0 != "(" }))
        lock.lock()
        let firstOverall = !loggedFirstInput
        if firstOverall { loggedFirstInput = true }
        let firstOfKind = loggedInputKinds.insert(kind).inserted
        let needsTrustCheck = !accessibilityChecked
        var trusted = accessibilityTrusted
        lock.unlock()

        // AXIsProcessTrusted is an IPC round-trip to tccd. Do not pay for it on
        // every 60-90 Hz pointer event; check once and refresh from the menu UI.
        if needsTrustCheck {
            trusted = Self.hasAccessibilityPermission
            lock.lock()
            accessibilityTrusted = trusted
            accessibilityChecked = true
            let shouldWarn = !trusted && !loggedAccessibilityWarning
            if shouldWarn { loggedAccessibilityWarning = true }
            lock.unlock()
            if shouldWarn {
                onLog?("[Input] WARNING: Accessibility permission is NOT granted — macOS silently drops CGEvent mouse/keyboard input! Grant permission in System Settings > Privacy & Security > Accessibility.")
            }
        }

        if firstOverall {
            onLog?("[Input] Received first remote input: \(summary) (Accessibility=\(trusted))")
        } else if firstOfKind {
            onLog?("[Input] Received \(summary) (Accessibility=\(trusted))")
        } else if traceAllInput {
            onLog?("[Input] \(summary)")
        }
    }

    /// Linux picks the pointer named by `action_index` (falling back to the first),
    /// ignoring additional contacts. PICO's hand ray and controller pointer use this
    /// single-pointer contract; treating extra contacts as macOS trackpad gestures
    /// would swallow cursor movement / primary clicks.
    private static func selectedPointer(for event: MultiMotionEventMessage) -> MultiMotionPointer? {
        if event.actionIndex >= 0 {
            let index = Int(event.actionIndex)
            if event.pointers.indices.contains(index) {
                return event.pointers[index]
            }
        }
        return event.pointers.first
    }

    public func handleControllerButtonEvent(_ event: ControllerButtonEventMessage) {
        noteInputReceived("ControllerButtonEvent(hand=\(event.handSide), active=\(event.active), state=\(event.state), joy=\(event.joystickX),\(event.joystickY))")
        guard event.handSide == 1 || event.handSide == 2 else { return }
        let bit: Int32 = event.handSide == 1 ? 1 : 2
        let pressed = event.active && (event.state & 1) != 0

        var downOrUp: InjectedInputAction?
        lock.lock()
        ensureCursorInitializedLocked()
        let before = axHeldMask
        if pressed {
            axHeldMask |= bit
        } else {
            axHeldMask &= ~bit
        }
        if before == 0 && axHeldMask != 0 {
            downOrUp = .mouseDown(.right, lastCursorPoint, clickState: 1)
        } else if before != 0 && axHeldMask == 0 {
            downOrUp = .mouseUp(.right, lastCursorPoint, clickState: 1)
        }
        lock.unlock()

        if let action = downOrUp {
            emit(action)
        }
    }

    // MARK: - Public Event Entry Points

    public func handleMotionEvent(_ event: MotionEventMessage) {
        noteInputReceived("MotionEvent(display=\(event.displayID), action=\(event.actionEvent))")
        // Scroll actions: Android ACTION_SCROLL (8) or axis 9 (VSCROLL) / 10 (HSCROLL)
        if event.axisValue != 0 && (event.actionEvent == 8 || ((event.actionEvent == 2 || event.actionEvent == 7) && (event.axisType == 9 || event.axisType == 10))) {
            let isHorizontal = event.axisType == 10
            let delta = Int32(clamping: event.axisValue)
            emit(.scroll(dx: isHorizontal ? delta : 0, dy: isHorizontal ? 0 : delta, pixelUnits: false))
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

        if event.actionMasked == 3 { // ACTION_CANCEL
            releaseAllButtons()
            return
        }

        lock.lock()
        let mode = gestureMode
        lock.unlock()

        if mode == .direct {
            // Linux-compatible single-pointer semantics for the hand ray / pointer.
            guard let pointer = Self.selectedPointer(for: event) else {
                if event.actionMasked == 1 || event.actionMasked == 12 {
                    releaseAllButtons()
                }
                return
            }
            handlePointerAction(
                displayID: event.displayID,
                action: event.actionMasked,
                x: pointer.xNorm,
                y: pointer.yNorm,
                buttons: event.buttons
            )
            return
        }

        // Route 2+ pointers or an active multi-touch gesture through the multi-finger engine
        lock.lock()
        let activeMulti = multiTouchState != nil
        lock.unlock()

        if event.pointers.count >= 2 || activeMulti {
            handleMultiFingerGesture(event)
            return
        }

        guard let pointer = event.pointers.first else {
            if event.actionMasked == 1 || event.actionMasked == 12 {
                releaseAllButtons()
            }
            return
        }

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

    public func handleInputDeviceEvent(_ event: InputDeviceEventMessage) {
        noteInputReceived("InputDeviceEvent(type=\(event.type), keycode=\(event.keycode), down=\(event.down))")
        let kind = InputDeviceKind(rawValue: event.type) ?? .none
        switch kind {
        case .mouse:
            if event.keycode == 101, let rel = event.relative {
                let dy = Int32((rel.y != 0 ? rel.y : rel.z).rounded())
                let dx = Int32(rel.x.rounded())
                emit(.scroll(dx: dx, dy: dy, pixelUnits: false))
                return
            }
            if let rel = event.relative, (rel.x != 0 || rel.y != 0 || rel.z != 0) {
                lock.lock()
                ensureCursorInitializedLocked()
                let next = clampToUnionBoundsLocked(CGPoint(
                    x: lastCursorPoint.x + CGFloat(rel.x),
                    y: lastCursorPoint.y + CGFloat(rel.y)
                ))
                lastCursorPoint = next
                lock.unlock()
                emit(.mouseMove(next))
                if rel.z != 0 {
                    emit(.scroll(dx: 0, dy: Int32(rel.z.rounded()), pixelUnits: false))
                }
            }
            if event.keycode > 0 {
                lock.lock()
                ensureCursorInitializedLocked()
                let pt = lastCursorPoint
                lock.unlock()
                switch event.keycode {
                case 1, 272:
                    emit(event.down ? .mouseDown(.left, pt, clickState: 1) : .mouseUp(.left, pt, clickState: 1))
                case 2, 273:
                    emit(event.down ? .mouseDown(.right, pt, clickState: 1) : .mouseUp(.right, pt, clickState: 1))
                case 3, 274:
                    emit(event.down ? .mouseDown(.center, pt, clickState: 1) : .mouseUp(.center, pt, clickState: 1))
                default:
                    break
                }
            }

        case .keyboardApple, .keyboardWindows, .keyboardAndroid, .keyboardUInput:
            if let cgKey = Self.mapToMacCGKeyCode(kind: kind, keycode: event.keycode) {
                emit(.key(keyCode: cgKey, keyDown: event.down, flags: 0))
            }

        case .none:
            break
        }
    }

    public func releaseAllButtons() {
        lock.lock()
        let wasDragging: Bool
        switch pressState {
        case .directDragging, .trackpadDragging:
            wasDragging = true
        default:
            wasDragging = false
        }
        pressState = nil
        multiTouchState = nil
        suppressSinglePointerUntilUp = false
        smoothedDirectPoint = nil
        let wasRightHeld = axHeldMask != 0
        axHeldMask = 0
        ensureCursorInitializedLocked()
        let pt = lastCursorPoint
        lock.unlock()

        if wasDragging {
            emit(.mouseUp(.left, pt, clickState: 1))
        }
        if wasRightHeld {
            emit(.mouseUp(.right, pt, clickState: 1))
        }
    }

    // MARK: - Single-Pointer (Indirect Trackpad & Stabilized Direct)

    private func handlePointerAction(displayID: String, action: Int32, x: Float, y: Float, buttons: Int32) {
        guard x.isFinite, y.isFinite else { return }

        lock.lock()
        if suppressSinglePointerUntilUp {
            if action == 1 || action == 6 || action == 12 || action == 3 {
                suppressSinglePointerUntilUp = false
            }
            lock.unlock()
            return
        }
        let mode = gestureMode
        lock.unlock()

        switch mode {
        case .trackpad:
            handleIndirectTrackpadAction(displayID: displayID, action: action, x: x, y: y, buttons: buttons)
        case .direct:
            handleDirectPointerAction(displayID: displayID, action: action, x: x, y: y, buttons: buttons)
        }
    }

    private func handleIndirectTrackpadAction(displayID: String, action: Int32, x: Float, y: Float, buttons: Int32) {
        let now = clock()
        var actionsToEmit: [InjectedInputAction] = []

        lock.lock()
        ensureCursorInitializedLocked()

        switch action {
        case 7, 9, 10:
            // Hover is intentionally ignored in indirect trackpad mode so relaxed bare-hand
            // movement never yanks the cursor away from the target.
            break

        case 0, 5, 11: // ACTION_DOWN / POINTER_DOWN / BUTTON_PRESS
            if (buttons & 2) != 0 {
                let pt = lastCursorPoint
                actionsToEmit.append(.mouseDown(.right, pt, clickState: 1))
                actionsToEmit.append(.mouseUp(.right, pt, clickState: 1))
            } else if pressState == nil {
                let isSecondPinch = lastQuickTapTime.map { now.timeIntervalSince($0) <= Self.doubleTapWindowSeconds } ?? false
                if isSecondPinch {
                    pressState = .trackpadPendingDrag(startTime: now, startX: x, startY: y, lastX: x, lastY: y, displayID: displayID)
                } else {
                    pressState = .trackpadPending(startTime: now, startX: x, startY: y, lastX: x, lastY: y, displayID: displayID)
                }
            }

        case 2: // ACTION_MOVE
            switch pressState {
            case .trackpadPending(let startTime, let sx, let sy, let lx, let ly, let did):
                let held = now.timeIntervalSince(startTime)
                if Self.beyondSlop(held: held, dx: x - sx, dy: y - sy, trackpad: true) {
                    let next = applyTrackpadDeltaLocked(displayID: did, dxNorm: x - lx, dyNorm: y - ly)
                    pressState = .trackpadMoving(lastX: x, lastY: y, displayID: did)
                    actionsToEmit.append(.mouseMove(next))
                }

            case .trackpadMoving(let lx, let ly, let did):
                let next = applyTrackpadDeltaLocked(displayID: did, dxNorm: x - lx, dyNorm: y - ly)
                pressState = .trackpadMoving(lastX: x, lastY: y, displayID: did)
                actionsToEmit.append(.mouseMove(next))

            case .trackpadPendingDrag(let startTime, let sx, let sy, let lx, let ly, let did):
                let held = now.timeIntervalSince(startTime)
                if Self.beyondSlop(held: held, dx: x - sx, dy: y - sy, trackpad: true) {
                    let origin = lastCursorPoint
                    let next = applyTrackpadDeltaLocked(displayID: did, dxNorm: x - lx, dyNorm: y - ly)
                    pressState = .trackpadDragging(lastX: x, lastY: y, displayID: did)
                    lastQuickTapTime = nil
                    actionsToEmit.append(.mouseDown(.left, origin, clickState: 1))
                    actionsToEmit.append(.mouseDragged(.left, next))
                }

            case .trackpadDragging(let lx, let ly, let did):
                let next = applyTrackpadDeltaLocked(displayID: did, dxNorm: x - lx, dyNorm: y - ly)
                pressState = .trackpadDragging(lastX: x, lastY: y, displayID: did)
                actionsToEmit.append(.mouseDragged(.left, next))

            default:
                break
            }

        case 1, 6, 12: // ACTION_UP / POINTER_UP / BUTTON_RELEASE
            let state = pressState
            pressState = nil
            let pt = lastCursorPoint
            switch state {
            case .trackpadPending(let startTime, _, _, _, _, _):
                let held = now.timeIntervalSince(startTime)
                if held >= Self.longPressThresholdSeconds {
                    lastQuickTapTime = nil
                    actionsToEmit.append(.mouseDown(.right, pt, clickState: 1))
                    actionsToEmit.append(.mouseUp(.right, pt, clickState: 1))
                } else {
                    lastQuickTapTime = now
                    lastQuickTapPoint = pt
                    actionsToEmit.append(.mouseDown(.left, pt, clickState: 1))
                    actionsToEmit.append(.mouseUp(.left, pt, clickState: 1))
                }

            case .trackpadPendingDrag(let startTime, _, _, _, _, _):
                let held = now.timeIntervalSince(startTime)
                lastQuickTapTime = nil
                if held >= Self.longPressThresholdSeconds {
                    actionsToEmit.append(.mouseDown(.right, pt, clickState: 1))
                    actionsToEmit.append(.mouseUp(.right, pt, clickState: 1))
                } else {
                    // Quick second tap -> native macOS double-click (clickState = 2)
                    actionsToEmit.append(.mouseDown(.left, pt, clickState: 2))
                    actionsToEmit.append(.mouseUp(.left, pt, clickState: 2))
                }

            case .trackpadMoving:
                lastQuickTapTime = nil

            case .trackpadDragging:
                lastQuickTapTime = nil
                actionsToEmit.append(.mouseUp(.left, pt, clickState: 1))

            default:
                break
            }

        case 3: // ACTION_CANCEL
            let wasDragging: Bool
            if case .trackpadDragging = pressState { wasDragging = true } else { wasDragging = false }
            pressState = nil
            if wasDragging {
                actionsToEmit.append(.mouseUp(.left, lastCursorPoint, clickState: 1))
            }

        default:
            break
        }

        lock.unlock()
        for act in actionsToEmit {
            emit(act)
        }
    }

    private func handleDirectPointerAction(displayID: String, action: Int32, x: Float, y: Float, buttons: Int32) {
        guard let rawPoint = mapNormalizedPoint(displayID: displayID, x: x, y: y) else {
            return
        }
        let now = clock()
        var actionsToEmit: [InjectedInputAction] = []

        lock.lock()
        hasInitializedCursor = true

        switch action {
        case 0, 5, 11: // ACTION_DOWN / POINTER_DOWN / BUTTON_PRESS
            let pt = smoothDirectPointLocked(rawPoint)
            lastCursorPoint = pt
            if (buttons & 2) != 0 {
                actionsToEmit.append(.mouseDown(.right, pt, clickState: 1))
                actionsToEmit.append(.mouseUp(.right, pt, clickState: 1))
            } else if pressState == nil {
                pressState = .directPending(startTime: now, startX: x, startY: y, originPoint: pt, displayID: displayID)
                actionsToEmit.append(.mouseMove(pt))
            }

        case 2: // ACTION_MOVE
            switch pressState {
            case .directPending(let startTime, let sx, let sy, let originPoint, _):
                let held = now.timeIntervalSince(startTime)
                if Self.beyondSlop(held: held, dx: x - sx, dy: y - sy, trackpad: false) {
                    let pt = smoothDirectPointLocked(rawPoint)
                    lastCursorPoint = pt
                    pressState = .directDragging
                    actionsToEmit.append(.mouseDown(.left, originPoint, clickState: 1))
                    actionsToEmit.append(.mouseDragged(.left, pt))
                }
                // Within slop: keep cursor locked at originPoint to prevent pinch jerk!

            case .directDragging:
                let pt = smoothDirectPointLocked(rawPoint)
                lastCursorPoint = pt
                actionsToEmit.append(.mouseDragged(.left, pt))

            default:
                let pt = smoothDirectPointLocked(rawPoint)
                lastCursorPoint = pt
                actionsToEmit.append(.mouseMove(pt))
            }

        case 1, 6, 12: // ACTION_UP / POINTER_UP / BUTTON_RELEASE
            let state = pressState
            pressState = nil
            switch state {
            case .directPending(let startTime, _, _, let originPoint, _):
                lastCursorPoint = originPoint
                let held = now.timeIntervalSince(startTime)
                if held >= Self.longPressThresholdSeconds {
                    lastQuickTapTime = nil
                    actionsToEmit.append(.mouseDown(.right, originPoint, clickState: 1))
                    actionsToEmit.append(.mouseUp(.right, originPoint, clickState: 1))
                } else {
                    let isDouble = lastQuickTapTime.map {
                        now.timeIntervalSince($0) <= Self.doubleTapWindowSeconds
                            && hypot(originPoint.x - lastQuickTapPoint.x, originPoint.y - lastQuickTapPoint.y) <= 24
                    } ?? false
                    let clickCount: Int64 = isDouble ? 2 : 1
                    lastQuickTapTime = isDouble ? nil : now
                    lastQuickTapPoint = originPoint
                    actionsToEmit.append(.mouseDown(.left, originPoint, clickState: clickCount))
                    actionsToEmit.append(.mouseUp(.left, originPoint, clickState: clickCount))
                }

            case .directDragging:
                let pt = smoothDirectPointLocked(rawPoint)
                lastCursorPoint = pt
                lastQuickTapTime = nil
                actionsToEmit.append(.mouseUp(.left, pt, clickState: 1))

            default:
                break
            }

        case 3: // ACTION_CANCEL
            let wasDragging: Bool
            if case .directDragging = pressState { wasDragging = true } else { wasDragging = false }
            pressState = nil
            smoothedDirectPoint = nil
            if wasDragging {
                actionsToEmit.append(.mouseUp(.left, lastCursorPoint, clickState: 1))
            }

        case 7, 9: // ACTION_HOVER_MOVE / HOVER_ENTER
            let pt = smoothDirectPointLocked(rawPoint)
            lastCursorPoint = pt
            actionsToEmit.append(.mouseMove(pt))

        case 10: // ACTION_HOVER_EXIT
            smoothedDirectPoint = nil

        default:
            break
        }

        lock.unlock()
        for act in actionsToEmit {
            emit(act)
        }
    }

    // MARK: - Multi-Finger / Two-Hand Gestures (Scroll, Pinch-Zoom, Right-Click Tap, Spaces Swipe)

    private func handleMultiFingerGesture(_ event: MultiMotionEventMessage) {
        let now = clock()
        let pointers = event.pointers
        var actionsToEmit: [InjectedInputAction] = []

        lock.lock()
        ensureCursorInitializedLocked()

        // If a single-pointer press was still pending when the 2nd finger arrived,
        // cancel it cleanly so it never fires a stray left-click.
        if let activePress = pressState {
            switch activePress {
            case .directDragging, .trackpadDragging:
                actionsToEmit.append(.mouseUp(.left, lastCursorPoint, clickState: 1))
            default:
                break
            }
            pressState = nil
        }

        let isEnding = event.actionMasked == 1 || event.actionMasked == 12 || pointers.count < 2
        if isEnding {
            if let mt = multiTouchState {
                multiTouchState = nil
                // If only one finger lifted (ACTION_POINTER_UP = 6), suppress the remaining finger
                // until it also lifts so it doesn't accidentally click or drag.
                if event.actionMasked == 6 && pointers.count >= 1 {
                    suppressSinglePointerUntilUp = true
                }
                if mt.maxFingers == 2 && !mt.didScrollOrZoom && !mt.didThreeFingerSwipe {
                    let held = now.timeIntervalSince(mt.startTime)
                    if held <= Self.twoFingerTapMaxSeconds {
                        let pt = lastCursorPoint
                        actionsToEmit.append(.mouseDown(.right, pt, clickState: 1))
                        actionsToEmit.append(.mouseUp(.right, pt, clickState: 1))
                    }
                }
            }
            lock.unlock()
            for act in actionsToEmit { emit(act) }
            return
        }

        // Compute centroid and 2-finger span
        var sumX: Float = 0
        var sumY: Float = 0
        for p in pointers {
            sumX += p.xNorm
            sumY += p.yNorm
        }
        let countF = Float(pointers.count)
        let cx = sumX / countF
        let cy = sumY / countF
        let dist: Float = pointers.count >= 2
            ? hypot(pointers[1].xNorm - pointers[0].xNorm, pointers[1].yNorm - pointers[0].yNorm)
            : 0

        if multiTouchState == nil {
            multiTouchState = MultiTouchState(
                maxFingers: pointers.count,
                startTime: now,
                startCentroidX: cx,
                startCentroidY: cy,
                lastCentroidX: cx,
                lastCentroidY: cy,
                lastDistance: dist,
                zoomAccumulator: 0,
                didScrollOrZoom: false,
                didThreeFingerSwipe: false
            )
            lock.unlock()
            for act in actionsToEmit { emit(act) }
            return
        }

        guard var mt = multiTouchState else {
            lock.unlock()
            return
        }

        if pointers.count > mt.maxFingers {
            mt.maxFingers = pointers.count
            // Reset start reference when upgrading from 2 -> 3 fingers
            mt.startCentroidX = cx
            mt.startCentroidY = cy
            mt.lastCentroidX = cx
            mt.lastCentroidY = cy
            mt.lastDistance = dist
            multiTouchState = mt
            lock.unlock()
            for act in actionsToEmit { emit(act) }
            return
        }

        if event.actionMasked == 2 { // ACTION_MOVE
            if pointers.count >= 3 {
                if !mt.didThreeFingerSwipe {
                    let totalDx = cx - mt.startCentroidX
                    let totalDy = cy - mt.startCentroidY
                    if hypot(totalDx, totalDy) >= Self.threeFingerSwipeThreshold {
                        mt.didThreeFingerSwipe = true
                        let ctrlMask = CGEventFlags.maskControl.rawValue
                        let keyCode: CGKeyCode
                        if abs(totalDx) >= abs(totalDy) {
                            // Swipe right -> previous Space (Ctrl+Left); swipe left -> next Space (Ctrl+Right)
                            keyCode = totalDx > 0 ? 0x7B : 0x7C
                        } else {
                            // Swipe up -> Mission Control (Ctrl+Up); swipe down -> App Exposé (Ctrl+Down)
                            keyCode = totalDy < 0 ? 0x7E : 0x7D
                        }
                        actionsToEmit.append(.key(keyCode: keyCode, keyDown: true, flags: ctrlMask))
                        actionsToEmit.append(.key(keyCode: keyCode, keyDown: false, flags: ctrlMask))
                    }
                }
            } else if pointers.count == 2 {
                let dx = cx - mt.lastCentroidX
                let dy = cy - mt.lastCentroidY
                let dDist = dist - mt.lastDistance
                let centroidMove = hypot(dx, dy)

                if abs(dDist) > centroidMove * 1.35 && abs(dDist) > 0.004 {
                    // Two-finger pinch in / out -> macOS Zoom (⌘+ / ⌘-)
                    mt.zoomAccumulator += dDist
                    let cmdMask = CGEventFlags.maskCommand.rawValue
                    while mt.zoomAccumulator >= Self.pinchZoomStepFraction {
                        mt.zoomAccumulator -= Self.pinchZoomStepFraction
                        mt.didScrollOrZoom = true
                        actionsToEmit.append(.key(keyCode: 0x18, keyDown: true, flags: cmdMask))  // ⌘+
                        actionsToEmit.append(.key(keyCode: 0x18, keyDown: false, flags: cmdMask))
                    }
                    while mt.zoomAccumulator <= -Self.pinchZoomStepFraction {
                        mt.zoomAccumulator += Self.pinchZoomStepFraction
                        mt.didScrollOrZoom = true
                        actionsToEmit.append(.key(keyCode: 0x1B, keyDown: true, flags: cmdMask))  // ⌘-
                        actionsToEmit.append(.key(keyCode: 0x1B, keyDown: false, flags: cmdMask))
                    }
                } else if centroidMove > 0.002 {
                    // Two-finger parallel drag -> smooth macOS pixel scroll
                    let refBounds = displayBounds[event.displayID] ?? displayBounds.values.first ?? unionDisplayBounds
                    let sign: CGFloat = naturalScroll ? 1.0 : -1.0
                    let dxPx = Int32((CGFloat(dx) * refBounds.size.width * 0.9 * sign).rounded())
                    let dyPx = Int32((CGFloat(dy) * refBounds.size.height * 0.9 * sign).rounded())
                    if dxPx != 0 || dyPx != 0 {
                        mt.didScrollOrZoom = true
                        actionsToEmit.append(.scroll(dx: dxPx, dy: dyPx, pixelUnits: true))
                    }
                }
            }
            mt.lastCentroidX = cx
            mt.lastCentroidY = cy
            mt.lastDistance = dist
        }

        multiTouchState = mt
        lock.unlock()

        for act in actionsToEmit {
            emit(act)
        }
    }

    // MARK: - Math Helpers (Slop, Trackpad Acceleration, EMA Smoothing)

    private static func beyondSlop(held: TimeInterval, dx: Float, dy: Float, trackpad: Bool) -> Bool {
        let slop: Float
        if trackpad {
            slop = held < trackpadSlopEarlyDuration ? trackpadSlopEarlyFraction : trackpadSlopFraction
        } else {
            slop = held < directSlopEarlyDuration ? directSlopEarlyFraction : directSlopFraction
        }
        return abs(dx) > slop || abs(dy) > slop
    }

    private func applyTrackpadDeltaLocked(displayID: String, dxNorm: Float, dyNorm: Float) -> CGPoint {
        let refBounds = displayBounds[displayID] ?? displayBounds.values.first ?? unionDisplayBounds
        let mag = Double(hypot(dxNorm, dyNorm))
        // Subtle macOS-style acceleration: precise at low hand speeds, faster when sweeping across screens
        let accel = 1.0 + min(mag * 12.0, 1.4)
        let scale = trackpadSensitivity * accel
        let dxPx = CGFloat(Double(dxNorm) * Double(refBounds.size.width) * scale)
        let dyPx = CGFloat(Double(dyNorm) * Double(refBounds.size.height) * scale)
        let next = clampToUnionBoundsLocked(CGPoint(
            x: lastCursorPoint.x + dxPx,
            y: lastCursorPoint.y + dyPx
        ))
        lastCursorPoint = next
        return next
    }

    private func smoothDirectPointLocked(_ raw: CGPoint) -> CGPoint {
        guard let prev = smoothedDirectPoint else {
            smoothedDirectPoint = raw
            return raw
        }
        let dist = hypot(raw.x - prev.x, raw.y - prev.y)
        // Bypass EMA on large rapid jumps so flicking across the display stays responsive
        if dist > 80.0 {
            smoothedDirectPoint = raw
            return raw
        }
        // Small deadzone (< 1.5pt) removes idle bare-hand tremor completely
        if dist < 1.5 {
            return prev
        }
        let alpha: CGFloat = 0.45
        let next = CGPoint(
            x: prev.x + (raw.x - prev.x) * alpha,
            y: prev.y + (raw.y - prev.y) * alpha
        )
        smoothedDirectPoint = next
        return next
    }

    private func clampToUnionBoundsLocked(_ pt: CGPoint) -> CGPoint {
        let b = unionDisplayBounds
        guard b.width > 0, b.height > 0 else { return pt }
        return CGPoint(
            x: min(max(pt.x, b.minX), b.maxX - 1),
            y: min(max(pt.y, b.minY), b.maxY - 1)
        )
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

    // MARK: - Event Emission

    private func emit(_ action: InjectedInputAction) {
        if let sink = eventSink {
            sink(action)
            return
        }
        switch action {
        case .mouseMove(let pt):
            postMouse(type: .mouseMoved, point: pt, button: .left, clickState: 1)
        case .mouseDown(let btn, let pt, let clickState):
            let evType: CGEventType = btn == .left ? .leftMouseDown : (btn == .right ? .rightMouseDown : .otherMouseDown)
            postMouse(type: evType, point: pt, button: btn, clickState: clickState)
        case .mouseUp(let btn, let pt, let clickState):
            let evType: CGEventType = btn == .left ? .leftMouseUp : (btn == .right ? .rightMouseUp : .otherMouseUp)
            postMouse(type: evType, point: pt, button: btn, clickState: clickState)
        case .mouseDragged(let btn, let pt):
            let evType: CGEventType = btn == .left ? .leftMouseDragged : (btn == .right ? .rightMouseDragged : .otherMouseDragged)
            postMouse(type: evType, point: pt, button: btn, clickState: 1)
        case .scroll(let dx, let dy, let pixelUnits):
            postScroll(dx: dx, dy: dy, pixelUnits: pixelUnits)
        case .key(let keyCode, let keyDown, let flags):
            postKey(keyCode: keyCode, keyDown: keyDown, flags: CGEventFlags(rawValue: flags))
        }
    }

    private func postMouse(type: CGEventType, point: CGPoint, button: CGMouseButton, clickState: Int64) {
        guard let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            return
        }
        if clickState > 1 {
            ev.setIntegerValueField(.mouseEventClickState, value: clickState)
        }
        ev.post(tap: .cghidEventTap)
    }

    private func postScroll(dx: Int32, dy: Int32, pixelUnits: Bool) {
        guard dx != 0 || dy != 0 else { return }
        let units: CGScrollEventUnit = pixelUnits ? .pixel : .line
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else {
            return
        }
        ev.post(tap: .cghidEventTap)
    }

    private func postKey(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags) {
        guard let ev = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else {
            return
        }
        if !flags.isEmpty {
            ev.flags = flags
        }
        ev.post(tap: .cghidEventTap)
    }

    // MARK: - Keyboard Mapping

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
        43: 0x1F, 44: 0x23, 45: 0x0C, 46: 0x0F, 47: 0x01, 48: 0x11, 49: 0x20,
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
