import Foundation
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

print("Summary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
