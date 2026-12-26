import Foundation

/// Live state snapshot of a connected PICO headset session.
public struct PeerSessionStatus: Equatable, Sendable {
    public let peerAddress: String
    public let headsetName: String
    public let headsetModel: HeadsetModel
    public let isConnected: Bool
    public let activeStreamDisplays: [String]
}

/// Manages a single PICO Connect session over a multiplexed `PeerConnection`:
/// - Channel 0 RPC handshake (`ConnectPeerServiceReq/Resp`, `AllocateSwitchChannelEvent`,
///   `KeepAlive` every 5s, `ClockSync` every 3s)
/// - `"PICOConnect"` Switch channel lifecycle (`ResetConnectPermissionEvent`, permission grant,
///   display discovery/launch/virtual display, streaming start/stop/retarget, input injection,
///   bidirectional clipboard sync, and graceful SteamVR-unsupported response on macOS)
/// - Reverse `[0xBD, 0x01]` video keyframe feedback handling
public final class PeerSession: @unchecked Sendable {
    public let config: ServerConfig
    public let connection: PeerTransport
    private let displayManager: DisplayManager
    private let inputInjector: InputInjector
    private let clipboardBridge: ClipboardBridge

    private let queue = DispatchQueue(label: "com.pico.connect.session.\(UUID().uuidString)", qos: .userInitiated)
    private var nextRequestID: Int32 = 1
    private var localSwitchChannel: UInt8 = 1
    private var remoteSwitchChannel: UInt8?
    private var nextMediaChannel: UInt8 = 2
    private var peerDeviceInfo: PeerDeviceInfo?
    private var headsetModel: HeadsetModel = .unknown

    private var activeStreamers: [String: ScreenCaptureStreamer] = [:]
    private var videoChannelToDisplay: [UInt8: String] = [:]
    private var keepAliveTimer: DispatchSourceTimer?
    private var clockSyncTimer: DispatchSourceTimer?
    private var isStopped = false

    public var onLog: ((String) -> Void)?
    public var onStatusChanged: ((PeerSessionStatus) -> Void)?
    public var onEnded: (() -> Void)?

    public init(
        config: ServerConfig,
        connection: PeerTransport,
        displayManager: DisplayManager,
        inputInjector: InputInjector = InputInjector(),
        clipboardBridge: ClipboardBridge = ClipboardBridge()
    ) {
        self.config = config
        self.connection = connection
        self.displayManager = displayManager
        self.inputInjector = inputInjector
        self.clipboardBridge = clipboardBridge
    }

    public func start(initiateHandshake: Bool) {
        connection.onPacket = { [weak self] packet in
            self?.queue.async {
                self?.handlePacket(packet)
            }
        }
        connection.onKeyframeResyncRequested = { [weak self] in
            self?.queue.async {
                for streamer in self?.activeStreamers.values ?? [:].values {
                    streamer.requestKeyframe()
                }
            }
        }
        connection.onDisconnect = { [weak self] error in
            self?.queue.async {
                self?.log("Peer \(self?.connection.peerDescription ?? "") disconnected: \(error?.localizedDescription ?? "clean")")
                self?.stop()
            }
        }

        if config.enableClipboardSync {
            clipboardBridge.onLocalClipboardChanged = { [weak self] text in
                self?.queue.async {
                    self?.sendSwitchEvent(
                        eventType: PicoEventType.clipboardUpdateEvent,
                        payload: ClipboardUpdateEvent(content: text).encode()
                    )
                }
            }
            clipboardBridge.start()
        }

        inputInjector.updateDisplayLayout(displayManager.listDisplays())
        startTimers()

        if initiateHandshake {
            queue.async { [weak self] in
                self?.sendConnectPeerServiceRequest()
            }
        }
        emitStatus(connected: true)
    }

    public func stop() {
        guard !isStopped else { return }
        isStopped = true
        keepAliveTimer?.cancel()
        keepAliveTimer = nil
        clockSyncTimer?.cancel()
        clockSyncTimer = nil
        clipboardBridge.stop()
        inputInjector.releaseAllButtons()

        let streamers = Array(activeStreamers.values)
        activeStreamers.removeAll()
        videoChannelToDisplay.removeAll()
        Task {
            for s in streamers {
                await s.stop()
            }
        }

        connection.close(error: nil)
        emitStatus(connected: false)
        onEnded?()
    }

