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
                case .response(let resp) where resp.cmdID == Channel0CmdID.connectPeerService:
                    if let body = try? ConnectPeerServiceResp.decode(from: resp.body) {
                        XCTAssertEqual(body.deviceInfo?.deviceOSType, "macOS")
                        XCTAssertEqual(body.deviceInfo?.appInfo?.platformType, "darwin")
                    }
                    let alloc = AllocateSwitchChannelEvent(switchType: "PICOConnect", channelID: UInt32(hmdSwitchChannel))
                    let ev = EventMessage(eventType: PicoEventType.allocateSwitchChannel, payload: alloc.encode(), id: "alloc-1")
                    let req = RpcRequest(cmdID: Channel0CmdID.processServiceRequest, requestID: 2, body: ev.encode())
                    hmd.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(req))

                case .request(let req) where req.cmdID == Channel0CmdID.processServiceRequest:
                    if let ev = try? EventMessage.decode(from: req.body),
                       ev.eventType == PicoEventType.allocateSwitchChannel,
                       let alloc = try? AllocateSwitchChannelEvent.decode(from: ev.payload) {
                        serverSwitchChannel = UInt8(alloc.channelID)
                    }
                    let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0)
                    hmd.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

                default:
                    break
                }
            } else if packet.channel == hmdSwitchChannel {
                guard let ev = try? EventMessage.decode(from: packet.payload) else { return }
                switch ev.eventType {
                case PicoEventType.resetConnectPermission:
                    if let reset = try? ResetConnectPermissionEvent.decode(from: ev.payload) {
                        XCTAssertEqual(reset.reason?.resultCode, 0x100003FD)
                        XCTAssertEqual(reset.stateType, 1)
                        resetPermExp.fulfill()
                    }
                    let permReq = EventMessage(eventType: PicoEventType.applyConnectPermissionRequest, id: "perm-1")
                    hmd.sendControl(channel: serverSwitchChannel, payload: permReq.encode())

                    let vrReq = EventMessage(eventType: PicoEventType.getSteamVRStateRequest, id: "vr-1")
                    hmd.sendControl(channel: serverSwitchChannel, payload: vrReq.encode())

                case PicoEventType.applyConnectPermissionResponse:
                    if let resp = try? GenericEventResponse.decode(from: ev.payload) {
                        XCTAssertEqual(resp.result, 0)
                        applyPermRespExp.fulfill()
                    }

                case PicoEventType.getSteamVRStateResponse:
                    if let resp = try? GenericEventResponse.decode(from: ev.payload) {
                        XCTAssertEqual(resp.result, -1)
                        steamVRRespExp.fulfill()
                    }

                default:
                    break
                }
            }
        }

        let connectReq = ConnectPeerServiceReq(
            deviceInfo: PeerDeviceInfo(deviceID: "pico_hmd_01", deviceName: "PICO 4 Ultra", deviceOSType: "Android", productName: "A9210"),
            serviceInfo: ServiceInfo(),
            connectionID: "loopback-conn"
        )
        let rpcReq = RpcRequest(cmdID: Channel0CmdID.connectPeerService, requestID: 1, body: connectReq.encode())
        hmd.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpcReq))

        wait(for: [resetPermExp, applyPermRespExp, steamVRRespExp], timeout: 5.0)

        hmd.close()
        serverSession.stop()
    }
}
