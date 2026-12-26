import Foundation

// Strongly-typed Protobuf message definitions matching `proto/` from `pico-connect-linux`.
// Field numbers and wire types match the official PICO Connect v20.6.7 & 10.6.x schemas.

// MARK: - Discovery (`broadcast_message.proto`)

public struct BroadcastMessage: ProtoMessage {
    public var password: String = ""
    public var id: String = ""
    public var port: UInt32 = 0

    public init() {}
    public init(password: String, id: String, port: UInt32) {
        self.password = password
        self.id = id
        self.port = port
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, password)
        w.writeString(field: 2, id)
        w.writeUInt32(field: 3, port)
        return w.data
    }

    public static func decode(from data: Data) throws -> BroadcastMessage {
        var r = ProtoReader(data)
        var msg = BroadcastMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.password = try r.readString()
            case 2: msg.id = try r.readString()
            case 3: msg.port = try r.readUInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - RPC Base (`request_base.proto`, `event/event.proto`, `common.proto`)

public struct RpcRequest: ProtoMessage {
    public var cmdID: Int32 = 0
    public var requestID: Int32 = 0
    public var body: Data = Data()

    public init() {}
    public init(cmdID: Int32, requestID: Int32, body: Data = Data()) {
        self.cmdID = cmdID
        self.requestID = requestID
        self.body = body
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, cmdID)
        w.writeInt32(field: 2, requestID)
        w.writeBytes(field: 3, body)
        return w.data
    }

    public static func decode(from data: Data) throws -> RpcRequest {
        var r = ProtoReader(data)
        var msg = RpcRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.cmdID = try r.readInt32()
            case 2: msg.requestID = try r.readInt32()
            case 3: msg.body = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct RpcResponse: ProtoMessage {
    public var cmdID: Int32 = 0
    public var requestID: Int32 = 0
    public var result: Int32 = 0
    public var body: Data = Data()

    public init() {}
    public init(cmdID: Int32, requestID: Int32, result: Int32 = 0, body: Data = Data()) {
        self.cmdID = cmdID
        self.requestID = requestID
        self.result = result
        self.body = body
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, cmdID)
        w.writeInt32(field: 2, requestID)
        w.writeInt32(field: 3, result)
        w.writeBytes(field: 4, body)
        return w.data
    }

    public static func decode(from data: Data) throws -> RpcResponse {
        var r = ProtoReader(data)
        var msg = RpcResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.cmdID = try r.readInt32()
            case 2: msg.requestID = try r.readInt32()
            case 3: msg.result = try r.readInt32()
            case 4: msg.body = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct EventMessage: ProtoMessage {
    public var eventType: String = ""
    public var payload: Data = Data()
    public var id: String = ""

    public init() {}
    public init(eventType: String, payload: Data = Data(), id: String = "") {
        self.eventType = eventType
        self.payload = payload
        self.id = id
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, eventType)
        w.writeBytes(field: 2, payload)
        w.writeString(field: 3, id)
        return w.data
    }

    public static func decode(from data: Data) throws -> EventMessage {
        var r = ProtoReader(data)
        var msg = EventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.eventType = try r.readString()
            case 2: msg.payload = try r.readBytes()
            case 3: msg.id = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct Reason: ProtoMessage {
    public var resultCode: Int32 = 0
    public var descriptionText: String = ""

    public init() {}
    public init(resultCode: Int32 = 0, descriptionText: String = "") {
        self.resultCode = resultCode
        self.descriptionText = descriptionText
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, resultCode)
        w.writeString(field: 2, descriptionText)
        return w.data
    }

    public static func decode(from data: Data) throws -> Reason {
        var r = ProtoReader(data)
        var msg = Reason()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.resultCode = try r.readInt32()
            case 2: msg.descriptionText = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct ProtoVector3: ProtoMessage {
    public var x: Float = 0
    public var y: Float = 0
    public var z: Float = 0

    public init() {}
    public init(x: Float, y: Float, z: Float = 0) {
        self.x = x
        self.y = y
        self.z = z
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeFloat(field: 1, x)
        w.writeFloat(field: 2, y)
        w.writeFloat(field: 3, z)
        return w.data
    }

    public static func decode(from data: Data) throws -> ProtoVector3 {
        var r = ProtoReader(data)
        var msg = ProtoVector3()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.x = try r.readFloat()
            case 2: msg.y = try r.readFloat()
            case 3: msg.z = try r.readFloat()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - Service & Peer Handshake (`service.proto`, `client.proto`, `session.proto`)

public struct AppInfo: ProtoMessage {
    public var platformType: String = "darwin"
    public var appVersionCode: Int32 = 10
    public var appVersionName: String = "20.6.7.8"

    public init() {}
    public init(platformType: String = "darwin", appVersionCode: Int32 = 10, appVersionName: String = "20.6.7.8") {
        self.platformType = platformType
        self.appVersionCode = appVersionCode
        self.appVersionName = appVersionName
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, platformType)
        w.writeInt32(field: 2, appVersionCode)
        w.writeString(field: 3, appVersionName)
        return w.data
    }

    public static func decode(from data: Data) throws -> AppInfo {
        var r = ProtoReader(data)
        var msg = AppInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.platformType = try r.readString()
            case 2: msg.appVersionCode = try r.readInt32()
            case 3: msg.appVersionName = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct PeerDeviceInfo: ProtoMessage {
    public var deviceID: String = ""
    public var deviceName: String = ""
    public var deviceOSType: String = "macOS"
    public var deviceOSVersion: String = ""
    public var productName: String = ""
    public var appInfo: AppInfo? = nil

    public init() {}
    public init(
        deviceID: String,
        deviceName: String,
        deviceOSType: String = "macOS",
        deviceOSVersion: String = "",
        productName: String = "Mac",
        appInfo: AppInfo? = AppInfo()
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceOSType = deviceOSType
        self.deviceOSVersion = deviceOSVersion
        self.productName = productName
        self.appInfo = appInfo
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, deviceID)
        w.writeString(field: 2, deviceName)
        w.writeString(field: 3, deviceOSType)
        w.writeString(field: 4, deviceOSVersion)
        w.writeString(field: 5, productName)
        w.writeMessage(field: 6, appInfo)
        return w.data
    }

    public static func decode(from data: Data) throws -> PeerDeviceInfo {
        var r = ProtoReader(data)
        var msg = PeerDeviceInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.deviceID = try r.readString()
            case 2: msg.deviceName = try r.readString()
            case 3: msg.deviceOSType = try r.readString()
            case 4: msg.deviceOSVersion = try r.readString()
            case 5: msg.productName = try r.readString()
            case 6: msg.appInfo = try AppInfo.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct ServiceInfo: ProtoMessage {
    public var serviceName: String = "StreamingServiceExternal"
    public var serviceVersion: String = "2.5.6.7"
    public var serviceType: Int32 = 1 // kStreamingServiceMRExternal

    public init() {}
    public init(serviceName: String = "StreamingServiceExternal", serviceVersion: String = "2.5.6.7", serviceType: Int32 = 1) {
        self.serviceName = serviceName
        self.serviceVersion = serviceVersion
        self.serviceType = serviceType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, serviceName)
        w.writeString(field: 2, serviceVersion)
        w.writeInt32(field: 3, serviceType)
        return w.data
    }

    public static func decode(from data: Data) throws -> ServiceInfo {
        var r = ProtoReader(data)
        var msg = ServiceInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.serviceName = try r.readString()
            case 2: msg.serviceVersion = try r.readString()
            case 3: msg.serviceType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct ConnectPeerServiceReq: ProtoMessage {
    public var deviceInfo: PeerDeviceInfo? = nil
    public var serviceInfo: ServiceInfo? = nil
    public var connectionID: String = ""

    public init() {}
    public init(deviceInfo: PeerDeviceInfo?, serviceInfo: ServiceInfo?, connectionID: String) {
        self.deviceInfo = deviceInfo
        self.serviceInfo = serviceInfo
        self.connectionID = connectionID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, deviceInfo)
        w.writeMessage(field: 2, serviceInfo)
        w.writeString(field: 3, connectionID)
        return w.data
    }

    public static func decode(from data: Data) throws -> ConnectPeerServiceReq {
        var r = ProtoReader(data)
        var msg = ConnectPeerServiceReq()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.deviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 2: msg.serviceInfo = try ServiceInfo.decode(from: r.readBytes())
            case 3: msg.connectionID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct ConnectPeerServiceResp: ProtoMessage {
    public var deviceInfo: PeerDeviceInfo? = nil
    public var serviceInfo: ServiceInfo? = nil
    public var connectionID: String = ""

    public init() {}
    public init(deviceInfo: PeerDeviceInfo?, serviceInfo: ServiceInfo?, connectionID: String) {
        self.deviceInfo = deviceInfo
        self.serviceInfo = serviceInfo
        self.connectionID = connectionID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, deviceInfo)
        w.writeMessage(field: 2, serviceInfo)
        w.writeString(field: 3, connectionID)
        return w.data
    }

    public static func decode(from data: Data) throws -> ConnectPeerServiceResp {
        var r = ProtoReader(data)
        var msg = ConnectPeerServiceResp()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.deviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 2: msg.serviceInfo = try ServiceInfo.decode(from: r.readBytes())
            case 3: msg.connectionID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct AllocateSwitchChannelEvent: ProtoMessage {
    public var switchType: String = "PICOConnect"
    public var channelID: UInt32 = 0

    public init() {}
    public init(switchType: String = "PICOConnect", channelID: UInt32) {
        self.switchType = switchType
        self.channelID = channelID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, switchType)
        w.writeUInt32(field: 2, channelID)
        return w.data
    }

    public static func decode(from data: Data) throws -> AllocateSwitchChannelEvent {
        var r = ProtoReader(data)
        var msg = AllocateSwitchChannelEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.switchType = try r.readString()
            case 2: msg.channelID = try r.readUInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct ClockSyncMessage: ProtoMessage {
    public var clientSendNs: Int64 = 0
    public var serverRecvNs: Int64 = 0
    public var serverSendNs: Int64 = 0

    public init() {}
    public init(clientSendNs: Int64 = 0, serverRecvNs: Int64 = 0, serverSendNs: Int64 = 0) {
        self.clientSendNs = clientSendNs
        self.serverRecvNs = serverRecvNs
        self.serverSendNs = serverSendNs
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt64(field: 1, clientSendNs)
        w.writeInt64(field: 2, serverRecvNs)
        w.writeInt64(field: 3, serverSendNs)
        return w.data
    }

    public static func decode(from data: Data) throws -> ClockSyncMessage {
        var r = ProtoReader(data)
        var msg = ClockSyncMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.clientSendNs = try r.readInt64()
            case 2: msg.serverRecvNs = try r.readInt64()
            case 3: msg.serverSendNs = try r.readInt64()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - PICO Connect Permission & Connection (`pico_connect.proto`)

public struct ResetConnectPermissionEvent: ProtoMessage {
    public var reason: Reason? = nil
    public var stateType: Int32 = 1 // 1 = Idle

    public init() {}
    public init(reason: Reason?, stateType: Int32 = 1) {
        self.reason = reason
        self.stateType = stateType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, reason)
        w.writeInt32(field: 2, stateType)
        return w.data
    }

    public static func decode(from data: Data) throws -> ResetConnectPermissionEvent {
        var r = ProtoReader(data)
        var msg = ResetConnectPermissionEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.reason = try Reason.decode(from: r.readBytes())
            case 2: msg.stateType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct GenericEventResponse: ProtoMessage {
    public var result: Int32 = 0
    public var reason: Reason? = nil

    public init() {}
    public init(result: Int32 = 0, reason: Reason? = nil) {
        self.result = result
        self.reason = reason
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, result)
        w.writeMessage(field: 2, reason)
        return w.data
    }

    public static func decode(from data: Data) throws -> GenericEventResponse {
        var r = ProtoReader(data)
        var msg = GenericEventResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.result = try r.readInt32()
            case 2: msg.reason = try Reason.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct ClipboardUpdateEvent: ProtoMessage {
    public var content: String = ""
    public var contentType: Int32 = 1 // text/plain

    public init() {}
    public init(content: String, contentType: Int32 = 1) {
        self.content = content
        self.contentType = contentType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, content)
        w.writeInt32(field: 2, contentType)
        return w.data
    }

    public static func decode(from data: Data) throws -> ClipboardUpdateEvent {
        var r = ProtoReader(data)
        var msg = ClipboardUpdateEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.content = try r.readString()
            case 2: msg.contentType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - Desktop Display & Streaming (`desktop.proto`)

public struct DisplayResolution: ProtoMessage {
    public var width: Float = 0
    public var height: Float = 0
    public var scale: Float = 1.0

    public init() {}
    public init(width: Float, height: Float, scale: Float = 1.0) {
        self.width = width
        self.height = height
        self.scale = scale
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeFloat(field: 1, width)
        w.writeFloat(field: 2, height)
        w.writeFloat(field: 3, scale)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayResolution {
        var r = ProtoReader(data)
        var msg = DisplayResolution()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.width = try r.readFloat()
            case 2: msg.height = try r.readFloat()
            case 3: msg.scale = try r.readFloat()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct DisplayInfo: ProtoMessage {
    public static let typePhysical: Int32 = 1
    public static let typeVirtual: Int32 = 2

    public var displayID: String = ""
    public var displayType: Int32 = 1
    public var displayName: String = ""
    public var isPrimary: Bool = false
    public var originX: Float = 0
    public var originY: Float = 0
    public var currentResolution: DisplayResolution? = nil
    public var supportedResolutions: [DisplayResolution] = []
    public var refreshRate: Float = 60.0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, displayID)
        w.writeInt32(field: 2, displayType)
        w.writeString(field: 3, displayName)
        w.writeBool(field: 4, isPrimary)
        w.writeFloat(field: 5, originX)
        w.writeFloat(field: 6, originY)
        w.writeMessage(field: 7, currentResolution)
        for res in supportedResolutions {
            w.writeMessage(field: 8, res)
        }
        w.writeFloat(field: 9, refreshRate)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayInfo {
        var r = ProtoReader(data)
        var msg = DisplayInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.displayID = try r.readString()
            case 2: msg.displayType = try r.readInt32()
            case 3: msg.displayName = try r.readString()
            case 4: msg.isPrimary = try r.readBool()
            case 5: msg.originX = try r.readFloat()
            case 6: msg.originY = try r.readFloat()
            case 7: msg.currentResolution = try DisplayResolution.decode(from: r.readBytes())
            case 8: msg.supportedResolutions.append(try DisplayResolution.decode(from: r.readBytes()))
            case 9: msg.refreshRate = try r.readFloat()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct DisplayListEvent: ProtoMessage {
    public var displays: [DisplayInfo] = []

    public init() {}
    public init(displays: [DisplayInfo]) {
        self.displays = displays
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        for d in displays {
            w.writeMessage(field: 1, d)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayListEvent {
        var r = ProtoReader(data)
        var msg = DisplayListEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.displays.append(try DisplayInfo.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct DisplayActionRequest: ProtoMessage {
    public var displayID: String = ""
    public var resolution: DisplayResolution? = nil
    public var width: Int32 = 0
    public var height: Int32 = 0
    public var fps: Int32 = 0
    public var bitrateKbps: Int32 = 0
    public var codecType: Int32 = 0 // 0=auto/H265, 1=H264, 2=H265

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, displayID)
        w.writeMessage(field: 2, resolution)
        w.writeInt32(field: 3, width)
        w.writeInt32(field: 4, height)
        w.writeInt32(field: 5, fps)
        w.writeInt32(field: 6, bitrateKbps)
        w.writeInt32(field: 7, codecType)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayActionRequest {
        var r = ProtoReader(data)
        var msg = DisplayActionRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.displayID = try r.readString()
            case 2: msg.resolution = try DisplayResolution.decode(from: r.readBytes())
            case 3: msg.width = try r.readInt32()
            case 4: msg.height = try r.readInt32()
            case 5: msg.fps = try r.readInt32()
            case 6: msg.bitrateKbps = try r.readInt32()
            case 7: msg.codecType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct StreamChannelAssignment: ProtoMessage {
    public var streamID: String = ""
    public var streamType: Int32 = 0 // 1=video, 2=audio, 3=event
    public var channelID: UInt32 = 0

    public init() {}
    public init(streamID: String, streamType: Int32, channelID: UInt32) {
        self.streamID = streamID
        self.streamType = streamType
        self.channelID = channelID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, streamID)
        w.writeInt32(field: 2, streamType)
        w.writeUInt32(field: 3, channelID)
        return w.data
    }

    public static func decode(from data: Data) throws -> StreamChannelAssignment {
        var r = ProtoReader(data)
        var msg = StreamChannelAssignment()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.streamID = try r.readString()
            case 2: msg.streamType = try r.readInt32()
            case 3: msg.channelID = try r.readUInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct StreamingSessionParamResponse: ProtoMessage {
    public var result: Int32 = 0
    public var streams: [StreamChannelAssignment] = []

    public init() {}
    public init(result: Int32 = 0, streams: [StreamChannelAssignment] = []) {
        self.result = result
        self.streams = streams
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, result)
        for s in streams {
            w.writeMessage(field: 2, s)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> StreamingSessionParamResponse {
        var r = ProtoReader(data)
        var msg = StreamingSessionParamResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.result = try r.readInt32()
            case 2: msg.streams.append(try StreamChannelAssignment.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - Input Events (`desktop.proto`)

public struct MotionEventMessage: ProtoMessage {
    public var displayID: String = ""
    public var actionEvent: Int32 = 0
    public var normalizedX: Float = 0
    public var normalizedY: Float = 0
    public var axisType: Int32 = 0
    public var axisValue: Int32 = 0
    public var deviceID: Int32 = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, displayID)
        w.writeInt32(field: 2, actionEvent)
        w.writeFloat(field: 3, normalizedX)
        w.writeFloat(field: 4, normalizedY)
        w.writeInt32(field: 5, axisType)
        w.writeInt32(field: 6, axisValue)
        w.writeInt32(field: 7, deviceID)
        return w.data
    }

    public static func decode(from data: Data) throws -> MotionEventMessage {
        var r = ProtoReader(data)
        var msg = MotionEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.displayID = try r.readString()
            case 2: msg.actionEvent = try r.readInt32()
            case 3: msg.normalizedX = try r.readFloat()
            case 4: msg.normalizedY = try r.readFloat()
            case 5: msg.axisType = try r.readInt32()
            case 6: msg.axisValue = try r.readInt32()
            case 7: msg.deviceID = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public enum InputDeviceKind: Int32, Sendable {
    case none = 0
    case mouse = 1
    case keyboardWindows = 2
    case keyboardApple = 3
    case keyboardAndroid = 4
    case keyboardUInput = 5
}

public struct InputDeviceEventMessage: ProtoMessage {
    public var type: Int32 = 0
    public var keycode: Int32 = 0
    public var down: Bool = false
    public var relative: ProtoVector3? = nil
    public var absolute: ProtoVector3? = nil

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, type)
        w.writeInt32(field: 2, keycode)
        w.writeBool(field: 3, down)
        w.writeMessage(field: 4, relative)
        w.writeMessage(field: 5, absolute)
        return w.data
    }

    public static func decode(from data: Data) throws -> InputDeviceEventMessage {
        var r = ProtoReader(data)
        var msg = InputDeviceEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.type = try r.readInt32()
            case 2: msg.keycode = try r.readInt32()
            case 3: msg.down = try r.readBool()
            case 4: msg.relative = try ProtoVector3.decode(from: r.readBytes())
            case 5: msg.absolute = try ProtoVector3.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}