    // MARK: - Timers

    private func startTimers() {
        let ka = DispatchSource.makeTimerSource(queue: queue)
        ka.schedule(deadline: .now() + .seconds(5), repeating: .seconds(5))
        ka.setEventHandler { [weak self] in
            self?.sendKeepAlive()
        }
        ka.resume()
        keepAliveTimer = ka

        if config.protocolFlavor != .legacy10 {
            let cs = DispatchSource.makeTimerSource(queue: queue)
            cs.schedule(deadline: .now() + .seconds(3), repeating: .seconds(3))
            cs.setEventHandler { [weak self] in
                self?.sendClockSync()
            }
            cs.resume()
            clockSyncTimer = cs
        }
    }

    private func allocRequestID() -> Int32 {
        let id = nextRequestID
        nextRequestID = nextRequestID &+ 1
        return id
    }

    private func localDeviceInfo() -> PeerDeviceInfo {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        return PeerDeviceInfo(
            deviceID: config.serviceID,
            deviceName: config.hostName,
            deviceOSType: "macOS",
            deviceOSVersion: osVersion,
            productName: "Mac",
            appInfo: AppInfo(
                platformType: "darwin",
                appVersionCode: 10,
                appVersionName: config.protocolFlavor.appVersionName
            )
        )
    }

    private func localServiceInfo() -> ServiceInfo {
        ServiceInfo(
            serviceName: "StreamingServiceExternal",
            serviceVersion: "2.5.6.7",
            serviceType: 1
        )
    }

    // MARK: - Channel 0 RPC

    private func sendConnectPeerServiceRequest() {
        let reqBody = ConnectPeerServiceReq(
            deviceInfo: localDeviceInfo(),
            serviceInfo: localServiceInfo(),
            connectionID: UUID().uuidString
        ).encode()
        let rpc = RpcRequest(cmdID: Channel0CmdID.connectPeerService, requestID: allocRequestID(), body: reqBody)
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
        log("Sent ConnectPeerServiceReq to \(connection.peerDescription)")
    }

    private func sendAllocateSwitchChannel() {
        let allocEvent = AllocateSwitchChannelEvent(switchType: "PICOConnect", channelID: UInt32(localSwitchChannel))
        let evMsg = EventMessage(
            eventType: PicoEventType.allocateSwitchChannel,
            payload: allocEvent.encode(),
            id: UUID().uuidString
        )
        let rpc = RpcRequest(
            cmdID: Channel0CmdID.processServiceRequest,
            requestID: allocRequestID(),
            body: evMsg.encode()
        )
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
    }

    private func sendKeepAlive() {
        let rpc = RpcRequest(cmdID: Channel0CmdID.keepAlive, requestID: allocRequestID())
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
    }

    private func sendClockSync() {
        let nowNs = Int64(DispatchTime.now().uptimeNanoseconds)
        let msg = ClockSyncMessage(clientSendNs: nowNs)
        let rpc = RpcRequest(cmdID: Channel0CmdID.clockSync, requestID: allocRequestID(), body: msg.encode())
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
    }

    // MARK: - Packet Dispatch

    private func handlePacket(_ packet: TransportPacket) {
        if packet.channel == TransportConstants.channelRPCMain {
            handleChannel0Packet(packet.payload)
            return
        }

        if packet.channel == localSwitchChannel || packet.channel == remoteSwitchChannel {
            handleSwitchChannelPacket(packet.payload)
            return
        }

        // Reverse keyframe feedback `[0xBD, 0x01]` on an active video channel
        if PicoDynamicHeader.isKeyframeRequest(packet.payload),
           let displayID = videoChannelToDisplay[packet.channel],
           let streamer = activeStreamers[displayID] {
            streamer.requestKeyframe()
            log("Received HMD keyframe request [0xBD, 0x01] for display \(displayID)")
            return
        }
    }

