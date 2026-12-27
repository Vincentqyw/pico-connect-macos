import Foundation
import CoreGraphics
import PicoConnectCore

// Standalone zero-dependency test runner for CommandLineTools-only macOS machines
// (where XCTest.framework is not bundled). Mirrors all XCTest suites in Tests/PicoConnectTests/.
var passed = 0
var failed = 0

func expect(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if !condition {
        fputs("    Assertion failed (\(file):\(line)): \(message)\n", stderr)
        failed += 1
    }
}

func runTest(_ name: String, _ body: () throws -> Void) {
    let before = failed
    do {
        try body()
    } catch {
        fputs("    Threw unexpected error: \(error)\n", stderr)
        failed += 1
    }
    if failed == before {
        passed += 1
        print("  [PASS] \(name)")
    } else {
        print("  [FAIL] \(name)")
    }
}

print("Running pico-connect-macos self-test suite...")

runTest("ProtoWire.BroadcastMessageRoundtrip") {
    let msg = BroadcastMessage(password: UDPBroadcastDiscovery.discoveryPassword, id: "xre_1234abcd", port: 56137)
    expect(try BroadcastMessage.decode(from: msg.encode()) == msg, "BroadcastMessage roundtrip mismatch")
}

runTest("ProtoWire.ConnectPeerServiceReqRoundtrip") {
    let req = ConnectPeerServiceReq(
        deviceInfo: PeerDeviceInfo(
            deviceID: "xre_deadbeef", deviceName: "MacBook Pro", deviceOSType: "macOS", deviceVersion: "15.2"
        ),
        serviceInfo: ServiceInfo(serviceID: "xre_12345678"),
        connectionID: "conn-001",
        telemetryTraceID: "trace-001"
    )
    expect(try ConnectPeerServiceReq.decode(from: req.encode()) == req, "ConnectPeerServiceReq roundtrip mismatch")
}

runTest("ProtoWire.DisplayListRoundtrip") {
    var d = DisplayInfo()
    d.displayID = "1"
    d.displayType = DisplayInfo.typePhysical
    d.displayName = "Built-in Retina Display"
    d.refreshRateKhz = 120_000
    d.isPrimary = true
    d.connected = true
    d.capturable = true
    d.currentResolution = DisplayResolution(width: 3024, height: 1964, scale: 2.0)
    let list = UpdateDisplayLayoutEvent(displays: [d])
    expect(try UpdateDisplayLayoutEvent.decode(from: list.encode()) == list, "UpdateDisplayLayoutEvent roundtrip mismatch")
}

runTest("ProtoWire.NegativeInt32AndUnknownFieldSkip") {
    let resp = SimpleResultResponse(requestID: "req-1", result: Reason(resultCode: -42, descriptionText: "Denied"))
    var raw = resp.encode()
    var extra = ProtoWriter()
    extra.writeUInt64(field: 99, 123456789)
    raw.append(extra.data)
    let decoded = try SimpleResultResponse.decode(from: raw)
    expect(decoded.requestID == "req-1" && decoded.result?.resultCode == -42, "Negative/unknown field decode failed")
}

runTest("Framing.IncrementalDecode") {
    let p1 = try PacketFraming.encode(channel: 0, payload: Data("hello".utf8))
    let p2 = try PacketFraming.encode(channel: 3, payload: Data([0xAA, 0xBB, 0xCC]))
    var combined = p1
    combined.append(p2)
    let dec = PacketDecoder()
    var out: [TransportPacket] = []
    var idx = 0
    while idx < combined.count {
        let end = min(idx + 2, combined.count)
        dec.push(combined.subdata(in: idx..<end))
        while let pkt = try dec.decodeNext() { out.append(pkt) }
        idx = end
    }
    expect(out.count == 2 && out[0].channel == 0 && out[1].channel == 3, "Incremental framing decode failed")
}

runTest("Framing.PRC1ReconnectHelloRoundtrip") {
    let token: UInt64 = 0x1122_3344_5566_7788
    let frame = PacketFraming.encodeReconnectHello(token: token)
    expect(frame.count == 17 && frame[0] == 0xFE, "PRC1 frame size/channel mismatch")
    expect(try PacketFraming.parseReconnectHelloFrame(frame) == token, "PRC1 token mismatch")
}

