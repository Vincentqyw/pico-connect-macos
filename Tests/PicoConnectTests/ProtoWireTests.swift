import XCTest
@testable import PicoConnectCore

final class ProtoWireTests: XCTestCase {
    func testBroadcastMessageRoundtrip() throws {
        let msg = BroadcastMessage(
            password: UDPBroadcastDiscovery.discoveryPassword,
            id: "xre_1234abcd",
            port: 56137
        )
        let encoded = msg.encode()
        let decoded = try BroadcastMessage.decode(from: encoded)
        XCTAssertEqual(decoded, msg)
    }

    func testConnectPeerServiceReqRoundtrip() throws {
        let req = ConnectPeerServiceReq(
            deviceInfo: PeerDeviceInfo(
                deviceID: "xre_deadbeef",
                deviceName: "MacBook Pro",
                deviceOSType: "macOS",
                deviceOSVersion: "15.2",
                productName: "Mac",
                appInfo: AppInfo(platformType: "darwin", appVersionCode: 10, appVersionName: "20.6.7.8")
            ),
            serviceInfo: ServiceInfo(
                serviceName: "StreamingServiceExternal",
                serviceVersion: "2.5.6.7",
                serviceType: 1
            ),
            connectionID: "conn-001"
        )
        let encoded = req.encode()
        let decoded = try ConnectPeerServiceReq.decode(from: encoded)
        XCTAssertEqual(decoded, req)
    }

    func testDisplayInfoAndListRoundtrip() throws {
        var d = DisplayInfo()
        d.displayID = "1"
        d.displayType = DisplayInfo.typePhysical
        d.displayName = "Built-in Retina Display"
        d.isPrimary = true
        d.originX = 0
        d.originY = 0
        d.currentResolution = DisplayResolution(width: 3024, height: 1964, scale: 2.0)
        d.supportedResolutions = [
            DisplayResolution(width: 1920, height: 1080, scale: 1.0),
            DisplayResolution(width: 2560, height: 1440, scale: 1.0),
        ]
        d.refreshRate = 120.0

        let list = DisplayListEvent(displays: [d])
        let decoded = try DisplayListEvent.decode(from: list.encode())
        XCTAssertEqual(decoded, list)
    }

    func testMotionAndInputDeviceRoundtrip() throws {
        var motion = MotionEventMessage()
        motion.displayID = "69733248"
        motion.actionEvent = 2
        motion.normalizedX = 0.42
        motion.normalizedY = 0.73
        motion.axisType = 9
        motion.axisValue = -3
        motion.deviceID = 100001
        XCTAssertEqual(try MotionEventMessage.decode(from: motion.encode()), motion)

        var input = InputDeviceEventMessage()
        input.type = InputDeviceKind.mouse.rawValue
        input.keycode = 101
        input.down = true
        input.relative = ProtoVector3(x: 1.5, y: -2.0, z: 0.0)
        XCTAssertEqual(try InputDeviceEventMessage.decode(from: input.encode()), input)
    }

    func testNegativeInt32AndUnknownFieldsSkipped() throws {
        let resp = GenericEventResponse(result: -1, reason: Reason(resultCode: -42, descriptionText: "Denied"))
        var raw = resp.encode()
        // Append unknown varint field 99
        var extra = ProtoWriter()
        extra.writeUInt64(field: 99, 123456789)
        raw.append(extra.data)

        let decoded = try GenericEventResponse.decode(from: raw)
        XCTAssertEqual(decoded.result, -1)
        XCTAssertEqual(decoded.reason?.resultCode, -42)
        XCTAssertEqual(decoded.reason?.descriptionText, "Denied")
    }
}