    private func handleChannel0Packet(_ data: Data) {
        guard let rpc = try? RpcPacket.decode(data) else { return }
        switch rpc {
        case .request(let req):
            handleChannel0Request(req)
        case .response(let resp):
            handleChannel0Response(resp)
        case .notify(let cmdID, let body):
            if Int32(cmdID) == Channel0CmdID.processServiceNotify,
               let ev = try? EventMessage.decode(from: body) {
                handleServiceEvent(ev)
            }
        case .raw(let payload):
            if let ev = try? EventMessage.decode(from: payload) {
                handleServiceEvent(ev)
            }
        }
    }

    private func handleChannel0Request(_ req: RpcRequest) {
        switch req.cmdID {
        case Channel0CmdID.connectPeerService, Channel0CmdID.compatibleConnectPeerService:
            if let connectReq = try? ConnectPeerServiceReq.decode(from: req.body) {
                peerDeviceInfo = connectReq.deviceInfo
                headsetModel = HeadsetModel.identify(
                    productName: connectReq.deviceInfo?.productName ?? "",
                    deviceName: connectReq.deviceInfo?.deviceName ?? ""
                )
                log("Handshake from \(connectReq.deviceInfo?.deviceName ?? "PICO") (\(headsetModel.rawValue))")
                let respBody = ConnectPeerServiceResp(
                    deviceInfo: localDeviceInfo(),
                    serviceInfo: localServiceInfo(),
                    connectionID: connectReq.connectionID
                ).encode()
                let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0, body: respBody)
                connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
                sendAllocateSwitchChannel()
                emitStatus(connected: true)
            }

        case Channel0CmdID.processServiceRequest, Channel0CmdID.compatibleProcessServiceEvent:
            if let ev = try? EventMessage.decode(from: req.body) {
                handleServiceEvent(ev)
            }
            let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0)
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