runTest("RpcWire.AllKindsRoundtrip") {
    let cases: [RpcPacket] = [
        .raw(Data([1, 2, 3])),
        .notify(cmdID: 202, body: Data("evt".utf8)),
        .request(RpcRequest(cmdID: 101, requestID: 7, body: Data([9, 8]))),
        .response(RpcResponse(requestID: 7, errorCode: 0, body: Data([4, 5]))),
    ]
    for c in cases {
        expect(try RpcPacket.decode(c.encode()) == c, "RpcPacket roundtrip mismatch")
    }
}

runTest("DynamicPacket.Modern60BAndLegacy48BAndExtension") {
    let header = PicoDynamicHeader(frameIndex: 42, timestampNs: 1_000_000_000, statEncodeStart: 0, statEncodeFinish: 0)
    let annexB = Data([0x00, 0x00, 0x00, 0x01, 0x65, 0x88])
    let modern = header.encodeModern(payload: annexB)
    expect(modern.count == 60 + annexB.count, "Modern header size mismatch")
    let legacy = header.encodeLegacy(payload: annexB)
    expect(legacy.count == 48 + annexB.count, "Legacy header size mismatch")
    let ext = PicoDynamicHeader.encodeDynamicExtension(frameIndex: 99, extensions: [(1, Data([0xDE, 0xAD]))], payload: annexB)
    expect(ext.count == 13 + annexB.count, "Extension packet size mismatch")
    expect(PicoDynamicHeader.isKeyframeRequest(Data([0xBD, 0x01])), "Keyframe request detection failed")
}

runTest("InputAndConfig.KeycodeAndCoordinateAndConfigPersistence") {
    expect(HeadsetModel.identify(productName: "A9210", deviceName: "PICO 4 Ultra") == .pico4Ultra, "Headset identify failed")
    expect(InputInjector.mapToMacCGKeyCode(kind: .keyboardApple, keycode: 0x24) == 0x24, "Apple keycode map failed")
    expect(InputInjector.mapToMacCGKeyCode(kind: .keyboardWindows, keycode: 0x41) == 0x00, "Windows VK map failed")
    expect(InputInjector.mapToMacCGKeyCode(kind: .keyboardAndroid, keycode: 29) == 0x00, "Android keycode map failed")
    expect(InputInjector.mapToMacCGKeyCode(kind: .keyboardUInput, keycode: 30) == 0x00, "evdev keycode map failed")

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pico-cfg-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = ServerConfig(hostName: "TestMac", tcpPort: 56137, codec: .hevc, fps: 72, bitrateKbps: 120_000, unlockHighBitrate: false)
    expect(cfg.clampedBitrateKbps == 60_000, "Bitrate clamp failed")
    try cfg.save(to: tmp)
    expect(ServerConfig.load(from: tmp) == cfg, "Config save/load roundtrip failed")
}

