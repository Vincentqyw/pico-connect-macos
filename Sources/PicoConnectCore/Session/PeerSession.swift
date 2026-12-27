import Foundation

/// Live state snapshot of a connected PICO headset session.
public struct PeerSessionStatus: Equatable, Sendable {
    public let peerAddress: String
    public let headsetName: String
    public let headsetModel: HeadsetModel
    public let isConnected: Bool
    public let activeStreamDisplays: [String]
}

/// Manages a single PICO Connect session over a multiplexed `PeerTransport`:
/// - Channel 0 RPC handshake (`ConnectPeerServiceReq/Resp`, `AllocateSwitchChannelEvent`,
///   `KeepAlive` every 5s, `ClockSync` every 3s)
/// - `"PICOConnect"` Switch channel lifecycle (`ResetConnectPermissionEvent`, permission grant,
///   display discovery/launch/virtual display, `SetStreamingSessionParamRequest/Response`,
///   streaming start/stop/retarget, input injection, bidirectional clipboard sync, and graceful
///   SteamVR-unsupported response on macOS)
/// - Reverse `[0xBD, 0x01]` video keyframe feedback handling
public final class PeerSession: @unchecked Sendable {
    public let config: ServerConfig
    public let connection: PeerTransport
    private let displayManager: DisplayManager
    private let inputInjector: InputInjector
    private let clipboardBridge: ClipboardBridge
    private let audioMuteController = SystemAudioMuteController()

    private let queue = DispatchQueue(label: "com.pico.connect.session.\(UUID().uuidString)", qos: .userInitiated)
    private let deviceUUID = UUID().uuidString
    private var connectionID = UUID().uuidString
    private var nextRequestID: Int32 = 1
    private var clockSequence: UInt32 = 1
    private var localSwitchChannel: UInt8?
    private var remoteSwitchChannel: UInt8?
    private var nextMediaChannel: UInt8 = 2
    private var peerConnected = false
    private var appConnected = false
    private var peerDeviceInfo: PeerDeviceInfo?
    private var headsetModel: HeadsetModel = .unknown

    private var desktopSessionID = Data(UUID().uuidString.utf8)
    private var desktopEventStream: EventStreamParam?
    private var activeStreamers: [String: ScreenCaptureStreamer] = [:]
    private var activeVideoStreamParams: [String: VideoStreamParam] = [:]
    private var activeAudioStreamParams: [AudioStreamParam] = []
    /// Channel negotiated in `SessionParam.eventStreams`. The headset sends
    /// RPC-wrapped controller events (button / joystick / pose) on this channel,
    /// separate from the PICOConnect switch channel used for desktop pointer events.
    private var desktopEventChannel: UInt8?
    private var streamIDToDisplay: [Data: String] = [:]
    private var videoChannelToDisplay: [UInt8: String] = [:]
    private var keepAliveTimer: DispatchSourceTimer?
    private var clockSyncTimer: DispatchSourceTimer?
    private var seenSwitchEventTypes: Set<String> = []
    private var seenEventStreamTypes: Set<String> = []
    private var isStopped = false

    public var onLog: ((String) -> Void)?
    public var onStatusChanged: ((PeerSessionStatus) -> Void)?
    public var onEnded: (() -> Void)?

    public init(
        config: ServerConfig,
        connection: PeerTransport,
        displayManager: DisplayManager,
        inputInjector: InputInjector? = nil,
        clipboardBridge: ClipboardBridge = ClipboardBridge()
    ) {
        self.config = config
        self.connection = connection
        self.displayManager = displayManager
        self.inputInjector = inputInjector ?? InputInjector(
            gestureMode: config.pointerGestureMode,
            trackpadSensitivity: config.trackpadSensitivity,
            naturalScroll: config.naturalScroll
        )
        self.clipboardBridge = clipboardBridge
    }

