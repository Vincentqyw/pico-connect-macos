import Foundation

// Strongly-typed Protobuf message definitions aligned 1:1 with the official
// PICO Connect v20.6.7 & 10.6.x `.proto` schemas in `proto/ps_rpc/`.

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

/// `ps_rpc.Request`: `uint32 cmd_id = 1; uint32 request_id = 2; bytes body = 3;`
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
        w.writeUInt32(field: 1, UInt32(bitPattern: cmdID))
        w.writeUInt32(field: 2, UInt32(bitPattern: requestID))
        w.writeBytes(field: 3, body)
        return w.data
    }

    public static func decode(from data: Data) throws -> RpcRequest {
        var r = ProtoReader(data)
        var msg = RpcRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.cmdID = Int32(bitPattern: try r.readUInt32())
            case 2: msg.requestID = Int32(bitPattern: try r.readUInt32())
            case 3: msg.body = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.Response`: `uint32 request_id = 1; int32 error_code = 2; bytes body = 3;`
public struct RpcResponse: ProtoMessage {
    public var requestID: Int32 = 0
    public var errorCode: Int32 = 0
    public var body: Data = Data()

    public init() {}
    public init(requestID: Int32, errorCode: Int32 = 0, body: Data = Data()) {
        self.requestID = requestID
        self.errorCode = errorCode
        self.body = body
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeUInt32(field: 1, UInt32(bitPattern: requestID))
        w.writeInt32(field: 2, errorCode)
        w.writeBytes(field: 3, body)
        return w.data
    }

    public static func decode(from data: Data) throws -> RpcResponse {
        var r = ProtoReader(data)
        var msg = RpcResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.requestID = Int32(bitPattern: try r.readUInt32())
            case 2: msg.errorCode = try r.readInt32()
            case 3: msg.body = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.EventMessage`: `int32 event_id = 1; bytes event_type = 2; bytes contents = 3;`
public struct EventMessage: ProtoMessage {
    public var eventID: Int32 = 0
    public var eventType: String = ""
    public var contents: Data = Data()

    public init() {}
    public init(eventID: Int32 = 0, eventType: String, contents: Data = Data()) {
        self.eventID = eventID
        self.eventType = eventType
        self.contents = contents
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, eventID)
        w.writeBytes(field: 2, Data(eventType.utf8))
        w.writeBytes(field: 3, contents)
        return w.data
    }

    public static func decode(from data: Data) throws -> EventMessage {
        var r = ProtoReader(data)
        var msg = EventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.eventID = try r.readInt32()
            case 2:
                let raw = try r.readBytes()
                msg.eventType = String(decoding: raw, as: UTF8.self)
            case 3: msg.contents = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.Result`: `int32 result_code = 1; string description = 2;`
public struct Reason: ProtoMessage {
    public var resultCode: Int32 = 0
    public var descriptionText: String = ""

    public init() {}
    public init(resultCode: Int32 = 0, descriptionText: String = "") {
        self.resultCode = resultCode
        self.descriptionText = descriptionText
    }

    public static var ok: Reason {
        Reason(resultCode: 0, descriptionText: "Success")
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

// MARK: - Service & Peer Handshake (`common.proto`, `service.proto`)

/// `ps_rpc.DeviceInfo`: `device_id=1, device_name=2, device_os_type=3, device_version=4`
public struct PeerDeviceInfo: ProtoMessage {
    public var deviceID: String = ""
    public var deviceName: String = ""
    public var deviceOSType: String = "macOS"
    public var deviceVersion: String = ""

    public init() {}
    public init(
        deviceID: String,
        deviceName: String,
        deviceOSType: String = "macOS",
        deviceVersion: String = ""
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceOSType = deviceOSType
        self.deviceVersion = deviceVersion
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, deviceID)
        w.writeString(field: 2, deviceName)
        w.writeString(field: 3, deviceOSType)
        w.writeString(field: 4, deviceVersion)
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
            case 4: msg.deviceVersion = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.ServiceInfo`: `service_id=1, service_name=2, service_version=3, service_type=4`
public struct ServiceInfo: ProtoMessage {
    public var serviceID: String = ""
    public var serviceName: String = "StreamingServiceExternal"
    public var serviceVersion: String = "2.5.6.7"
    public var serviceType: Int32 = 1 // kStreamingServiceMRExternal

    public init() {}
    public init(
        serviceID: String = "",
        serviceName: String = "StreamingServiceExternal",
        serviceVersion: String = "2.5.6.7",
        serviceType: Int32 = 1
    ) {
        self.serviceID = serviceID
        self.serviceName = serviceName
        self.serviceVersion = serviceVersion
        self.serviceType = serviceType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, serviceID)
        w.writeString(field: 2, serviceName)
        w.writeString(field: 3, serviceVersion)
        w.writeInt32(field: 4, serviceType)
        return w.data
    }

    public static func decode(from data: Data) throws -> ServiceInfo {
        var r = ProtoReader(data)
        var msg = ServiceInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.serviceID = try r.readString()
            case 2: msg.serviceName = try r.readString()
            case 3: msg.serviceVersion = try r.readString()
            case 4: msg.serviceType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.ConnectPeerServiceReq`: `device_info=1, service_info=2, connection_id=3, telemetry_trace_id=4`
public struct ConnectPeerServiceReq: ProtoMessage {
    public var deviceInfo: PeerDeviceInfo? = nil
    public var serviceInfo: ServiceInfo? = nil
    public var connectionID: String = ""
    public var telemetryTraceID: String = ""

    public init() {}
    public init(
        deviceInfo: PeerDeviceInfo?,
        serviceInfo: ServiceInfo?,
        connectionID: String,
        telemetryTraceID: String = UUID().uuidString
    ) {
        self.deviceInfo = deviceInfo
        self.serviceInfo = serviceInfo
        self.connectionID = connectionID
        self.telemetryTraceID = telemetryTraceID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, deviceInfo)
        w.writeMessage(field: 2, serviceInfo)
        w.writeString(field: 3, connectionID)
        w.writeString(field: 4, telemetryTraceID)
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
            case 4: msg.telemetryTraceID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.ConnectPeerServiceResp`: `result=1, device_info=2, service_info=3, connection_id=4, telemetry_trace_id=5`
public struct ConnectPeerServiceResp: ProtoMessage {
    public var result: Reason? = nil
    public var deviceInfo: PeerDeviceInfo? = nil
    public var serviceInfo: ServiceInfo? = nil
    public var connectionID: String = ""
    public var telemetryTraceID: String = ""

    public init() {}
    public init(
        result: Reason? = .ok,
        deviceInfo: PeerDeviceInfo?,
        serviceInfo: ServiceInfo?,
        connectionID: String,
        telemetryTraceID: String = ""
    ) {
        self.result = result
        self.deviceInfo = deviceInfo
        self.serviceInfo = serviceInfo
        self.connectionID = connectionID
        self.telemetryTraceID = telemetryTraceID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, result)
        w.writeMessage(field: 2, deviceInfo)
        w.writeMessage(field: 3, serviceInfo)
        w.writeString(field: 4, connectionID)
        w.writeString(field: 5, telemetryTraceID)
        return w.data
    }

    public static func decode(from data: Data) throws -> ConnectPeerServiceResp {
        var r = ProtoReader(data)
        var msg = ConnectPeerServiceResp()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.result = try Reason.decode(from: r.readBytes())
            case 2: msg.deviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 3: msg.serviceInfo = try ServiceInfo.decode(from: r.readBytes())
            case 4: msg.connectionID = try r.readString()
            case 5: msg.telemetryTraceID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.KeepAliveReq` / `KeepAliveResp`
public struct KeepAliveMessage: ProtoMessage {
    public var timestamp: Int64 = 0
    public var serviceID: String = ""
    public var connectionID: String = ""
    public var serviceVersion: String = "2.5.6.7"

    public init() {}
    public init(timestamp: Int64, serviceID: String, connectionID: String, serviceVersion: String = "2.5.6.7") {
        self.timestamp = timestamp
        self.serviceID = serviceID
        self.connectionID = connectionID
        self.serviceVersion = serviceVersion
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt64(field: 1, timestamp)
        w.writeString(field: 2, serviceID)
        w.writeString(field: 3, connectionID)
        w.writeString(field: 4, serviceVersion)
        return w.data
    }

    public static func decode(from data: Data) throws -> KeepAliveMessage {
        var r = ProtoReader(data)
        var msg = KeepAliveMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.timestamp = try r.readInt64()
            case 2: msg.serviceID = try r.readString()
            case 3: msg.connectionID = try r.readString()
            case 4: msg.serviceVersion = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.ClockSyncReq` (`sequence=1, t1_us=2`) & `ClockSyncResp` (`sequence=1, t1_us=2, t2_us=3, t3_us=4`)
public struct ClockSyncMessage: ProtoMessage {
    public var sequence: UInt32 = 0
    public var t1Us: Int64 = 0
    public var t2Us: Int64 = 0
    public var t3Us: Int64 = 0

    public init() {}
    public init(sequence: UInt32 = 0, t1Us: Int64 = 0, t2Us: Int64 = 0, t3Us: Int64 = 0) {
        self.sequence = sequence
        self.t1Us = t1Us
        self.t2Us = t2Us
        self.t3Us = t3Us
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeUInt32(field: 1, sequence)
        w.writeInt64(field: 2, t1Us)
        w.writeInt64(field: 3, t2Us)
        w.writeInt64(field: 4, t3Us)
        return w.data
    }

    public static func decode(from data: Data) throws -> ClockSyncMessage {
        var r = ProtoReader(data)
        var msg = ClockSyncMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.sequence = try r.readUInt32()
            case 2: msg.t1Us = try r.readInt64()
            case 3: msg.t2Us = try r.readInt64()
            case 4: msg.t3Us = try r.readInt64()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.AllocateSwitchChannelEvent`: `switch_type=1, channel_id=2`
public struct AllocateSwitchChannelEvent: ProtoMessage {
    public var switchType: String = "PICOConnect"
    public var channelID: Int32 = 0

    public init() {}
    public init(switchType: String = "PICOConnect", channelID: Int32) {
        self.switchType = switchType
        self.channelID = channelID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 1, switchType)
        w.writeInt32(field: 2, channelID)
        return w.data
    }

    public static func decode(from data: Data) throws -> AllocateSwitchChannelEvent {
        var r = ProtoReader(data)
        var msg = AllocateSwitchChannelEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.switchType = try r.readString()
            case 2: msg.channelID = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - PICO Connect Permission & Connection (`pico_connect.proto`)

/// `ps_rpc.pico_connect.PICOConnectAppInfo`
public struct PICOConnectAppInfo: ProtoMessage {
    public var appVersionCode: Int32 = 10
    public var appVersionName: String = "20.6.7.8"
    public var platformType: String = "darwin"
    public var platformVersionName: String = "15.0"
    public var cpuModel: String = "Apple Silicon"
    public var memorySize: String = "16 GB"
    public var graphicsCard: String = "Apple GPU"
    public var deviceID: Data = Data()

    public init() {}
    public init(
        appVersionCode: Int32 = 10,
        appVersionName: String = "20.6.7.8",
        platformType: String = "darwin",
        platformVersionName: String = "15.0",
        cpuModel: String = "Apple Silicon",
        memorySize: String = "16 GB",
        graphicsCard: String = "Apple GPU",
        deviceID: Data = Data()
    ) {
        self.appVersionCode = appVersionCode
        self.appVersionName = appVersionName
        self.platformType = platformType
        self.platformVersionName = platformVersionName
        self.cpuModel = cpuModel
        self.memorySize = memorySize
        self.graphicsCard = graphicsCard
        self.deviceID = deviceID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1001, appVersionCode)
        w.writeString(field: 1002, appVersionName)
        w.writeString(field: 2001, platformType)
        w.writeString(field: 2002, platformVersionName)
        w.writeString(field: 3001, cpuModel)
        w.writeString(field: 3002, memorySize)
        w.writeString(field: 3003, graphicsCard)
        w.writeBytes(field: 4001, deviceID)
        return w.data
    }

    public static func decode(from data: Data) throws -> PICOConnectAppInfo {
        var r = ProtoReader(data)
        var msg = PICOConnectAppInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1001: msg.appVersionCode = try r.readInt32()
            case 1002: msg.appVersionName = try r.readString()
            case 2001: msg.platformType = try r.readString()
            case 2002: msg.platformVersionName = try r.readString()
            case 3001: msg.cpuModel = try r.readString()
            case 3002: msg.memorySize = try r.readString()
            case 3003: msg.graphicsCard = try r.readString()
            case 4001: msg.deviceID = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.ResetConnectPermissionEvent`: `reason=1, state_type=101`
public struct ResetConnectPermissionEvent: ProtoMessage {
    public var reason: Reason? = nil
    public var stateType: Int32 = 1 // kPICOConnectStateIdle

    public init() {}
    public init(reason: Reason?, stateType: Int32 = 1) {
        self.reason = reason
        self.stateType = stateType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, reason)
        w.writeInt32(field: 101, stateType)
        return w.data
    }

    public static func decode(from data: Data) throws -> ResetConnectPermissionEvent {
        var r = ProtoReader(data)
        var msg = ResetConnectPermissionEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.reason = try Reason.decode(from: r.readBytes())
            case 101: msg.stateType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.ApplyConnectPermissionRequest`: `device_info=101, connection_type=102, token=201`
public struct ApplyConnectPermissionRequest: ProtoMessage {
    public var deviceInfo: PeerDeviceInfo? = nil
    public var connectionType: Int32 = 2
    public var token: String = ""

    public init() {}
    public init(deviceInfo: PeerDeviceInfo? = nil, connectionType: Int32 = 2, token: String = "") {
        self.deviceInfo = deviceInfo
        self.connectionType = connectionType
        self.token = token
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 101, deviceInfo)
        w.writeInt32(field: 102, connectionType)
        w.writeString(field: 201, token)
        return w.data
    }

    public static func decode(from data: Data) throws -> ApplyConnectPermissionRequest {
        var r = ProtoReader(data)
        var msg = ApplyConnectPermissionRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.deviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 102: msg.connectionType = try r.readInt32()
            case 201: msg.token = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.ApplyConnectPermissionResponse`:
/// `result=101, device_info=102, connection_type=103, state_type=104, app_info=201, config_json_string=202`
public struct ApplyConnectPermissionResponse: ProtoMessage {
    public var result: Reason? = nil
    public var deviceInfo: PeerDeviceInfo? = nil
    public var connectionType: Int32 = 2 // kConnectionTcp
    public var stateType: Int32 = 1      // kPICOConnectStateIdle
    public var appInfo: PICOConnectAppInfo? = nil
    public var configJsonString: String = ""

    public init() {}
    public init(
        result: Reason? = .ok,
        deviceInfo: PeerDeviceInfo?,
        connectionType: Int32 = 2,
        stateType: Int32 = 1,
        appInfo: PICOConnectAppInfo?,
        configJsonString: String
    ) {
        self.result = result
        self.deviceInfo = deviceInfo
        self.connectionType = connectionType
        self.stateType = stateType
        self.appInfo = appInfo
        self.configJsonString = configJsonString
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 101, result)
        w.writeMessage(field: 102, deviceInfo)
        w.writeInt32(field: 103, connectionType)
        w.writeInt32(field: 104, stateType)
        w.writeMessage(field: 201, appInfo)
        w.writeString(field: 202, configJsonString)
        return w.data
    }

    public static func decode(from data: Data) throws -> ApplyConnectPermissionResponse {
        var r = ProtoReader(data)
        var msg = ApplyConnectPermissionResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.result = try Reason.decode(from: r.readBytes())
            case 102: msg.deviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 103: msg.connectionType = try r.readInt32()
            case 104: msg.stateType = try r.readInt32()
            case 201: msg.appInfo = try PICOConnectAppInfo.decode(from: r.readBytes())
            case 202: msg.configJsonString = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.ConnectToExternalDeviceRequest`
public struct ConnectToExternalDeviceRequest: ProtoMessage {
    public var externalDeviceInfo: PeerDeviceInfo? = nil
    public var connectionType: Int32 = 2
    public var localAddress: String = ""
    public var peerAddress: String = ""
    public var hmdDeviceInfo: PeerDeviceInfo? = nil
    public var appInfo: PICOConnectAppInfo? = nil

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, externalDeviceInfo)
        w.writeInt32(field: 2, connectionType)
        w.writeString(field: 3, localAddress)
        w.writeString(field: 4, peerAddress)
        w.writeMessage(field: 101, hmdDeviceInfo)
        w.writeMessage(field: 102, appInfo)
        return w.data
    }

    public static func decode(from data: Data) throws -> ConnectToExternalDeviceRequest {
        var r = ProtoReader(data)
        var msg = ConnectToExternalDeviceRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.externalDeviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 2: msg.connectionType = try r.readInt32()
            case 3: msg.localAddress = try r.readString()
            case 4: msg.peerAddress = try r.readString()
            case 101: msg.hmdDeviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 102: msg.appInfo = try PICOConnectAppInfo.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.ConnectToExternalDeviceResponse`:
/// `result=1, hmd_device_info=101, external_device_info=102, connection_type=103, state_type=201, config_json_str=202`
public struct ConnectToExternalDeviceResponse: ProtoMessage {
    public var result: Reason? = .ok
    public var hmdDeviceInfo: PeerDeviceInfo? = nil
    public var externalDeviceInfo: PeerDeviceInfo? = nil
    public var connectionType: Int32 = 2
    public var stateType: Int32 = 3 // kPICOConnectStateConnected
    public var configJsonStr: String = ""

    public init() {}
    public init(
        result: Reason? = .ok,
        hmdDeviceInfo: PeerDeviceInfo?,
        externalDeviceInfo: PeerDeviceInfo?,
        connectionType: Int32 = 2,
        stateType: Int32 = 3,
        configJsonStr: String = ""
    ) {
        self.result = result
        self.hmdDeviceInfo = hmdDeviceInfo
        self.externalDeviceInfo = externalDeviceInfo
        self.connectionType = connectionType
        self.stateType = stateType
        self.configJsonStr = configJsonStr
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, result)
        w.writeMessage(field: 101, hmdDeviceInfo)
        w.writeMessage(field: 102, externalDeviceInfo)
        w.writeInt32(field: 103, connectionType)
        w.writeInt32(field: 201, stateType)
        w.writeString(field: 202, configJsonStr)
        return w.data
    }

    public static func decode(from data: Data) throws -> ConnectToExternalDeviceResponse {
        var r = ProtoReader(data)
        var msg = ConnectToExternalDeviceResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.result = try Reason.decode(from: r.readBytes())
            case 101: msg.hmdDeviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 102: msg.externalDeviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 103: msg.connectionType = try r.readInt32()
            case 201: msg.stateType = try r.readInt32()
            case 202: msg.configJsonStr = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.DisconnectFromPeerDeviceResponse`
public struct DisconnectFromPeerDeviceResponse: ProtoMessage {
    public var result: Reason? = .ok
    public var hmdDeviceInfo: PeerDeviceInfo? = nil
    public var externalDeviceInfo: PeerDeviceInfo? = nil
    public var connectionType: Int32 = 2

    public init() {}
    public init(
        result: Reason? = .ok,
        hmdDeviceInfo: PeerDeviceInfo?,
        externalDeviceInfo: PeerDeviceInfo?,
        connectionType: Int32 = 2
    ) {
        self.result = result
        self.hmdDeviceInfo = hmdDeviceInfo
        self.externalDeviceInfo = externalDeviceInfo
        self.connectionType = connectionType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeMessage(field: 1, result)
        w.writeMessage(field: 101, hmdDeviceInfo)
        w.writeMessage(field: 102, externalDeviceInfo)
        w.writeInt32(field: 103, connectionType)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisconnectFromPeerDeviceResponse {
        var r = ProtoReader(data)
        var msg = DisconnectFromPeerDeviceResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.result = try Reason.decode(from: r.readBytes())
            case 101: msg.hmdDeviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 102: msg.externalDeviceInfo = try PeerDeviceInfo.decode(from: r.readBytes())
            case 103: msg.connectionType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.ClipboardUpdateEvent`: `index=1, mime_type=2, text=3, data=4`
public struct ClipboardUpdateEvent: ProtoMessage {
    public var index: Int32 = 0
    public var mimeType: String = "text/plain"
    public var text: String = ""
    public var data: Data = Data()

    public init() {}
    public init(index: Int32 = 0, mimeType: String = "text/plain", text: String, data: Data = Data()) {
        self.index = index
        self.mimeType = mimeType
        self.text = text
        self.data = data
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, index)
        w.writeString(field: 2, mimeType)
        w.writeString(field: 3, text)
        w.writeBytes(field: 4, data)
        return w.data
    }

    public static func decode(from data: Data) throws -> ClipboardUpdateEvent {
        var r = ProtoReader(data)
        var msg = ClipboardUpdateEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.index = try r.readInt32()
            case 2: msg.mimeType = try r.readString()
            case 3: msg.text = try r.readString()
            case 4: msg.data = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - Desktop Display & Streaming (`desktop.proto`)

/// `ps_rpc.pico_connect.Resolution`: `float width=1, float height=2, double scale=3`
public struct DisplayResolution: ProtoMessage {
    public var width: Float = 0
    public var height: Float = 0
    public var scale: Double = 1.0

    public init() {}
    public init(width: Float, height: Float, scale: Double = 1.0) {
        self.width = width
        self.height = height
        self.scale = scale
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeFloat(field: 1, width)
        w.writeFloat(field: 2, height)
        w.writeDouble(field: 3, scale)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayResolution {
        var r = ProtoReader(data)
        var msg = DisplayResolution()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.width = try r.readFloat()
            case 2: msg.height = try r.readFloat()
            case 3: msg.scale = try r.readDouble()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.DisplayInfo`:
/// `display_id=101, display_type=102, display_name=103, refresh_rate_khz=104, main_display=105,
///  connected=106, capturable=107, origin_x=201, origin_y=202, current_resolution=203,
///  resolution_list=204, rotation_clockwise_degree=205`
public struct DisplayInfo: ProtoMessage {
    public static let typePhysical: Int32 = 1
    public static let typeVirtual: Int32 = 2

    public var displayID: String = ""
    public var displayType: Int32 = 1
    public var displayName: String = ""
    public var refreshRateKhz: Int32 = 60_000
    public var isPrimary: Bool = false
    public var connected: Bool = true
    public var capturable: Bool = true
    public var originX: Float = 0
    public var originY: Float = 0
    public var currentResolution: DisplayResolution? = nil
    public var supportedResolutions: [DisplayResolution] = []
    public var rotationClockwiseDegree: Int32 = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, displayID)
        w.writeInt32(field: 102, displayType)
        w.writeString(field: 103, displayName)
        w.writeInt32(field: 104, refreshRateKhz)
        w.writeBool(field: 105, isPrimary)
        w.writeBool(field: 106, connected)
        w.writeBool(field: 107, capturable, omitDefault: false)
        w.writeFloat(field: 201, originX)
        w.writeFloat(field: 202, originY)
        w.writeMessage(field: 203, currentResolution)
        for res in supportedResolutions {
            w.writeMessage(field: 204, res)
        }
        w.writeInt32(field: 205, rotationClockwiseDegree)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayInfo {
        var r = ProtoReader(data)
        var msg = DisplayInfo()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.displayID = try r.readString()
            case 102: msg.displayType = try r.readInt32()
            case 103: msg.displayName = try r.readString()
            case 104: msg.refreshRateKhz = try r.readInt32()
            case 105: msg.isPrimary = try r.readBool()
            case 106: msg.connected = try r.readBool()
            case 107: msg.capturable = try r.readBool()
            case 201: msg.originX = try r.readFloat()
            case 202: msg.originY = try r.readFloat()
            case 203: msg.currentResolution = try DisplayResolution.decode(from: r.readBytes())
            case 204: msg.supportedResolutions.append(try DisplayResolution.decode(from: r.readBytes()))
            case 205: msg.rotationClockwiseDegree = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.UpdateDisplayLayoutEvent`: `repeated DisplayInfo display_info = 101;`
public struct UpdateDisplayLayoutEvent: ProtoMessage {
    public var displays: [DisplayInfo] = []

    public init() {}
    public init(displays: [DisplayInfo]) {
        self.displays = displays
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        for d in displays {
            w.writeMessage(field: 101, d)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> UpdateDisplayLayoutEvent {
        var r = ProtoReader(data)
        var msg = UpdateDisplayLayoutEvent()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.displays.append(try DisplayInfo.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// Request ID wrapper (`request_id = 101`) shared by `StartDisplayDetectRequest`, `StopDisplayDetectRequest`, `GetSteamVRStateRequest`, etc.
public struct SimpleRequestID: ProtoMessage {
    public var requestID: String = ""

    public init() {}
    public init(requestID: String) {
        self.requestID = requestID
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        return w.data
    }

    public static func decode(from data: Data) throws -> SimpleRequestID {
        var r = ProtoReader(data)
        var msg = SimpleRequestID()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// Simple response (`request_id = 101, result = 102`) shared by `StopDisplayDetectResponse`, `StopDisplayStreamingResponse`, etc.
public struct SimpleResultResponse: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = .ok

    public init() {}
    public init(requestID: String = "", result: Reason? = .ok) {
        self.requestID = requestID
        self.result = result
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        return w.data
    }

    public static func decode(from data: Data) throws -> SimpleResultResponse {
        var r = ProtoReader(data)
        var msg = SimpleResultResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `StartDisplayDetectResponse`: `request_id=101, result=102, repeated DisplayInfo display_infos=201`
public struct StartDisplayDetectResponse: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = .ok
    public var displayInfos: [DisplayInfo] = []

    public init() {}
    public init(requestID: String, result: Reason? = .ok, displayInfos: [DisplayInfo]) {
        self.requestID = requestID
        self.result = result
        self.displayInfos = displayInfos
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        for d in displayInfos {
            w.writeMessage(field: 201, d)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> StartDisplayDetectResponse {
        var r = ProtoReader(data)
        var msg = StartDisplayDetectResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.displayInfos.append(try DisplayInfo.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `LaunchDisplayRequest`: `request_id=101, display_id=201`
public struct LaunchDisplayRequest: ProtoMessage {
    public var requestID: String = ""
    public var displayID: String = ""

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeString(field: 201, displayID)
        return w.data
    }

    public static func decode(from data: Data) throws -> LaunchDisplayRequest {
        var r = ProtoReader(data)
        var msg = LaunchDisplayRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 201: msg.displayID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `LaunchDisplayResponse` / `AddVirtualDisplayResponse`: `request_id=101, result=102, display_info=201`
public struct SingleDisplayResponse: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = .ok
    public var displayInfo: DisplayInfo? = nil

    public init() {}
    public init(requestID: String, result: Reason? = .ok, displayInfo: DisplayInfo?) {
        self.requestID = requestID
        self.result = result
        self.displayInfo = displayInfo
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        w.writeMessage(field: 201, displayInfo)
        return w.data
    }

    public static func decode(from data: Data) throws -> SingleDisplayResponse {
        var r = ProtoReader(data)
        var msg = SingleDisplayResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.displayInfo = try DisplayInfo.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `AddVirtualDisplayRequest`: `request_id=101, frame_rate=201`
public struct AddVirtualDisplayRequest: ProtoMessage {
    public var requestID: String = ""
    public var frameRate: Int32 = 60

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeInt32(field: 201, frameRate)
        return w.data
    }

    public static func decode(from data: Data) throws -> AddVirtualDisplayRequest {
        var r = ProtoReader(data)
        var msg = AddVirtualDisplayRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 201: msg.frameRate = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `CloseDisplayRequest` / `CloseDisplayResponse`: `request_id=101, result=102, repeated string display_id=201`
public struct CloseDisplayMessage: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = nil
    public var displayIDs: [String] = []

    public init() {}
    public init(requestID: String, result: Reason? = .ok, displayIDs: [String]) {
        self.requestID = requestID
        self.result = result
        self.displayIDs = displayIDs
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        for id in displayIDs {
            w.writeString(field: 201, id)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> CloseDisplayMessage {
        var r = ProtoReader(data)
        var msg = CloseDisplayMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.displayIDs.append(try r.readString())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `SetDisplayResolutionRequest` / `SetDisplayResolutionResponse`
public struct SetDisplayResolutionMessage: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = nil
    public var displayID: String = ""
    public var resolution: DisplayResolution? = nil

    public init() {}
    public init(requestID: String, result: Reason? = .ok, displayID: String, resolution: DisplayResolution?) {
        self.requestID = requestID
        self.result = result
        self.displayID = displayID
        self.resolution = resolution
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        w.writeString(field: 201, displayID)
        w.writeMessage(field: 202, resolution)
        return w.data
    }

    public static func decode(from data: Data) throws -> SetDisplayResolutionMessage {
        var r = ProtoReader(data)
        var msg = SetDisplayResolutionMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.displayID = try r.readString()
            case 202: msg.resolution = try DisplayResolution.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `DisplayStreamingParam`:
/// `display_id=101, resolution=201, frame_rate=202, bitrate_kbps=203, reason=301, capture_resolution=302, rotation_clockwise_degree=303`
public struct DisplayStreamingParam: ProtoMessage {
    public var displayID: String = ""
    public var resolution: DisplayResolution? = nil
    public var frameRate: Int32 = 60
    public var bitrateKbps: Int32 = 30_000
    public var reason: Reason? = nil
    public var captureResolution: DisplayResolution? = nil
    public var rotationClockwiseDegree: Int32 = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, displayID)
        w.writeMessage(field: 201, resolution)
        w.writeInt32(field: 202, frameRate)
        w.writeInt32(field: 203, bitrateKbps)
        w.writeMessage(field: 301, reason)
        w.writeMessage(field: 302, captureResolution)
        w.writeInt32(field: 303, rotationClockwiseDegree)
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayStreamingParam {
        var r = ProtoReader(data)
        var msg = DisplayStreamingParam()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.displayID = try r.readString()
            case 201: msg.resolution = try DisplayResolution.decode(from: r.readBytes())
            case 202: msg.frameRate = try r.readInt32()
            case 203: msg.bitrateKbps = try r.readInt32()
            case 301: msg.reason = try Reason.decode(from: r.readBytes())
            case 302: msg.captureResolution = try DisplayResolution.decode(from: r.readBytes())
            case 303: msg.rotationClockwiseDegree = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `StartDisplayStreamingRequest`: `request_id=101, repeated DisplayStreamingParam streaming_params=102`
public struct StartDisplayStreamingRequest: ProtoMessage {
    public var requestID: String = ""
    public var streamingParams: [DisplayStreamingParam] = []

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        for p in streamingParams {
            w.writeMessage(field: 102, p)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> StartDisplayStreamingRequest {
        var r = ProtoReader(data)
        var msg = StartDisplayStreamingRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102, 201: msg.streamingParams.append(try DisplayStreamingParam.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `StartDisplayStreamingResponse` / `ChangeDisplayStreamingParamResponse`:
/// `request_id=101, result=102, repeated DisplayStreamingParam streaming_params=201`
public struct DisplayStreamingResponse: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = .ok
    public var streamingParams: [DisplayStreamingParam] = []

    public init() {}
    public init(requestID: String, result: Reason? = .ok, streamingParams: [DisplayStreamingParam]) {
        self.requestID = requestID
        self.result = result
        self.streamingParams = streamingParams
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        for p in streamingParams {
            w.writeMessage(field: 201, p)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> DisplayStreamingResponse {
        var r = ProtoReader(data)
        var msg = DisplayStreamingResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.streamingParams.append(try DisplayStreamingParam.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `StopDisplayStreamingRequest`: `request_id=101, stop_all_flag=201, repeated string display_ids=202`
public struct StopDisplayStreamingRequest: ProtoMessage {
    public var requestID: String = ""
    public var stopAllFlag: Bool = false
    public var displayIDs: [String] = []

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeBool(field: 201, stopAllFlag)
        for id in displayIDs {
            w.writeString(field: 202, id)
        }
        return w.data
    }

    public static func decode(from data: Data) throws -> StopDisplayStreamingRequest {
        var r = ProtoReader(data)
        var msg = StopDisplayStreamingRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 201: msg.stopAllFlag = try r.readBool()
            case 202: msg.displayIDs.append(try r.readString())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `GetSteamVRStateResponse`: `request_id=101, result=102, state=201`
public struct GetSteamVRStateResponse: ProtoMessage {
    public var requestID: String = ""
    public var result: Reason? = nil
    public var state: Int32 = 0 // kSteamVRStateUndef

    public init() {}
    public init(requestID: String, result: Reason?, state: Int32 = 0) {
        self.requestID = requestID
        self.result = result
        self.state = state
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, requestID)
        w.writeMessage(field: 102, result)
        w.writeInt32(field: 201, state)
        return w.data
    }

    public static func decode(from data: Data) throws -> GetSteamVRStateResponse {
        var r = ProtoReader(data)
        var msg = GetSteamVRStateResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readString()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.state = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - Media Session Negotiation (`session.proto`, `pico_connect.proto`)

public struct ConnectionConfig: ProtoMessage {
    public var connectionType: Int32 = 2 // kConnectionTcp
    public var addr: Data = Data()
    public var port: UInt32 = 0
    public var direction: Int32 = 1 // 1=kSend, 2=kReceive, 3=kSendAndReceive
    public var channel: UInt32 = 0

    public init() {}
    public init(connectionType: Int32 = 2, direction: Int32, channel: UInt32) {
        self.connectionType = connectionType
        self.direction = direction
        self.channel = channel
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, connectionType)
        w.writeBytes(field: 2, addr)
        w.writeUInt32(field: 3, port)
        w.writeInt32(field: 4, direction)
        w.writeUInt32(field: 5, channel)
        return w.data
    }

    public static func decode(from data: Data) throws -> ConnectionConfig {
        var r = ProtoReader(data)
        var msg = ConnectionConfig()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.connectionType = try r.readInt32()
            case 2: msg.addr = try r.readBytes()
            case 3: msg.port = try r.readUInt32()
            case 4: msg.direction = try r.readInt32()
            case 5: msg.channel = try r.readUInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct PackageConfig: ProtoMessage {
    public var packetType: Int32 = 4 // 3=kDynamic, 4=kDynamicExtension

    public init() {}
    public init(packetType: Int32) {
        self.packetType = packetType
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, packetType)
        return w.data
    }

    public static func decode(from data: Data) throws -> PackageConfig {
        var r = ProtoReader(data)
        var msg = PackageConfig()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.packetType = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct AudioCodecConfig: ProtoMessage {
    public var audioCodecType: Int32 = 1 // kPcm
    public var channels: UInt32 = 2
    public var sampleDepth: UInt32 = 16
    public var sampleRate: UInt32 = 48_000

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, audioCodecType)
        w.writeUInt32(field: 2, channels)
        w.writeUInt32(field: 3, sampleDepth)
        w.writeUInt32(field: 4, sampleRate)
        return w.data
    }

    public static func decode(from data: Data) throws -> AudioCodecConfig {
        var r = ProtoReader(data)
        var msg = AudioCodecConfig()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.audioCodecType = try r.readInt32()
            case 2: msg.channels = try r.readUInt32()
            case 3: msg.sampleDepth = try r.readUInt32()
            case 4: msg.sampleRate = try r.readUInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct VideoCodecConfig: ProtoMessage {
    public var videoCodecType: Int32 = 2 // 1=H264, 2=H265, 3=AV1
    public var width: Int32 = 1920
    public var height: Int32 = 1080
    public var bitrateKbps: Int32 = 30_000
    public var fps: Int32 = 60
    public var sliceEnabled: Bool = false
    public var gop: UInt32 = 60
    public var bitDepth: Int32 = 0 // 0=8bit, 1=10bit

    public init() {}
    public init(videoCodecType: Int32, width: Int32, height: Int32, bitrateKbps: Int32, fps: Int32, gop: UInt32) {
        self.videoCodecType = videoCodecType
        self.width = width
        self.height = height
        self.bitrateKbps = bitrateKbps
        self.fps = fps
        self.gop = gop
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, videoCodecType)
        w.writeInt32(field: 2, width)
        w.writeInt32(field: 3, height)
        w.writeInt32(field: 4, bitrateKbps)
        w.writeInt32(field: 5, fps)
        w.writeBool(field: 6, sliceEnabled)
        w.writeUInt32(field: 7, gop)
        w.writeInt32(field: 8, bitDepth)
        return w.data
    }

    public static func decode(from data: Data) throws -> VideoCodecConfig {
        var r = ProtoReader(data)
        var msg = VideoCodecConfig()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.videoCodecType = try r.readInt32()
            case 2: msg.width = try r.readInt32()
            case 3: msg.height = try r.readInt32()
            case 4: msg.bitrateKbps = try r.readInt32()
            case 5: msg.fps = try r.readInt32()
            case 6: msg.sliceEnabled = try r.readBool()
            case 7: msg.gop = try r.readUInt32()
            case 8: msg.bitDepth = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct AudioStreamParam: ProtoMessage {
    public var streamID: Data = Data()
    public var audioCodecConfig: AudioCodecConfig? = nil
    public var connectionConfig: ConnectionConfig? = nil
    public var packageConfig: PackageConfig? = nil

    public init() {}
    public init(streamID: Data, audioCodecConfig: AudioCodecConfig?, connectionConfig: ConnectionConfig?, packageConfig: PackageConfig?) {
        self.streamID = streamID
        self.audioCodecConfig = audioCodecConfig
        self.connectionConfig = connectionConfig
        self.packageConfig = packageConfig
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBytes(field: 1, streamID)
        w.writeMessage(field: 2, audioCodecConfig)
        w.writeMessage(field: 3, connectionConfig)
        w.writeMessage(field: 4, packageConfig)
        return w.data
    }

    public static func decode(from data: Data) throws -> AudioStreamParam {
        var r = ProtoReader(data)
        var msg = AudioStreamParam()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.streamID = try r.readBytes()
            case 2: msg.audioCodecConfig = try AudioCodecConfig.decode(from: r.readBytes())
            case 3: msg.connectionConfig = try ConnectionConfig.decode(from: r.readBytes())
            case 4: msg.packageConfig = try PackageConfig.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct VideoStreamParam: ProtoMessage {
    public var streamID: Data = Data()
    public var descriptionBytes: Data = Data()
    public var videoCodecConfig: VideoCodecConfig? = nil
    public var connectionConfig: ConnectionConfig? = nil
    public var packageConfig: PackageConfig? = nil
    public var renderWidth: Int32 = 0
    public var renderHeight: Int32 = 0
    public var effectiveWidth: Int32 = 0
    public var effectiveHeight: Int32 = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBytes(field: 1, streamID)
        w.writeBytes(field: 2, descriptionBytes)
        w.writeMessage(field: 3, videoCodecConfig)
        w.writeMessage(field: 4, connectionConfig)
        w.writeMessage(field: 5, packageConfig)
        w.writeInt32(field: 6, renderWidth)
        w.writeInt32(field: 7, renderHeight)
        w.writeInt32(field: 8, effectiveWidth)
        w.writeInt32(field: 9, effectiveHeight)
        return w.data
    }

    public static func decode(from data: Data) throws -> VideoStreamParam {
        var r = ProtoReader(data)
        var msg = VideoStreamParam()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.streamID = try r.readBytes()
            case 2: msg.descriptionBytes = try r.readBytes()
            case 3: msg.videoCodecConfig = try VideoCodecConfig.decode(from: r.readBytes())
            case 4: msg.connectionConfig = try ConnectionConfig.decode(from: r.readBytes())
            case 5: msg.packageConfig = try PackageConfig.decode(from: r.readBytes())
            case 6: msg.renderWidth = try r.readInt32()
            case 7: msg.renderHeight = try r.readInt32()
            case 8: msg.effectiveWidth = try r.readInt32()
            case 9: msg.effectiveHeight = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct EventStreamParam: ProtoMessage {
    public var streamID: Data = Data()
    public var connectionConfig: ConnectionConfig? = nil

    public init() {}
    public init(streamID: Data, connectionConfig: ConnectionConfig?) {
        self.streamID = streamID
        self.connectionConfig = connectionConfig
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBytes(field: 1, streamID)
        w.writeMessage(field: 2, connectionConfig)
        return w.data
    }

    public static func decode(from data: Data) throws -> EventStreamParam {
        var r = ProtoReader(data)
        var msg = EventStreamParam()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.streamID = try r.readBytes()
            case 2: msg.connectionConfig = try ConnectionConfig.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

public struct SessionParam: ProtoMessage {
    public var sessionID: Data = Data()
    public var descriptionBytes: Data = Data()
    public var connectionType: Int32 = 2
    public var audioStreams: [AudioStreamParam] = []
    public var videoStreams: [VideoStreamParam] = []
    public var eventStreams: [EventStreamParam] = []

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBytes(field: 1, sessionID)
        w.writeBytes(field: 2, descriptionBytes)
        w.writeInt32(field: 3, connectionType)
        for a in audioStreams { w.writeMessage(field: 4, a) }
        for v in videoStreams { w.writeMessage(field: 5, v) }
        for e in eventStreams { w.writeMessage(field: 6, e) }
        return w.data
    }

    public static func decode(from data: Data) throws -> SessionParam {
        var r = ProtoReader(data)
        var msg = SessionParam()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.sessionID = try r.readBytes()
            case 2: msg.descriptionBytes = try r.readBytes()
            case 3: msg.connectionType = try r.readInt32()
            case 4: msg.audioStreams.append(try AudioStreamParam.decode(from: r.readBytes()))
            case 5: msg.videoStreams.append(try VideoStreamParam.decode(from: r.readBytes()))
            case 6: msg.eventStreams.append(try EventStreamParam.decode(from: r.readBytes()))
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `SetStreamingSessionParamRequest`: `request_id=101, content_type=201, session_param=202, config_json=203, audio_config=204`
public struct SetStreamingSessionParamRequest: ProtoMessage {
    public var requestID: Data = Data()
    public var contentType: Int32 = 1 // kStreamingContentDesktop
    public var sessionParam: SessionParam? = nil
    public var configJson: Data = Data()
    public var audioConfig: Data = Data()

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBytes(field: 101, requestID)
        w.writeInt32(field: 201, contentType)
        w.writeMessage(field: 202, sessionParam)
        w.writeBytes(field: 203, configJson)
        w.writeBytes(field: 204, audioConfig)
        return w.data
    }

    public static func decode(from data: Data) throws -> SetStreamingSessionParamRequest {
        var r = ProtoReader(data)
        var msg = SetStreamingSessionParamRequest()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readBytes()
            case 201: msg.contentType = try r.readInt32()
            case 202: msg.sessionParam = try SessionParam.decode(from: r.readBytes())
            case 203: msg.configJson = try r.readBytes()
            case 204: msg.audioConfig = try r.readBytes()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `SetStreamingSessionParamResponse`: `request_id=101, result=102, content_type=201, session_param=202`
public struct SetStreamingSessionParamResponse: ProtoMessage {
    public var requestID: Data = Data()
    public var result: Reason? = nil
    public var contentType: Int32 = 0
    public var sessionParam: SessionParam? = nil

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBytes(field: 101, requestID)
        w.writeMessage(field: 102, result)
        w.writeInt32(field: 201, contentType)
        w.writeMessage(field: 202, sessionParam)
        return w.data
    }

    public static func decode(from data: Data) throws -> SetStreamingSessionParamResponse {
        var r = ProtoReader(data)
        var msg = SetStreamingSessionParamResponse()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.requestID = try r.readBytes()
            case 102: msg.result = try Reason.decode(from: r.readBytes())
            case 201: msg.contentType = try r.readInt32()
            case 202: msg.sessionParam = try SessionParam.decode(from: r.readBytes())
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

// MARK: - Input Events (`desktop.proto`)

/// `ps_rpc.pico_connect.MotionEvent`:
/// `timestamp_ms=101, display_id=102, device_id=201, action_event=202, normalized_x=203, normalized_y=204, axis_type=301, axis_value=302`
public struct MotionEventMessage: ProtoMessage {
    public var timestampMs: Int64 = 0
    public var displayID: String = ""
    public var deviceID: Int32 = 0
    public var actionEvent: Int32 = 0
    public var normalizedX: Float = 0
    public var normalizedY: Float = 0
    public var axisType: Int32 = 0
    public var axisValue: Int32 = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt64(field: 101, timestampMs)
        w.writeString(field: 102, displayID)
        w.writeInt32(field: 201, deviceID)
        w.writeInt32(field: 202, actionEvent)
        w.writeFloat(field: 203, normalizedX)
        w.writeFloat(field: 204, normalizedY)
        w.writeInt32(field: 301, axisType)
        w.writeInt32(field: 302, axisValue)
        return w.data
    }

    public static func decode(from data: Data) throws -> MotionEventMessage {
        var r = ProtoReader(data)
        var msg = MotionEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.timestampMs = try r.readInt64()
            case 102: msg.displayID = try r.readString()
            case 201: msg.deviceID = try r.readInt32()
            case 202: msg.actionEvent = try r.readInt32()
            case 203: msg.normalizedX = try r.readFloat()
            case 204: msg.normalizedY = try r.readFloat()
            case 301: msg.axisType = try r.readInt32()
            case 302: msg.axisValue = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.InputDeviceType` (verified against `desktop.proto`)
public enum InputDeviceKind: Int32, Sendable {
    case none = 0
    case mouse = 1
    case keyboardApple = 2
    case keyboardWindows = 3
    case keyboardUInput = 4
    case keyboardAndroid = 5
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

/// `ps_rpc.pico_connect.MultiMotionPointer` (`desktop.proto`):
/// `pointer_id=1, x_norm=2, y_norm=3, tool_type=4, pressure=5`
public struct MultiMotionPointer: ProtoMessage {
    public var pointerID: Int32 = 0
    public var xNorm: Float = 0
    public var yNorm: Float = 0
    public var toolType: Int32 = 0
    public var pressure: Float = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt32(field: 1, pointerID)
        w.writeFloat(field: 2, xNorm)
        w.writeFloat(field: 3, yNorm)
        w.writeInt32(field: 4, toolType)
        w.writeFloat(field: 5, pressure)
        return w.data
    }

    public static func decode(from data: Data) throws -> MultiMotionPointer {
        var r = ProtoReader(data)
        var msg = MultiMotionPointer()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.pointerID = try r.readInt32()
            case 2: msg.xNorm = try r.readFloat()
            case 3: msg.yNorm = try r.readFloat()
            case 4: msg.toolType = try r.readInt32()
            case 5: msg.pressure = try r.readFloat()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.MultiMotionEvent` (`desktop.proto`):
/// `display_id=101, timestamp_ms=102, source=103, action_masked=201, action_index=202,
///  pointer_count=203, repeated MultiMotionPointer pointers=204, buttons=301`
public struct MultiMotionEventMessage: ProtoMessage {
    public var displayID: String = ""
    public var timestampMs: Int64 = 0
    public var source: Int32 = 0
    public var actionMasked: Int32 = 0
    public var actionIndex: Int32 = 0
    public var pointerCount: Int32 = 0
    public var pointers: [MultiMotionPointer] = []
    public var buttons: Int32 = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeString(field: 101, displayID)
        w.writeInt64(field: 102, timestampMs)
        w.writeInt32(field: 103, source)
        w.writeInt32(field: 201, actionMasked)
        w.writeInt32(field: 202, actionIndex)
        w.writeInt32(field: 203, pointerCount)
        for p in pointers { w.writeMessage(field: 204, p) }
        w.writeInt32(field: 301, buttons)
        return w.data
    }

    public static func decode(from data: Data) throws -> MultiMotionEventMessage {
        var r = ProtoReader(data)
        var msg = MultiMotionEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 101: msg.displayID = try r.readString()
            case 102: msg.timestampMs = try r.readInt64()
            case 103: msg.source = try r.readInt32()
            case 201: msg.actionMasked = try r.readInt32()
            case 202: msg.actionIndex = try r.readInt32()
            case 203: msg.pointerCount = try r.readInt32()
            case 204: msg.pointers.append(try MultiMotionPointer.decode(from: r.readBytes()))
            case 301: msg.buttons = try r.readInt32()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.TouchEvent` (`desktop.proto`):
/// `timestamp=1, event_type=2 (0=Down, 1=Up, 2=Move, 3=Hover), pos_x=3, pos_y=4`
public struct TouchEventMessage: ProtoMessage {
    public var timestamp: UInt64 = 0
    public var eventType: Int32 = 0
    public var posX: Float = 0
    public var posY: Float = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeUInt64(field: 1, timestamp)
        w.writeInt32(field: 2, eventType)
        w.writeFloat(field: 3, posX)
        w.writeFloat(field: 4, posY)
        return w.data
    }

    public static func decode(from data: Data) throws -> TouchEventMessage {
        var r = ProtoReader(data)
        var msg = TouchEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.timestamp = try r.readUInt64()
            case 2: msg.eventType = try r.readInt32()
            case 3: msg.posX = try r.readFloat()
            case 4: msg.posY = try r.readFloat()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.MultipleTouchEvent` (`desktop.proto`):
/// `repeated TouchEvent events=1, string display_id=2`
public struct MultipleTouchEventMessage: ProtoMessage {
    public var events: [TouchEventMessage] = []
    public var displayID: String = ""

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        for ev in events { w.writeMessage(field: 1, ev) }
        w.writeString(field: 2, displayID)
        return w.data
    }

    public static func decode(from data: Data) throws -> MultipleTouchEventMessage {
        var r = ProtoReader(data)
        var msg = MultipleTouchEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.events.append(try TouchEventMessage.decode(from: r.readBytes()))
            case 2: msg.displayID = try r.readString()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.ControllerButtonEvent` (`streaming/common.proto`):
/// `timestamp_ms=1, hand_side=2, active=3, state=4, joystick_x=5, joystick_y=6,
///  trigger_value=7, grip_value=8`.
/// Sent on the desktop EventStream channel while streaming desktop content.
public struct ControllerButtonEventMessage: ProtoMessage {
    public var timestampMs: Int64 = 0
    public var handSide: Int32 = 0 // 1=left, 2=right
    public var active: Bool = false
    public var state: UInt32 = 0
    public var joystickX: Float = 0
    public var joystickY: Float = 0
    public var triggerValue: Float = 0
    public var gripValue: Float = 0

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeInt64(field: 1, timestampMs)
        w.writeInt32(field: 2, handSide)
        w.writeBool(field: 3, active)
        w.writeUInt32(field: 4, state)
        w.writeFloat(field: 5, joystickX)
        w.writeFloat(field: 6, joystickY)
        w.writeFloat(field: 7, triggerValue)
        w.writeFloat(field: 8, gripValue)
        return w.data
    }

    public static func decode(from data: Data) throws -> ControllerButtonEventMessage {
        var r = ProtoReader(data)
        var msg = ControllerButtonEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.timestampMs = try r.readInt64()
            case 2: msg.handSide = try r.readInt32()
            case 3: msg.active = try r.readBool()
            case 4: msg.state = try r.readUInt32()
            case 5: msg.joystickX = try r.readFloat()
            case 6: msg.joystickY = try r.readFloat()
            case 7: msg.triggerValue = try r.readFloat()
            case 8: msg.gripValue = try r.readFloat()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.PCHActiveEvent` (`pico_connect.proto`): `active=1, show_cursor=2`
public struct PCHActiveEventMessage: ProtoMessage {
    public var active: Bool = false
    public var showCursor: Bool = false

    public init() {}

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeBool(field: 1, active)
        w.writeBool(field: 2, showCursor)
        return w.data
    }

    public static func decode(from data: Data) throws -> PCHActiveEventMessage {
        var r = ProtoReader(data)
        var msg = PCHActiveEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.active = try r.readBool()
            case 2: msg.showCursor = try r.readBool()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}

/// `ps_rpc.pico_connect.PCHRequestEvent` (`pico_connect.proto`):
/// `cursor_screen_object_id=1, mouse_position_x=2, mouse_position_y=3, active=4`
public struct PCHRequestEventMessage: ProtoMessage {
    public var cursorScreenObjectID: UInt64 = 1
    public var mousePositionX: Float = 0.5
    public var mousePositionY: Float = 0.5
    public var active: Bool = false

    public init() {}
    public init(cursorScreenObjectID: UInt64 = 1, mousePositionX: Float = 0.5, mousePositionY: Float = 0.5, active: Bool = false) {
        self.cursorScreenObjectID = cursorScreenObjectID
        self.mousePositionX = mousePositionX
        self.mousePositionY = mousePositionY
        self.active = active
    }

    public func encode() -> Data {
        var w = ProtoWriter()
        w.writeUInt64(field: 1, cursorScreenObjectID)
        w.writeFloat(field: 2, mousePositionX)
        w.writeFloat(field: 3, mousePositionY)
        w.writeBool(field: 4, active, omitDefault: false)
        return w.data
    }

    public static func decode(from data: Data) throws -> PCHRequestEventMessage {
        var r = ProtoReader(data)
        var msg = PCHRequestEventMessage()
        while let (field, wt) = try r.readTag() {
            switch field {
            case 1: msg.cursorScreenObjectID = try r.readUInt64()
            case 2: msg.mousePositionX = try r.readFloat()
            case 3: msg.mousePositionY = try r.readFloat()
            case 4: msg.active = try r.readBool()
            default: try r.skip(wireType: wt)
            }
        }
        return msg
    }
}