runTest("SessionEndToEnd.HandshakeAndSwitchChannelAndSteamVRProbe") {
    let (serverTransport, hmd) = InMemoryPeerTransport.makePair()
    let doneSem = DispatchSemaphore(value: 0)
    var gotResetPerm = false
    var gotApplyPermOK = false
    var gotSteamVRUnsupported = false

    let serverSession = PeerSession(
        config: ServerConfig(hostName: "TestMac", enableClipboardSync: false, enableAudioStreaming: false),
        connection: serverTransport,
        displayManager: DisplayManager()
    )
    serverSession.start(initiateHandshake: false)

    let hmdSwitch: UInt8 = 5
    var srvSwitch: UInt8 = 1

    hmd.onPacket = { packet in
        if packet.channel == TransportConstants.channelRPCMain, let rpc = try? RpcPacket.decode(packet.payload) {
            switch rpc {
            case .response(let resp):
                if let connectResp = try? ConnectPeerServiceResp.decode(from: resp.body),
                   connectResp.deviceInfo != nil {
                    let alloc = AllocateSwitchChannelEvent(switchType: "PICOConnect", channelID: Int32(hmdSwitch))
                    let ev = EventMessage(eventType: PicoEventType.allocateSwitchChannel, contents: alloc.encode())
                    let req = RpcRequest(cmdID: Channel0CmdID.processServiceRequest, requestID: 2, body: ev.encode())
                    hmd.sendControl(channel: 0, payload: RpcPacket.encodeRequest(req))
                }
            case .request(let req) where req.cmdID == Channel0CmdID.processServiceRequest:
                if let ev = try? EventMessage.decode(from: req.body),
                   let alloc = try? AllocateSwitchChannelEvent.decode(from: ev.contents) {
                    srvSwitch = UInt8(alloc.channelID)
                }
                hmd.sendControl(channel: 0, payload: RpcPacket.encodeResponse(RpcResponse(requestID: req.requestID, errorCode: 0)))
            default:
                break
            }
        } else if packet.channel == hmdSwitch, let ev = try? EventMessage.decode(from: packet.payload) {
            switch ev.eventType {
            case PicoEventType.resetConnectPermission:
                if let r = try? ResetConnectPermissionEvent.decode(from: ev.contents),
                   r.reason?.resultCode == 0x1000_03FD,
                   r.stateType == 1 {
                    gotResetPerm = true
                }
                let permReq = ApplyConnectPermissionRequest(
                    deviceInfo: PeerDeviceInfo(deviceID: "pico_hmd_01", deviceName: "swan", deviceOSType: "Android", deviceVersion: "14")
                )
                hmd.sendControl(channel: srvSwitch, payload: EventMessage(eventType: PicoEventType.applyConnectPermissionRequest, contents: permReq.encode()).encode())
                hmd.sendControl(channel: srvSwitch, payload: EventMessage(eventType: PicoEventType.getSteamVRStateRequest, contents: SimpleRequestID(requestID: "v1").encode()).encode())
            case PicoEventType.applyConnectPermissionResponse:
                if let r = try? ApplyConnectPermissionResponse.decode(from: ev.contents),
                   r.result?.resultCode == 0,
                   r.appInfo?.appVersionCode == 10,
                   !r.configJsonString.isEmpty {
                    gotApplyPermOK = true
                }
            case PicoEventType.getSteamVRStateResponse:
                if let r = try? GetSteamVRStateResponse.decode(from: ev.contents),
                   r.result?.resultCode == -1 {
                    gotSteamVRUnsupported = true
                    doneSem.signal()
                }
            default:
                break
            }
        }
    }

    let connectReq = ConnectPeerServiceReq(
        deviceInfo: PeerDeviceInfo(deviceID: "pico_hmd_01", deviceName: "swan", deviceOSType: "Android", deviceVersion: "14"),
        serviceInfo: ServiceInfo(serviceID: "hmd_12345678", serviceType: 0),
        connectionID: "loopback-1"
    )
    hmd.sendControl(channel: 0, payload: RpcPacket.encodeRequest(RpcRequest(cmdID: Channel0CmdID.connectPeerService, requestID: 1, body: connectReq.encode())))

    expect(doneSem.wait(timeout: .now() + 5) == .success, "End-to-end handshake timed out")
    expect(gotResetPerm, "Missing ResetConnectPermissionEvent(0x100003FD)")
    expect(gotApplyPermOK, "Missing ApplyConnectPermissionResponse(0)")
    expect(gotSteamVRUnsupported, "Missing GetSteamVRStateResponse(-1)")

    hmd.close()
    serverSession.stop()
}

func makeMotion(_ action: Int32, _ x: Float, _ y: Float) -> MotionEventMessage {
    var m = MotionEventMessage()
    m.displayID = "1"
    m.actionEvent = action
    m.normalizedX = x
    m.normalizedY = y
    return m
}

