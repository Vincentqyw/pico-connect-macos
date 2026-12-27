import XCTest
@testable import PicoConnectCore

final class SessionLoopbackTests: XCTestCase {
    func testFullHandshakeAndSwitchChannelNegotiationInMemory() throws {
        let (serverTransport, hmd) = InMemoryPeerTransport.makePair()
        let resetPermExp = expectation(description: "received ResetConnectPermissionEvent")
        let applyPermRespExp = expectation(description: "received ApplyConnectPermissionResponse")
        let steamVRRespExp = expectation(description: "received GetSteamVRStateResponse")

        let serverSession = PeerSession(
            config: ServerConfig(hostName: "TestMac", enableClipboardSync: false, enableAudioStreaming: false),
            connection: serverTransport,
            displayManager: DisplayManager()
        )
        serverSession.start(initiateHandshake: false)

        let hmdSwitchChannel: UInt8 = 5
        var serverSwitchChannel: UInt8 = 1

        hmd.onPacket = { packet in
            if packet.channel == TransportConstants.channelRPCMain {
                guard let rpc = try? RpcPacket.decode(packet.payload) else { return }
                switch rpc {
                case .response(let resp):
                    if let body = try? ConnectPeerServiceResp.decode(from: resp.body),
                       let dev = body.deviceInfo {
                        XCTAssertEqual(dev.deviceOSType, "macOS")
                        let alloc = AllocateSwitchChannelEvent(switchType: "PICOConnect", channelID: Int32(hmdSwitchChannel))
                        let ev = EventMessage(eventType: PicoEventType.allocateSwitchChannel, contents: alloc.encode())
                        let req = RpcRequest(cmdID: Channel0CmdID.processServiceRequest, requestID: 2, body: ev.encode())
                        hmd.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(req))
                    }

                case .request(let req) where req.cmdID == Channel0CmdID.processServiceRequest:
                    if let ev = try? EventMessage.decode(from: req.body),
                       ev.eventType == PicoEventType.allocateSwitchChannel,
                       let alloc = try? AllocateSwitchChannelEvent.decode(from: ev.contents) {
                        serverSwitchChannel = UInt8(alloc.channelID)
                    }
                    let resp = RpcResponse(requestID: req.requestID, errorCode: 0)
                    hmd.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

                default:
                    break
                }
            } else if packet.channel == hmdSwitchChannel {
                guard let ev = try? EventMessage.decode(from: packet.payload) else { return }
                switch ev.eventType {
                case PicoEventType.resetConnectPermission:
                    if let reset = try? ResetConnectPermissionEvent.decode(from: ev.contents) {
                        XCTAssertEqual(reset.reason?.resultCode, 0x1000_03FD)
                        XCTAssertEqual(reset.stateType, 1)
                        resetPermExp.fulfill()
                    }
                    let permReq = ApplyConnectPermissionRequest(
                        deviceInfo: PeerDeviceInfo(deviceID: "pico_hmd_01", deviceName: "swan", deviceOSType: "Android", deviceVersion: "14")
                    )
                    hmd.sendControl(channel: serverSwitchChannel, payload: EventMessage(eventType: PicoEventType.applyConnectPermissionRequest, contents: permReq.encode()).encode())

                    let vrReq = SimpleRequestID(requestID: "vr-1")
                    hmd.sendControl(channel: serverSwitchChannel, payload: EventMessage(eventType: PicoEventType.getSteamVRStateRequest, contents: vrReq.encode()).encode())

                case PicoEventType.applyConnectPermissionResponse:
                    if let resp = try? ApplyConnectPermissionResponse.decode(from: ev.contents) {
                        XCTAssertEqual(resp.result?.resultCode, 0)
                        XCTAssertEqual(resp.appInfo?.appVersionCode, 10)
                        XCTAssertFalse(resp.configJsonString.isEmpty)
                        if let json = try? JSONSerialization.jsonObject(with: Data(resp.configJsonString.utf8)) as? [String: Any],
                           let game = json["game"] as? [String: Any] {
                            XCTAssertEqual(game["handTracking"] as? Bool, true)
                        } else {
                            XCTFail("config_json_string is not valid JSON")
                        }
                        applyPermRespExp.fulfill()
                    }

                case PicoEventType.getSteamVRStateResponse:
                    if let resp = try? GetSteamVRStateResponse.decode(from: ev.contents) {
                        XCTAssertEqual(resp.result?.resultCode, -1)
                        steamVRRespExp.fulfill()
                    }

                default:
                    break
                }
            }
        }

        let connectReq = ConnectPeerServiceReq(
            deviceInfo: PeerDeviceInfo(deviceID: "pico_hmd_01", deviceName: "swan", deviceOSType: "Android", deviceVersion: "14"),
            serviceInfo: ServiceInfo(serviceID: "hmd_12345678", serviceType: 0),
            connectionID: "loopback-conn"
        )
        let rpcReq = RpcRequest(cmdID: Channel0CmdID.connectPeerService, requestID: 1, body: connectReq.encode())
        hmd.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpcReq))

        wait(for: [resetPermExp, applyPermRespExp, steamVRRespExp], timeout: 5.0)

        hmd.close()
        serverSession.stop()
    }
}