        case Channel0CmdID.keepAlive:
            let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0)
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

        case Channel0CmdID.clockSync:
            let nowNs = Int64(DispatchTime.now().uptimeNanoseconds)
            var cs = (try? ClockSyncMessage.decode(from: req.body)) ?? ClockSyncMessage()
            cs.serverRecvNs = nowNs
            cs.serverSendNs = Int64(DispatchTime.now().uptimeNanoseconds)
            let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0, body: cs.encode())
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

        case Channel0CmdID.disconnectPeerService:
            let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0)
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
            stop()

        default:
            let resp = RpcResponse(cmdID: req.cmdID, requestID: req.requestID, result: 0)
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
        }
    }

    private func handleChannel0Response(_ resp: RpcResponse) {
        if resp.cmdID == Channel0CmdID.connectPeerService,
           let connectResp = try? ConnectPeerServiceResp.decode(from: resp.body) {
            peerDeviceInfo = connectResp.deviceInfo
            headsetModel = HeadsetModel.identify(
                productName: connectResp.deviceInfo?.productName ?? "",
                deviceName: connectResp.deviceInfo?.deviceName ?? ""
            )
            log("Connected to \(connectResp.deviceInfo?.deviceName ?? "PICO") (\(headsetModel.rawValue))")
            sendAllocateSwitchChannel()
            emitStatus(connected: true)
        }
    }

    private func handleServiceEvent(_ ev: EventMessage) {
        if ev.eventType == PicoEventType.allocateSwitchChannel,
           let alloc = try? AllocateSwitchChannelEvent.decode(from: ev.payload),
           alloc.switchType == "PICOConnect",
           alloc.channelID <= 255 {
            remoteSwitchChannel = UInt8(alloc.channelID)
            log("Allocated remote PICOConnect switch channel \(alloc.channelID)")
            // Immediately send RAW ResetConnectPermissionEvent(0x100003FD, state=Idle)
            let reset = ResetConnectPermissionEvent(
                reason: Reason(resultCode: 0x100003FD, descriptionText: "Init Connect Permission"),
                stateType: 1
            )
            sendSwitchEvent(eventType: PicoEventType.resetConnectPermission, payload: reset.encode())
        }
    }

    // MARK: - Switch Channel (`PICOConnect`)

    private func sendSwitchEvent(eventType: String, payload: Data, id: String = UUID().uuidString) {
        guard let ch = remoteSwitchChannel else { return }
        let msg = EventMessage(eventType: eventType, payload: payload, id: id)
        // Switch channel messages are RAW serialized `EventMessage` (no ps_rpc::Rpc prefix)
        connection.sendControl(channel: ch, payload: msg.encode())
    }

    private func handleSwitchChannelPacket(_ data: Data) {
        // Primary: raw serialized EventMessage; fallback: legacy EventServer RPC wrapper
        if let ev = try? EventMessage.decode(from: data), !ev.eventType.isEmpty {
            handleSwitchEvent(ev)
            return
        }
        if let rpc = try? RpcPacket.decode(data) {
            switch rpc {
            case .request(let req):
                if let ev = try? EventMessage.decode(from: req.body) {
                    handleSwitchEvent(ev)
                }
            case .notify(_, let body):
                if let ev = try? EventMessage.decode(from: body) {
                    handleSwitchEvent(ev)
                }
            case .raw(let payload):
                if let ev = try? EventMessage.decode(from: payload) {
                    handleSwitchEvent(ev)
                }
            case .response:
                break
            }
        }
    }

    private func handleSwitchEvent(_ ev: EventMessage) {
        switch ev.eventType {
        case PicoEventType.applyConnectPermissionRequest:
            let code: Int32 = config.autoAcceptConnections ? 0 : 1
            let resp = GenericEventResponse(result: code, reason: Reason(resultCode: code, descriptionText: code == 0 ? "OK" : "Denied"))
            sendSwitchEvent(eventType: PicoEventType.applyConnectPermissionResponse, payload: resp.encode(), id: ev.id)
            log("Answered ApplyConnectPermissionRequest (result=\(code))")

        case PicoEventType.connectToExternalDeviceRequest:
            let resp = GenericEventResponse(result: 0, reason: Reason(resultCode: 0, descriptionText: "Connected"))
            sendSwitchEvent(eventType: PicoEventType.connectToExternalDeviceResponse, payload: resp.encode(), id: ev.id)
            sendDisplayLayoutUpdate()

        case PicoEventType.disconnectFromPeerDeviceRequest:
            let resp = GenericEventResponse(result: 0)
            sendSwitchEvent(eventType: PicoEventType.disconnectFromPeerDeviceResponse, payload: resp.encode(), id: ev.id)
            stop()

        case PicoEventType.startDisplayDetectRequest:
            let resp = GenericEventResponse(result: 0)
            sendSwitchEvent(eventType: PicoEventType.startDisplayDetectResponse, payload: resp.encode(), id: ev.id)
            sendDisplayLayoutUpdate()

        case PicoEventType.stopDisplayDetectRequest:
            let resp = GenericEventResponse(result: 0)
            sendSwitchEvent(eventType: PicoEventType.stopDisplayDetectResponse, payload: resp.encode(), id: ev.id)

        case PicoEventType.launchDisplayRequest:
            let resp = GenericEventResponse(result: 0)
            sendSwitchEvent(eventType: PicoEventType.launchDisplayResponse, payload: resp.encode(), id: ev.id)
            sendDisplayLayoutUpdate()

        case PicoEventType.addVirtualDisplayRequest:
            let req = (try? DisplayActionRequest.decode(from: ev.payload)) ?? DisplayActionRequest()
            let w = req.width > 0 ? Int(req.width) : config.virtualDisplayWidth
            let h = req.height > 0 ? Int(req.height) : config.virtualDisplayHeight
            if let created = displayManager.addVirtualDisplay(width: w, height: h, refreshRate: Double(config.fps)) {
                log("Created virtual display \(created.displayIDString) (\(created.pixelWidth)x\(created.pixelHeight))")
                let resp = GenericEventResponse(result: 0, reason: Reason(resultCode: 0, descriptionText: created.displayIDString))
                sendSwitchEvent(eventType: PicoEventType.addVirtualDisplayResponse, payload: resp.encode(), id: ev.id)
                sendDisplayLayoutUpdate()
            } else {
                let resp = GenericEventResponse(result: -1, reason: Reason(resultCode: -1, descriptionText: "CGVirtualDisplay unavailable"))
                sendSwitchEvent(eventType: PicoEventType.addVirtualDisplayResponse, payload: resp.encode(), id: ev.id)
            }

        case PicoEventType.closeDisplayRequest:
            if let req = try? DisplayActionRequest.decode(from: ev.payload) {
                stopStream(displayID: req.displayID)
                _ = displayManager.removeVirtualDisplay(idString: req.displayID)
                sendDisplayLayoutUpdate()
            }
            sendSwitchEvent(eventType: PicoEventType.closeDisplayResponse, payload: GenericEventResponse(result: 0).encode(), id: ev.id)

        case PicoEventType.setDisplayResolutionRequest:
            var ok = false
            if let req = try? DisplayActionRequest.decode(from: ev.payload) {
                let w = Int(req.resolution?.width ?? Float(req.width))
                let h = Int(req.resolution?.height ?? Float(req.height))
                if w > 0 && h > 0 {
                    ok = displayManager.setResolution(displayIDString: req.displayID, width: w, height: h, refreshRate: Double(config.fps))
                }
            }
            sendSwitchEvent(eventType: PicoEventType.setDisplayResolutionResponse, payload: GenericEventResponse(result: ok ? 0 : -1).encode(), id: ev.id)
            if ok { sendDisplayLayoutUpdate() }

        case PicoEventType.startDisplayStreamingRequest:
            let req = (try? DisplayActionRequest.decode(from: ev.payload)) ?? DisplayActionRequest()
            startStream(request: req, eventID: ev.id)

        case PicoEventType.changeDisplayStreamingParamRequest:
            if let req = try? DisplayActionRequest.decode(from: ev.payload),
               let streamer = activeStreamers[req.displayID] ?? activeStreamers.values.first {
                let fps = req.fps > 0 ? Int(req.fps) : nil
                let bitrate = req.bitrateKbps > 0 ? min(Int(req.bitrateKbps), config.effectiveMaxBitrateKbps) : nil
                streamer.updateEncoding(fps: fps, bitrateKbps: bitrate)
            }
            sendSwitchEvent(eventType: PicoEventType.changeDisplayStreamingParamResponse, payload: GenericEventResponse(result: 0).encode(), id: ev.id)

        case PicoEventType.stopDisplayStreamingRequest:
            let req = (try? DisplayActionRequest.decode(from: ev.payload)) ?? DisplayActionRequest()
            stopStream(displayID: req.displayID)
            sendSwitchEvent(eventType: PicoEventType.stopDisplayStreamingResponse, payload: GenericEventResponse(result: 0).encode(), id: ev.id)

        case PicoEventType.setStreamingSessionParamResponse:
            if let resp = try? StreamingSessionParamResponse.decode(from: ev.payload) {
                for assign in resp.streams where assign.channelID <= 255 {
                    let ch = UInt8(assign.channelID)
                    if assign.streamType == 1, let streamer = activeStreamers[assign.streamID] ?? activeStreamers.values.first {
                        streamer.retargetChannels(videoChannel: ch)
                        videoChannelToDisplay[ch] = streamer.displayIDString
                    } else if assign.streamType == 2, let streamer = activeStreamers.values.first {
                        streamer.retargetChannels(audioChannel: ch)
                    }
                }
            }

        case PicoEventType.motionEvent:
            if let motion = try? MotionEventMessage.decode(from: ev.payload) {
                inputInjector.handleMotionEvent(motion)
            }

        case PicoEventType.inputDeviceEvent:
            if let devEv = try? InputDeviceEventMessage.decode(from: ev.payload) {
                inputInjector.handleInputDeviceEvent(devEv)
            }

        case PicoEventType.clipboardUpdateEvent:
            if config.enableClipboardSync,
               let clip = try? ClipboardUpdateEvent.decode(from: ev.payload) {
                clipboardBridge.applyRemoteText(clip.content)
            }

        case PicoEventType.getSteamVRStateRequest:
            // SteamVR is discontinued on macOS; respond cleanly without stalling the HMD.
            let resp = GenericEventResponse(result: -1, reason: Reason(resultCode: -1, descriptionText: "SteamVR is not supported on macOS"))
            sendSwitchEvent(eventType: PicoEventType.getSteamVRStateResponse, payload: resp.encode(), id: ev.id)

        default:
            break
        }
    }

    private func sendDisplayLayoutUpdate() {
        let displays = displayManager.listDisplays()
        inputInjector.updateDisplayLayout(displays)
        let protoDisplays = displays.map { $0.toProtoDisplayInfo() }
        let listEvent = DisplayListEvent(displays: protoDisplays)
        sendSwitchEvent(eventType: PicoEventType.updateDisplayLayoutEvent, payload: listEvent.encode())
    }

    private func startStream(request: DisplayActionRequest, eventID: String) {
        guard let target = displayManager.findDisplay(idString: request.displayID) else {
            let resp = GenericEventResponse(result: -1, reason: Reason(resultCode: -1, descriptionText: "Display not found"))
            sendSwitchEvent(eventType: PicoEventType.startDisplayStreamingResponse, payload: resp.encode(), id: eventID)
            return
        }

        let videoCh = nextMediaChannel
        nextMediaChannel = nextMediaChannel < 200 ? nextMediaChannel + 1 : 2
        let audioCh: UInt8? = config.enableAudioStreaming && activeStreamers.isEmpty ? {
            let c = nextMediaChannel
            nextMediaChannel = nextMediaChannel < 200 ? nextMediaChannel + 1 : 2
            return c
        }() : nil

        let streamer = ScreenCaptureStreamer(
            displayID: target.cgDisplayID,
            displayIDString: target.displayIDString,
            videoChannel: videoCh,
            audioChannel: audioCh,
            useLegacyHeader: config.protocolFlavor.usesLegacy48ByteVideoHeader
        )
        streamer.onVideoPacket = { [weak self] ch, payload in
            _ = self?.connection.trySendVideo(channel: ch, payload: payload)
        }
        streamer.onAudioPacket = { [weak self] ch, pcm in
            _ = self?.connection.trySendAudio(channel: ch, payload: pcm)
        }

        activeStreamers[target.displayIDString] = streamer
        videoChannelToDisplay[videoCh] = target.displayIDString

        let width = request.width > 0 ? Int(request.width) : target.pixelWidth
        let height = request.height > 0 ? Int(request.height) : target.pixelHeight
        let fps = request.fps > 0 ? Int(request.fps) : config.fps
        let bitrate = request.bitrateKbps > 0
            ? min(Int(request.bitrateKbps), config.effectiveMaxBitrateKbps)
            : config.clampedBitrateKbps
        let codec: VideoCodecType = request.codecType == 1 ? .avc : config.codec

        let assignments: [StreamChannelAssignment] = [
            StreamChannelAssignment(streamID: target.displayIDString, streamType: 1, channelID: UInt32(videoCh))
        ] + (audioCh.map { [StreamChannelAssignment(streamID: "audio", streamType: 2, channelID: UInt32($0))] } ?? [])
        let resp = StreamingSessionParamResponse(result: 0, streams: assignments)
        sendSwitchEvent(eventType: PicoEventType.startDisplayStreamingResponse, payload: resp.encode(), id: eventID)

        Task {
            do {
                try await streamer.start(
                    width: width,
                    height: height,
                    fps: fps,
                    bitrateKbps: bitrate,
                    codec: codec,
                    captureAudio: audioCh != nil
                )
                self.log("Started streaming display \(target.name) (\(width)x\(height)@\(fps)fps, \(bitrate)kbps, \(codec.rawValue))")
                self.emitStatus(connected: true)
            } catch {
                self.log("Failed to start ScreenCaptureKit stream: \(error.localizedDescription)")
            }
        }
    }

    private func stopStream(displayID: String) {
        let key = displayID.isEmpty ? activeStreamers.keys.first : displayID
        guard let k = key, let streamer = activeStreamers.removeValue(forKey: k) else { return }
        videoChannelToDisplay = videoChannelToDisplay.filter { $0.value != k }
        Task {
            await streamer.stop()
        }
        emitStatus(connected: true)
    }

    private func emitStatus(connected: Bool) {
        let status = PeerSessionStatus(
            peerAddress: connection.peerDescription,
            headsetName: peerDeviceInfo?.deviceName ?? connection.peerDescription,
            headsetModel: headsetModel,
            isConnected: connected,
            activeStreamDisplays: Array(activeStreamers.keys)
        )
        onStatusChanged?(status)
    }

    private func log(_ message: String) {
        onLog?("[Session] \(message)")
    }
}