runTest("Input.IndirectTrackpadMoveClickDoublePinchDragAndRightClick") {
    var now = Date(timeIntervalSince1970: 1_000)
    var events: [InjectedInputAction] = []
    let injector = InputInjector(
        gestureMode: .trackpad,
        trackpadSensitivity: 1.0,
        naturalScroll: true,
        clock: { now },
        eventSink: { events.append($0) }
    )
    injector.setDisplayBoundsForTesting(["1": CGRect(x: 0, y: 0, width: 1000, height: 1000)], initialCursor: CGPoint(x: 500, y: 500))

    // 1. Hover in indirect trackpad mode must NOT jump the cursor
    injector.handleMotionEvent(makeMotion(7, 0.1, 0.1))
    expect(events.isEmpty, "Hover should be ignored in trackpad mode, got \(events)")
    expect(injector.currentCursorPoint == CGPoint(x: 500, y: 500), "Cursor moved on hover")

    // 2. Pinch + slide moves cursor relatively WITHOUT pressing left button
    injector.handleMotionEvent(makeMotion(0, 0.2, 0.2))
    now = now.addingTimeInterval(0.12)
    injector.handleMotionEvent(makeMotion(2, 0.25, 0.22))
    now = now.addingTimeInterval(0.05)
    injector.handleMotionEvent(makeMotion(1, 0.25, 0.22))
    expect(events.count == 1, "Expected 1 relative mouseMove, got \(events)")
    if case .some(.mouseMove(let pt)) = events.first {
        expect(pt.x > 540 && pt.y > 515, "Relative move delta too small: \(pt)")
    } else {
        expect(false, "Expected mouseMove, got \(events)")
    }

    // 3. Quick pinch tap -> left click; quick 2nd pinch + move -> left drag!
    events.removeAll()
    now = now.addingTimeInterval(0.5)
    injector.handleMotionEvent(makeMotion(0, 0.5, 0.5))
    now = now.addingTimeInterval(0.08)
    injector.handleMotionEvent(makeMotion(1, 0.502, 0.502))
    expect(events.count == 2, "Quick tap should emit left down+up, got \(events)")
    if case .mouseDown(.left, _, let cs) = events[0] {
        expect(cs == 1, "First tap clickState should be 1")
    } else {
        expect(false, "Expected left mouseDown")
    }

    // Second pinch within 350ms + slide -> leftMouseDown + leftMouseDragged + leftMouseUp
    events.removeAll()
    now = now.addingTimeInterval(0.15)
    injector.handleMotionEvent(makeMotion(0, 0.5, 0.5))
    now = now.addingTimeInterval(0.12)
    injector.handleMotionEvent(makeMotion(2, 0.56, 0.50))
    now = now.addingTimeInterval(0.10)
    injector.handleMotionEvent(makeMotion(1, 0.56, 0.50))
    expect(events.count == 3, "Double-pinch drag should emit down, dragged, up; got \(events)")
    if events.count == 3 {
        if case .mouseDown(.left, _, _) = events[0],
           case .mouseDragged(.left, _) = events[1],
           case .mouseUp(.left, _, _) = events[2] {
            // ok
        } else {
            expect(false, "Unexpected drag sequence: \(events)")
        }
    }

    // 4. Long pinch (>= 450ms stationary) -> right click
    events.removeAll()
    now = now.addingTimeInterval(0.5)
    injector.handleMotionEvent(makeMotion(0, 0.5, 0.5))
    now = now.addingTimeInterval(0.50)
    injector.handleMotionEvent(makeMotion(1, 0.503, 0.503))
    expect(events.count == 2, "Long pinch should emit right down+up, got \(events)")
    if case .some(.mouseDown(.right, _, _)) = events.first {
        // ok
    } else {
        expect(false, "Expected right click on long pinch, got \(events)")
    }
}

runTest("Input.DirectModeEarlyPinchSlopLock") {
    var now = Date(timeIntervalSince1970: 2_000)
    var events: [InjectedInputAction] = []
    let injector = InputInjector(
        gestureMode: .direct,
        clock: { now },
        eventSink: { events.append($0) }
    )
    injector.setDisplayBoundsForTesting(["1": CGRect(x: 0, y: 0, width: 1000, height: 1000)])

    // Early pinch jerk of 4% within 100ms stays locked at origin (500, 500) and fires a clean left click
    injector.handleMotionEvent(makeMotion(0, 0.50, 0.50))
    now = now.addingTimeInterval(0.06)
    injector.handleMotionEvent(makeMotion(2, 0.54, 0.53))
    now = now.addingTimeInterval(0.05)
    injector.handleMotionEvent(makeMotion(1, 0.54, 0.53))

    expect(events.count == 3, "Expected move + leftDown + leftUp at origin, got \(events)")
    if case .mouseDown(.left, let pt, _) = events[1] {
        expect(pt == CGPoint(x: 500, y: 500), "Click drifted off origin: \(pt)")
    } else {
        expect(false, "Expected left mouseDown at origin, got \(events)")
    }
}