    public func updateGestureSettings(mode: PointerGestureMode, sensitivity: Double, naturalScroll: Bool) {
        inputInjector.updateGestureSettings(mode: mode, sensitivity: sensitivity, naturalScroll: naturalScroll)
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
                    guard let self, self.appConnected else { return }
                    self.sendSwitchEvent(
                        eventType: PicoEventType.clipboardUpdateEvent,
                        payload: ClipboardUpdateEvent(text: text).encode()
                    )
                }
            }
            clipboardBridge.start()
        }

        inputInjector.onLog = { [weak self] msg in
            self?.log(msg)
        }
        inputInjector.updateDisplayLayout(displayManager.listDisplays())
        startTimers()

        if initiateHandshake {
            queue.async { [weak self] in
                self?.sendConnectPeerServiceRequest()
            }
        }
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
        audioMuteController.restoreIfNeeded { [weak self] msg in self?.log(msg) }

        let streamers = Array(activeStreamers.values)
        activeStreamers.removeAll()
        activeVideoStreamParams.removeAll()
        activeAudioStreamParams.removeAll()
        streamIDToDisplay.removeAll()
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

    // MARK: - Timers & Metadata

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

    private func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000.0)
    }

    private func nowUs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1_000_000.0)
    }

    private func localDeviceInfo() -> PeerDeviceInfo {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let versionStr = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        return PeerDeviceInfo(
            deviceID: deviceUUID,
            deviceName: config.hostName,
            deviceOSType: "macOS",
            deviceVersion: versionStr
        )
    }

    private func localServiceInfo() -> ServiceInfo {
        ServiceInfo(
            serviceID: config.serviceID,
            serviceName: "StreamingServiceExternal",
            serviceVersion: "2.5.6.7",
            serviceType: 1 // kStreamingServiceMRExternal
        )
    }

    private func localAppInfo() -> PICOConnectAppInfo {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let versionStr = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        let memGB = max(8, Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)))
        return PICOConnectAppInfo(
            appVersionCode: 10,
            appVersionName: config.protocolFlavor.appVersionName,
            platformType: "darwin",
            platformVersionName: versionStr,
            cpuModel: "Apple Silicon",
            memorySize: "\(memGB) GB",
            graphicsCard: "Apple GPU",
            deviceID: Data(deviceUUID.utf8)
        )
    }

    private func connectionConfigJSON() -> String {
        let codecStr = config.codec == .avc ? "avc" : "hevc"
        let clipboardFlag = config.enableClipboardSync ? "true" : "false"
        let pchFlag = config.enablePCH ? "true" : "false"
        let audioOutput = config.shouldStreamAudioToHeadset ? config.audioOutputMode.picoConfigOutputValue : "pc"
        return """
        {"game":{"resolution":{"width":2560,"height":2560},"bitrateMbps":100,"autoBitrate":false,"codec":"\(codecStr)","bitDepth":8,"bright":1,"saturation":1.2,"contrast":1,"sharpenRate":0.2,"colorMode":"default","gamma":0.9,"frameBuffer":true,"asw":false,"superResolution":false,"dpMode":0,"faceTrackingMode":0,"faceTrackingTransferProtocol":0,"controllerSensitivity":25,"hmdSensitivity":33,"performancePanel":false,"handTracking":\(config.enableHandTracking),"alpha_extension":false,"depth_extension":false},"desktop":{"sharpenRate":0,"mipmapBias":-0.25,"clipboard":\(clipboardFlag),"privacyMode":false},"connect":{"autoConnect":true,"verification":false,"token":"","confirmWirelessConnect":false,"autoKmReverseControl":\(pchFlag)},"audio":{"mic":true,"micVolume":50,"output":"\(audioOutput)","changeDefaultMic":false,"micDenoise":true,"desktopSpatialAudioEnabled":false},"virtualDisplays":[]}
        """
    }

    // MARK: - Channel 0 RPC

    private func sendConnectPeerServiceRequest() {
        let reqBody = ConnectPeerServiceReq(
            deviceInfo: localDeviceInfo(),
            serviceInfo: localServiceInfo(),
            connectionID: connectionID
        ).encode()
        let rpc = RpcRequest(cmdID: Channel0CmdID.connectPeerService, requestID: allocRequestID(), body: reqBody)
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
        log("Sent ConnectPeerServiceReq to \(connection.peerDescription)")
    }

    private func ensureSwitchChannelAllocated() {
        guard localSwitchChannel == nil else { return }
        let ch: UInt8 = 1
        localSwitchChannel = ch
        let allocEvent = AllocateSwitchChannelEvent(switchType: "PICOConnect", channelID: Int32(ch))
        let evMsg = EventMessage(
            eventID: 0,
            eventType: PicoEventType.allocateSwitchChannel,
            contents: allocEvent.encode()
        )
        let rpc = RpcRequest(
            cmdID: Channel0CmdID.processServiceRequest,
            requestID: allocRequestID(),
            body: evMsg.encode()
        )
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
        log("Allocated local PICOConnect switch channel \(ch)")
    }

    private func sendResetConnectPermission() {
        guard let remoteCh = remoteSwitchChannel else { return }
        let reset = ResetConnectPermissionEvent(
            reason: Reason(resultCode: 0x1000_03FD, descriptionText: "Init Connect Permission"),
            stateType: 1 // kPICOConnectStateIdle
        )
        let msg = EventMessage(eventType: PicoEventType.resetConnectPermission, contents: reset.encode())
        connection.sendControl(channel: remoteCh, payload: msg.encode())
        log("Sent ResetConnectPermissionEvent (0x100003FD) on switch channel \(remoteCh)")
    }

    private func sendKeepAlive() {
        guard peerConnected else { return }
        let ka = KeepAliveMessage(
            timestamp: nowMs(),
            serviceID: config.serviceID,
            connectionID: connectionID,
            serviceVersion: "2.5.6.7"
        )
        let rpc = RpcRequest(cmdID: Channel0CmdID.keepAlive, requestID: allocRequestID(), body: ka.encode())
        connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeRequest(rpc))
    }

    private func sendClockSync() {
        guard peerConnected else { return }
        let seq = clockSequence
        clockSequence = clockSequence &+ 1
        let msg = ClockSyncMessage(sequence: seq, t1Us: nowUs())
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

        if packet.channel == desktopEventChannel {
            handleEventStreamPacket(packet.payload)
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
        guard let rpc = try? RpcPacket.decode(data) else {
            log("Failed to decode Channel 0 RPC packet (\(data.count) bytes)")
            return
        }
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
        case Channel0CmdID.connectPeerService:
            if let connectReq = try? ConnectPeerServiceReq.decode(from: req.body) {
                // Ignore other PC hosts (`service_type == 1`)
                if connectReq.serviceInfo?.serviceType == 1 {
                    let respBody = ConnectPeerServiceResp(
                        result: Reason(resultCode: -1, descriptionText: "peer is external PC host"),
                        deviceInfo: localDeviceInfo(),
                        serviceInfo: localServiceInfo(),
                        connectionID: connectionID,
                        telemetryTraceID: connectReq.telemetryTraceID
                    ).encode()
                    connection.sendControl(channel: 0, payload: RpcPacket.encodeResponse(RpcResponse(requestID: req.requestID, errorCode: 0, body: respBody)))
                    return
                }
                peerDeviceInfo = connectReq.deviceInfo
                if !connectReq.connectionID.isEmpty {
                    connectionID = connectReq.connectionID
                }
                headsetModel = HeadsetModel.identify(
                    productName: connectReq.deviceInfo?.deviceVersion ?? "",
                    deviceName: connectReq.deviceInfo?.deviceName ?? ""
                )
                peerConnected = true
                log("Handshake request from \(connectReq.deviceInfo?.deviceName ?? "PICO") (\(headsetModel.rawValue))")
                let respBody = ConnectPeerServiceResp(
                    result: .ok,
                    deviceInfo: localDeviceInfo(),
                    serviceInfo: localServiceInfo(),
                    connectionID: connectionID,
                    telemetryTraceID: connectReq.telemetryTraceID
                ).encode()
                let resp = RpcResponse(requestID: req.requestID, errorCode: 0, body: respBody)
                connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
                ensureSwitchChannelAllocated()
                emitStatus(connected: true)
            }

        case Channel0CmdID.processServiceRequest:
            var allocatedRemote = false
            if let ev = try? EventMessage.decode(from: req.body) {
                allocatedRemote = handleServiceEvent(ev)
            }
            // Official peer expects `EventMessage { contents: ps_rpc::Result("Success") }`
            let okEM = EventMessage(eventID: 0, eventType: "", contents: Reason.ok.encode())
            let resp = RpcResponse(requestID: req.requestID, errorCode: 0, body: okEM.encode())
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
            if allocatedRemote {
                ensureSwitchChannelAllocated()
                sendResetConnectPermission()
            }

        case Channel0CmdID.keepAlive:
            let ka = (try? KeepAliveMessage.decode(from: req.body)) ?? KeepAliveMessage()
            let kaResp = KeepAliveMessage(
                timestamp: ka.timestamp,
                serviceID: config.serviceID,
                connectionID: connectionID,
                serviceVersion: "2.5.6.7"
            )
            let resp = RpcResponse(requestID: req.requestID, errorCode: 0, body: kaResp.encode())
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

        case Channel0CmdID.clockSync:
            let t2 = nowUs()
            let cs = (try? ClockSyncMessage.decode(from: req.body)) ?? ClockSyncMessage()
            let csResp = ClockSyncMessage(sequence: cs.sequence, t1Us: cs.t1Us, t2Us: t2, t3Us: nowUs())
            let resp = RpcResponse(requestID: req.requestID, errorCode: 0, body: csResp.encode())
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))

        case Channel0CmdID.disconnectPeerService:
            let resp = RpcResponse(requestID: req.requestID, errorCode: 0)
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
            stop()

        default:
            log("Channel 0 unhandled request cmd_id=\(req.cmdID)")
            let resp = RpcResponse(requestID: req.requestID, errorCode: 0)
            connection.sendControl(channel: TransportConstants.channelRPCMain, payload: RpcPacket.encodeResponse(resp))
        }
    }

    private func handleChannel0Response(_ resp: RpcResponse) {
        // Channel 0 `ps_rpc.Response` has no `cmd_id`; distinguish `ConnectPeerServiceResp` by decoding `device_info`
        if !peerConnected,
           let connectResp = try? ConnectPeerServiceResp.decode(from: resp.body),
           let dev = connectResp.deviceInfo,
           !dev.deviceName.isEmpty {
            if connectResp.serviceInfo?.serviceType == 1 {
                return
            }
            peerDeviceInfo = dev
            if !connectResp.connectionID.isEmpty {
                connectionID = connectResp.connectionID
            }
            headsetModel = HeadsetModel.identify(
                productName: dev.deviceVersion,
                deviceName: dev.deviceName
            )
            peerConnected = true
            log("ConnectPeerServiceResp accepted from \(dev.deviceName) (\(headsetModel.rawValue), os=\(dev.deviceOSType), ver=\(dev.deviceVersion))")
            ensureSwitchChannelAllocated()
            emitStatus(connected: true)
        }
    }

    @discardableResult
    private func handleServiceEvent(_ ev: EventMessage) -> Bool {
        let shortType = ev.eventType.split(separator: ".").last.map(String.init) ?? ev.eventType
        if shortType == PicoEventType.allocateSwitchChannel,
           let alloc = try? AllocateSwitchChannelEvent.decode(from: ev.contents),
           alloc.switchType.caseInsensitiveCompare("PICOConnect") == .orderedSame || alloc.switchType.caseInsensitiveCompare("pico_connect") == .orderedSame,
           alloc.channelID > 0 && alloc.channelID < 254 {
            remoteSwitchChannel = UInt8(alloc.channelID)
            log("HMD allocated remote PICOConnect switch channel \(alloc.channelID)")
            return true
        }
        return false
    }

    // MARK: - Switch Channel (`PICOConnect`)

    private func sendSwitchEvent(eventType: String, payload: Data) {
        guard let ch = remoteSwitchChannel ?? localSwitchChannel else { return }
        let msg = EventMessage(eventID: 0, eventType: eventType, contents: payload)
        // Official PICO Connect v20.6.7 Switch channel messages are RAW serialized `EventMessage`
        connection.sendControl(channel: ch, payload: msg.encode())
    }

    private func handleSwitchChannelPacket(_ data: Data) {
        // Primary: raw serialized EventMessage (protobuf tags 0x08 / 0x12 / 0x1A)
        if let first = data.first, (first == 0x08 || first == 0x12 || first == 0x1A),
           let ev = try? EventMessage.decode(from: data), !ev.eventType.isEmpty {
            handleSwitchEvent(ev)
            return
        }
        // Fallback: legacy EventServer RPC wrapper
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
            case .response(let resp):
                if let ev = try? EventMessage.decode(from: resp.body), !ev.eventType.isEmpty {
                    handleSwitchEvent(ev)
                }
            }
        }
    }

    private func handleSwitchEvent(_ ev: EventMessage) {
        let shortType = ev.eventType.split(separator: ".").last.map(String.init) ?? ev.eventType
        if seenSwitchEventTypes.insert(shortType).inserted {
            log("Switch event: \(shortType) (\(ev.contents.count) bytes)")
        }

        switch shortType {
        case PicoEventType.applyConnectPermissionRequest:
            if let req = try? ApplyConnectPermissionRequest.decode(from: ev.contents),
               let dev = req.deviceInfo, !dev.deviceName.isEmpty {
                peerDeviceInfo = dev
                headsetModel = HeadsetModel.identify(productName: dev.deviceVersion, deviceName: dev.deviceName)
                log("ApplyConnectPermissionRequest from \(dev.deviceName) (deviceVersion=\(dev.deviceVersion), os=\(dev.deviceOSType), model=\(headsetModel.rawValue))")
            }
            let ok = config.autoAcceptConnections
            let resp = ApplyConnectPermissionResponse(
                result: ok ? .ok : Reason(resultCode: -1, descriptionText: "Denied"),
                deviceInfo: localDeviceInfo(),
                connectionType: 2, // kConnectionTcp
                stateType: 1,      // kPICOConnectStateIdle
                appInfo: localAppInfo(),
                configJsonString: connectionConfigJSON()
            )
            sendSwitchEvent(eventType: PicoEventType.applyConnectPermissionResponse, payload: resp.encode())
            log("ApplyConnectPermissionRequest -> approved (\(config.hostName) is now visible in PICO Connect!)")

        case PicoEventType.connectToExternalDeviceRequest:
            if let req = try? ConnectToExternalDeviceRequest.decode(from: ev.contents),
               let hmd = req.hmdDeviceInfo, !hmd.deviceName.isEmpty {
                peerDeviceInfo = hmd
                headsetModel = HeadsetModel.identify(productName: hmd.deviceVersion, deviceName: hmd.deviceName)
            }
            appConnected = true
            let resp = ConnectToExternalDeviceResponse(
                result: .ok,
                hmdDeviceInfo: peerDeviceInfo,
                externalDeviceInfo: localDeviceInfo(),
                connectionType: 2,
                stateType: 3, // kPICOConnectStateConnected
                configJsonStr: connectionConfigJSON()
            )
            sendSwitchEvent(eventType: PicoEventType.connectToExternalDeviceResponse, payload: resp.encode())
            log("ConnectToExternalDeviceRequest -> HMD connected!")
            sendDisplayLayoutUpdate()
            emitStatus(connected: true)

        case PicoEventType.disconnectFromPeerDeviceRequest:
            appConnected = false
            let resp = DisconnectFromPeerDeviceResponse(
                result: .ok,
                hmdDeviceInfo: peerDeviceInfo,
                externalDeviceInfo: localDeviceInfo(),
                connectionType: 2
            )
            sendSwitchEvent(eventType: PicoEventType.disconnectFromPeerDeviceResponse, payload: resp.encode())
            log("DisconnectFromPeerDeviceRequest -> HMD disconnected")
            stopAllStreams()

        case PicoEventType.startDisplayDetectRequest:
            let req = (try? SimpleRequestID.decode(from: ev.contents)) ?? SimpleRequestID()
            let displays = displayManager.listDisplays()
            inputInjector.updateDisplayLayout(displays)
            let protoDisplays = displays.map { $0.toProtoDisplayInfo() }
            let resp = StartDisplayDetectResponse(requestID: req.requestID, result: .ok, displayInfos: protoDisplays)
            sendSwitchEvent(eventType: PicoEventType.startDisplayDetectResponse, payload: resp.encode())
            log("StartDisplayDetectRequest -> reported \(protoDisplays.count) display(s)")

        case PicoEventType.stopDisplayDetectRequest:
            let req = (try? SimpleRequestID.decode(from: ev.contents)) ?? SimpleRequestID()
            let resp = SimpleResultResponse(requestID: req.requestID, result: .ok)
            sendSwitchEvent(eventType: PicoEventType.stopDisplayDetectResponse, payload: resp.encode())

        case PicoEventType.launchDisplayRequest:
            let req = (try? LaunchDisplayRequest.decode(from: ev.contents)) ?? LaunchDisplayRequest()
            let target = displayManager.findDisplay(idString: req.displayID)?.toProtoDisplayInfo()
            let resp = SingleDisplayResponse(requestID: req.requestID, result: .ok, displayInfo: target)
            sendSwitchEvent(eventType: PicoEventType.launchDisplayResponse, payload: resp.encode())
            log("LaunchDisplayRequest display=\(req.displayID)")

        case PicoEventType.addVirtualDisplayRequest:
            let req = (try? AddVirtualDisplayRequest.decode(from: ev.contents)) ?? AddVirtualDisplayRequest()
            let fps = req.frameRate > 0 ? Double(req.frameRate) : Double(config.fps)
            if let created = displayManager.addVirtualDisplay(
                width: config.virtualDisplayWidth,
                height: config.virtualDisplayHeight,
                refreshRate: fps
            ) {
                log("Created virtual display \(created.displayIDString) (\(created.pixelWidth)x\(created.pixelHeight))")
                let resp = SingleDisplayResponse(requestID: req.requestID, result: .ok, displayInfo: created.toProtoDisplayInfo())
                sendSwitchEvent(eventType: PicoEventType.addVirtualDisplayResponse, payload: resp.encode())
                sendDisplayLayoutUpdate()
            } else {
                let resp = SingleDisplayResponse(
                    requestID: req.requestID,
                    result: Reason(resultCode: -1, descriptionText: "CGVirtualDisplay unavailable"),
                    displayInfo: nil
                )
                sendSwitchEvent(eventType: PicoEventType.addVirtualDisplayResponse, payload: resp.encode())
            }

        case PicoEventType.closeDisplayRequest:
            let req = (try? CloseDisplayMessage.decode(from: ev.contents)) ?? CloseDisplayMessage()
            for id in req.displayIDs {
                stopStream(displayID: id)
                _ = displayManager.removeVirtualDisplay(idString: id)
            }
            let resp = CloseDisplayMessage(requestID: req.requestID, result: .ok, displayIDs: req.displayIDs)
            sendSwitchEvent(eventType: PicoEventType.closeDisplayResponse, payload: resp.encode())
            sendDisplayLayoutUpdate()

        case PicoEventType.setDisplayResolutionRequest:
            let req = (try? SetDisplayResolutionMessage.decode(from: ev.contents)) ?? SetDisplayResolutionMessage()
            var ok = false
            if let res = req.resolution, res.width > 0, res.height > 0 {
                ok = displayManager.setResolution(
                    displayIDString: req.displayID,
                    width: Int(res.width),
                    height: Int(res.height),
                    refreshRate: Double(config.fps)
                )
            }
            let resp = SetDisplayResolutionMessage(
                requestID: req.requestID,
                result: ok ? .ok : Reason(resultCode: -1, descriptionText: "Failed to set resolution"),
                displayID: req.displayID,
                resolution: req.resolution
            )
            sendSwitchEvent(eventType: PicoEventType.setDisplayResolutionResponse, payload: resp.encode())
            if ok { sendDisplayLayoutUpdate() }

        case PicoEventType.startDisplayStreamingRequest:
            let req = (try? StartDisplayStreamingRequest.decode(from: ev.contents)) ?? StartDisplayStreamingRequest()
            startDesktopStreaming(request: req, responseEventType: PicoEventType.startDisplayStreamingResponse)

        case PicoEventType.changeDisplayStreamingParamRequest:
            let req = (try? StartDisplayStreamingRequest.decode(from: ev.contents)) ?? StartDisplayStreamingRequest()
            startDesktopStreaming(request: req, responseEventType: PicoEventType.changeDisplayStreamingParamResponse)

        case PicoEventType.stopDisplayStreamingRequest:
            let req = (try? StopDisplayStreamingRequest.decode(from: ev.contents)) ?? StopDisplayStreamingRequest()
            if req.stopAllFlag || req.displayIDs.isEmpty {
                stopAllStreams()
            } else {
                for id in req.displayIDs {
                    stopStream(displayID: id)
                }
            }
            // Notify HMD of remaining active streams (or kStreamingContentNone if none remain)
            // BEFORE sending StopDisplayStreamingResponse, matching pico-connect-linux.
            sendCurrentDesktopSessionParam()
            let resp = SimpleResultResponse(requestID: req.requestID, result: .ok)
            sendSwitchEvent(eventType: PicoEventType.stopDisplayStreamingResponse, payload: resp.encode())
            log("StopDisplayStreamingRequest (stopAll=\(req.stopAllFlag), remaining=\(activeStreamers.count))")

        case PicoEventType.setStreamingSessionParamResponse:
            if let resp = try? SetStreamingSessionParamResponse.decode(from: ev.contents),
               let sp = resp.sessionParam {
                log("SetStreamingSessionParamResponse result=\(resp.result?.resultCode ?? 0) videos=\(sp.videoStreams.count) audios=\(sp.audioStreams.count)")
                for vs in sp.videoStreams {
                    if let cc = vs.connectionConfig, cc.channel > 0, cc.channel <= 255 {
                        let ch = UInt8(cc.channel)
                        let displayID = streamIDToDisplay[vs.streamID]
                            ?? String(decoding: vs.descriptionBytes, as: UTF8.self)
                        if let streamer = activeStreamers[displayID] ?? activeStreamers.values.first {
                            streamer.retargetChannels(videoChannel: ch)
                            videoChannelToDisplay = videoChannelToDisplay.filter { $0.value != streamer.displayIDString }
                            videoChannelToDisplay[ch] = streamer.displayIDString
                            if var stored = activeVideoStreamParams[streamer.displayIDString] {
                                stored.connectionConfig?.channel = cc.channel
                                activeVideoStreamParams[streamer.displayIDString] = stored
                            }
                            log("Retargeted video stream \(displayID) -> HMD channel \(ch)")
                        }
                    }
                }
                for aus in sp.audioStreams {
                    if let cc = aus.connectionConfig, cc.direction == 1, cc.channel > 0, cc.channel <= 255 {
                        let ch = UInt8(cc.channel)
                        if let streamer = activeStreamers.values.first {
                            streamer.retargetChannels(audioChannel: ch)
                            if !activeAudioStreamParams.isEmpty {
                                activeAudioStreamParams[0].connectionConfig?.channel = cc.channel
                            }
                            log("Retargeted audio stream -> HMD channel \(ch)")
                        }
                    }
                }
            }

        case PicoEventType.motionEvent:
            if let motion = try? MotionEventMessage.decode(from: ev.contents) {
                inputInjector.handleMotionEvent(motion)
            }

        case PicoEventType.multiMotionEvent:
            if let multi = try? MultiMotionEventMessage.decode(from: ev.contents) {
                inputInjector.handleMultiMotionEvent(multi)
            }

        case PicoEventType.multipleTouchEvent:
            if let touch = try? MultipleTouchEventMessage.decode(from: ev.contents) {
                inputInjector.handleMultipleTouchEvent(touch)
            }

        case PicoEventType.inputDeviceEvent:
            if let devEv = try? InputDeviceEventMessage.decode(from: ev.contents) {
                inputInjector.handleInputDeviceEvent(devEv)
            }

        case PicoEventType.pchActiveEvent:
            if let pch = try? PCHActiveEventMessage.decode(from: ev.contents) {
                log("PCHActiveEvent(active=\(pch.active), showCursor=\(pch.showCursor))")
            }
            if let pch = try? PCHActiveEventMessage.decode(from: ev.contents), pch.active {
                // Unsolicited PCHActiveEvent(active=true) puts HMD in PREPARE state; cancel it cleanly.
                let cancel = PCHRequestEventMessage(cursorScreenObjectID: 1, mousePositionX: 0.5, mousePositionY: 0.5, active: false)
                sendSwitchEvent(eventType: PicoEventType.pchRequestEvent, payload: cancel.encode())
                log("Received unsolicited PCHActiveEvent(active=true) -> sent PCHRequestEvent(active=false)")
            }

        case PicoEventType.controllerButtonEvent:
            if let button = try? ControllerButtonEventMessage.decode(from: ev.contents) {
                inputInjector.handleControllerButtonEvent(button)
            }

        case PicoEventType.clipboardUpdateEvent:
            if config.enableClipboardSync,
               let clip = try? ClipboardUpdateEvent.decode(from: ev.contents),
               !clip.text.isEmpty {
                clipboardBridge.applyRemoteText(clip.text)
            }

        case PicoEventType.getSteamVRStateRequest:
            let req = (try? SimpleRequestID.decode(from: ev.contents)) ?? SimpleRequestID()
            // SteamVR is discontinued on macOS; respond cleanly without stalling the HMD.
            let resp = GetSteamVRStateResponse(
                requestID: req.requestID,
                result: Reason(resultCode: -1, descriptionText: "SteamVR is not supported on macOS"),
                state: 0
            )
            sendSwitchEvent(eventType: PicoEventType.getSteamVRStateResponse, payload: resp.encode())

        case "UpdateDesktopStreamingStatisticsEvent",
             "UpdateStreamingStatisticsEvent",
             "DynamicCommandEvent",
             "DeviceBatteryVolumesEvent",
             "DesktopStreamingHmdEvent",
             "ControllerStateEvent",
             PicoEventType.xrShellInputButtonEvent:
            // Periodic HMD telemetry; ignore silently to keep console logs readable.
            break

        default:
            log("Unhandled Switch event: \(shortType) (\(ev.contents.count) bytes)")
        }
    }

    private func sendDisplayLayoutUpdate() {
        let displays = displayManager.listDisplays()
        inputInjector.updateDisplayLayout(displays)
        let protoDisplays = displays.map { $0.toProtoDisplayInfo() }
        let listEvent = UpdateDisplayLayoutEvent(displays: protoDisplays)
        sendSwitchEvent(eventType: PicoEventType.updateDisplayLayoutEvent, payload: listEvent.encode())
    }

    // MARK: - Desktop Event Stream (controller buttons / joystick)

    private func handleEventStreamPacket(_ data: Data) {
        guard let ev = Self.decodeEventStreamEvent(data) else {
            log("Failed to decode desktop EventStream packet (\(data.count) bytes)")
            return
        }
        let shortType = ev.eventType.split(separator: ".").last.map(String.init) ?? ev.eventType
        if seenEventStreamTypes.insert(shortType).inserted {
            log("EventStream event: \(shortType) (\(ev.contents.count) bytes)")
        }
        switch shortType {
        case PicoEventType.controllerButtonEvent:
            if let button = try? ControllerButtonEventMessage.decode(from: ev.contents) {
                inputInjector.handleControllerButtonEvent(button)
            }
        default:
            // Pose, view, and other VR-only events are expected here on modern headsets.
            break
        }
    }

    /// EventStream payloads use the RPC notify/request wrapper, unlike the raw
    /// `EventMessage` framing used by the PICOConnect switch channel.
    public static func decodeEventStreamEvent(_ data: Data) -> EventMessage? {
        if let first = data.first, first == 0x08 || first == 0x12 || first == 0x1A,
           let ev = try? EventMessage.decode(from: data), !ev.eventType.isEmpty {
            return ev
        }
        guard let rpc = try? RpcPacket.decode(data) else { return nil }
        let payload: Data
        switch rpc {
        case .notify(_, let body):
            payload = body
        case .raw(let body):
            payload = body
        case .response(let resp):
            payload = resp.body
        case .request(let req):
            payload = req.body
        }
        guard let ev = try? EventMessage.decode(from: payload), !ev.eventType.isEmpty else { return nil }
        return ev
    }

    private func allocMediaChannel() -> UInt8 {
        let ch = nextMediaChannel
        nextMediaChannel = nextMediaChannel < 200 ? nextMediaChannel + 1 : 2
        return ch
    }

    private func sendCurrentDesktopSessionParam() {
        // Ensure desktop EventStream exists (PICO headsets require `event_streams.len() == 1`)
        if desktopEventStream == nil {
            let evCh = allocMediaChannel()
            desktopEventChannel = evCh
            desktopEventStream = EventStreamParam(
                streamID: Data(UUID().uuidString.utf8),
                connectionConfig: ConnectionConfig(connectionType: 2, direction: 3, channel: UInt32(evCh))
            )
        }

        let sortedKeys = activeVideoStreamParams.keys.sorted()
        let allVideos = sortedKeys.compactMap { activeVideoStreamParams[$0] }

        var sp = SessionParam()
        sp.sessionID = desktopSessionID
        sp.descriptionBytes = Data("desktop".utf8)
        sp.connectionType = 2
        sp.audioStreams = allVideos.isEmpty ? [] : activeAudioStreamParams
        sp.videoStreams = allVideos
        if let es = desktopEventStream {
            sp.eventStreams = [es]
        }

        var setReq = SetStreamingSessionParamRequest()
        setReq.requestID = Data(UUID().uuidString.utf8)
        setReq.contentType = allVideos.isEmpty ? 0 : 1 // 0=kStreamingContentNone, 1=kStreamingContentDesktop
        setReq.sessionParam = sp
        setReq.configJson = Data(connectionConfigJSON().utf8)
        sendSwitchEvent(eventType: PicoEventType.setStreamingSessionParamRequest, payload: setReq.encode())
    }

    private func startDesktopStreaming(request: StartDisplayStreamingRequest, responseEventType: String) {
        let requestedParams: [DisplayStreamingParam] = request.streamingParams.isEmpty
            ? {
                var p = DisplayStreamingParam()
                p.displayID = displayManager.listDisplays().first?.displayIDString ?? "1"
                return [p]
            }()
            : request.streamingParams

        var appliedParams: [DisplayStreamingParam] = []
        var newlyStarted: [(MacDisplayDescriptor, ScreenCaptureStreamer, Int, Int, Int, Int, VideoCodecType, Bool)] = []

        for reqParam in requestedParams {
            guard let target = displayManager.findDisplay(idString: reqParam.displayID) else {
                continue
            }
            // Stop existing streamer for this display if restarting
            stopStream(displayID: target.displayIDString)

            let vch = allocMediaChannel()
            let includeAudio = config.shouldStreamAudioToHeadset && activeAudioStreamParams.isEmpty
            let ach: UInt8? = includeAudio ? allocMediaChannel() : nil

            let reqW = Int(reqParam.resolution?.width ?? 0)
            let reqH = Int(reqParam.resolution?.height ?? 0)
            let width = (reqW >= 320 ? min(reqW, target.pixelWidth) : target.pixelWidth) & ~1
            let height = (reqH >= 240 ? min(reqH, target.pixelHeight) : target.pixelHeight) & ~1
            let rawFps = reqParam.frameRate > 1000 ? Int((reqParam.frameRate + 500) / 1000) : Int(reqParam.frameRate)
            let fps = rawFps > 0 ? min(max(15, rawFps), config.fps) : config.fps
            let bitrate = reqParam.bitrateKbps > 0
                ? min(max(4_000, Int(reqParam.bitrateKbps)), config.clampedBitrateKbps)
                : config.clampedBitrateKbps
            let codec = config.codec

            let streamID = Data(UUID().uuidString.utf8)
            var vs = VideoStreamParam()
            vs.streamID = streamID
            vs.descriptionBytes = Data(target.displayIDString.utf8)
            vs.videoCodecConfig = VideoCodecConfig(
                videoCodecType: codec == .avc ? 1 : 2,
                width: Int32(width),
                height: Int32(height),
                bitrateKbps: Int32(bitrate),
                fps: Int32(fps),
                gop: UInt32(fps)
            )
            vs.connectionConfig = ConnectionConfig(connectionType: 2, direction: 1, channel: UInt32(vch))
            vs.packageConfig = PackageConfig(packetType: config.protocolFlavor.usesLegacy48ByteVideoHeader ? 3 : 4)
            vs.renderWidth = Int32(width)
            vs.renderHeight = Int32(height)
            vs.effectiveWidth = Int32(width)
            vs.effectiveHeight = Int32(height)
            activeVideoStreamParams[target.displayIDString] = vs

            if let ach {
                let spk = AudioStreamParam(
                    streamID: Data(UUID().uuidString.utf8),
                    audioCodecConfig: AudioCodecConfig(),
                    connectionConfig: ConnectionConfig(connectionType: 2, direction: 1, channel: UInt32(ach)),
                    packageConfig: PackageConfig(packetType: 3)
                )
                activeAudioStreamParams = [spk]
            }

            let packetFormat: VideoPacketFormat = config.protocolFlavor.usesLegacy48ByteVideoHeader
                ? .dynamicLegacy
                : .dynamicExtension
            let streamer = ScreenCaptureStreamer(
                displayID: target.cgDisplayID,
                displayIDString: target.displayIDString,
                videoChannel: vch,
                audioChannel: ach,
                packetFormat: packetFormat
            )
            streamer.onLog = { [weak self] msg in
                self?.log(msg)
            }
            streamer.onVideoPacket = { [weak self] ch, payload in
                self?.connection.trySendVideo(channel: ch, payload: payload) ?? false
            }
            streamer.onAudioPacket = { [weak self] ch, pcm in
                _ = self?.connection.trySendAudio(channel: ch, payload: pcm)
            }

            activeStreamers[target.displayIDString] = streamer
            streamIDToDisplay[streamID] = target.displayIDString
            videoChannelToDisplay[vch] = target.displayIDString
            newlyStarted.append((target, streamer, width, height, fps, bitrate, codec, ach != nil))

            var applied = reqParam
            applied.displayID = target.displayIDString
            applied.resolution = DisplayResolution(width: Float(width), height: Float(height), scale: 1.0)
            applied.frameRate = Int32(fps)
            applied.bitrateKbps = Int32(bitrate)
            applied.reason = .ok
            appliedParams.append(applied)
        }

        // Send full `SetStreamingSessionParamRequest` (preserving ALL active displays) BEFORE replying `StartDisplayStreamingResponse`
        sendCurrentDesktopSessionParam()

        let resp = DisplayStreamingResponse(
            requestID: request.requestID,
            result: appliedParams.isEmpty ? Reason(resultCode: -1, descriptionText: "No matching display") : .ok,
            streamingParams: appliedParams
        )
        sendSwitchEvent(eventType: responseEventType, payload: resp.encode())

        if !newlyStarted.isEmpty && config.shouldMuteMacWhileStreaming {
            audioMuteController.muteIfNeeded { [weak self] msg in self?.log(msg) }
        }

        for (target, streamer, width, height, fps, bitrate, codec, hasAudio) in newlyStarted {
            Task {
                do {
                    try await streamer.start(
                        width: width,
                        height: height,
                        fps: fps,
                        bitrateKbps: bitrate,
                        codec: codec,
                        captureAudio: hasAudio
                    )
                    self.log("Started streaming display \(target.name) (\(width)x\(height)@\(fps)fps, \(bitrate)kbps, \(codec.rawValue))")
                    self.emitStatus(connected: true)
                } catch {
                    self.log("Failed to start ScreenCaptureKit stream: \(error.localizedDescription)")
                }
            }
        }
    }

    private func stopStream(displayID: String) {
        let key = displayID.isEmpty ? activeStreamers.keys.first : displayID
        guard let k = key, let streamer = activeStreamers.removeValue(forKey: k) else { return }
        activeVideoStreamParams.removeValue(forKey: k)
        if activeStreamers.isEmpty {
            activeAudioStreamParams.removeAll()
            audioMuteController.restoreIfNeeded { [weak self] msg in self?.log(msg) }
        }
        videoChannelToDisplay = videoChannelToDisplay.filter { $0.value != k }
        streamIDToDisplay = streamIDToDisplay.filter { $0.value != k }
        Task {
            await streamer.stop()
        }
        emitStatus(connected: true)
    }

    private func stopAllStreams() {
        let all = Array(activeStreamers.values)
        activeStreamers.removeAll()
        activeVideoStreamParams.removeAll()
        activeAudioStreamParams.removeAll()
        audioMuteController.restoreIfNeeded { [weak self] msg in self?.log(msg) }
        videoChannelToDisplay.removeAll()
        streamIDToDisplay.removeAll()
        Task {
            for s in all {
                await s.stop()
            }
        }
        emitStatus(connected: appConnected)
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