runTest("Input.MultiFingerTapScrollPinchZoomAndThreeFingerSpaces") {
    var now = Date(timeIntervalSince1970: 3_000)
    var events: [InjectedInputAction] = []
    let injector = InputInjector(
        gestureMode: .trackpad,
        naturalScroll: true,
        clock: { now },
        eventSink: { events.append($0) }
    )
    injector.setDisplayBoundsForTesting(["1": CGRect(x: 0, y: 0, width: 1000, height: 1000)], initialCursor: CGPoint(x: 500, y: 500))

    func multi(_ action: Int32, _ pts: [(Float, Float)]) -> MultiMotionEventMessage {
        let pointers: [MultiMotionPointer] = pts.enumerated().map { idx, p in
            var ptr = MultiMotionPointer()
            ptr.pointerID = Int32(idx)
            ptr.xNorm = p.0
            ptr.yNorm = p.1
            ptr.toolType = 1
            ptr.pressure = 1.0
            return ptr
        }
        var m = MultiMotionEventMessage()
        m.displayID = "1"
        m.actionMasked = action
        m.pointerCount = Int32(pointers.count)
        m.pointers = pointers
        return m
    }

    // 1. Two-finger tap -> instant right click
    injector.handleMultiMotionEvent(multi(5, [(0.4, 0.5), (0.6, 0.5)]))
    now = now.addingTimeInterval(0.10)
    injector.handleMultiMotionEvent(multi(1, [(0.4, 0.5), (0.6, 0.5)]))
    expect(events.count == 2, "Two-finger tap should emit right click, got \(events)")
    if case .some(.mouseDown(.right, _, _)) = events.first {
        // ok
    } else {
        expect(false, "Expected right click from 2-finger tap, got \(events)")
    }

    // 2. Two-finger parallel drag -> smooth pixel scroll
    events.removeAll()
    now = now.addingTimeInterval(0.3)
    injector.handleMultiMotionEvent(multi(5, [(0.4, 0.5), (0.6, 0.5)]))
    now = now.addingTimeInterval(0.05)
    injector.handleMultiMotionEvent(multi(2, [(0.4, 0.45), (0.6, 0.45)]))
    injector.handleMultiMotionEvent(multi(1, [(0.4, 0.45), (0.6, 0.45)]))
    expect(events.contains(where: { if case .scroll(_, let dy, true) = $0 { return dy < 0 }; return false }),
           "Expected negative pixel dy scroll on upward 2-finger drag, got \(events)")

    // 3. Two-finger pinch spread -> ⌘+ zoom
    events.removeAll()
    now = now.addingTimeInterval(0.3)
    injector.handleMultiMotionEvent(multi(5, [(0.45, 0.5), (0.55, 0.5)]))
    now = now.addingTimeInterval(0.05)
    injector.handleMultiMotionEvent(multi(2, [(0.40, 0.5), (0.60, 0.5)]))
    injector.handleMultiMotionEvent(multi(1, [(0.40, 0.5), (0.60, 0.5)]))
    expect(events.contains(where: { if case .key(0x18, true, let f) = $0 { return (f & CGEventFlags.maskCommand.rawValue) != 0 }; return false }),
           "Expected Cmd+ zoom-in key event, got \(events)")

    // 4. Three-finger swipe up -> Mission Control (Ctrl+Up = 0x7E)
    events.removeAll()
    now = now.addingTimeInterval(0.3)
    injector.handleMultiMotionEvent(multi(5, [(0.4, 0.6), (0.5, 0.6), (0.6, 0.6)]))
    now = now.addingTimeInterval(0.08)
    injector.handleMultiMotionEvent(multi(2, [(0.4, 0.48), (0.5, 0.48), (0.6, 0.48)]))
    injector.handleMultiMotionEvent(multi(1, [(0.4, 0.48), (0.5, 0.48), (0.6, 0.48)]))
    expect(events.contains(where: { if case .key(0x7E, true, let f) = $0 { return (f & CGEventFlags.maskControl.rawValue) != 0 }; return false }),
           "Expected Ctrl+Up Mission Control on 3-finger swipe up, got \(events)")
}

print("Summary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
