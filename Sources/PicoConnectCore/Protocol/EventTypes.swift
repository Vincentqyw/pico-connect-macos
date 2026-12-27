import Foundation

/// PICO Connect Switch Channel (`"PICOConnect"`) event names.
/// Verified against `pico-connect-linux/src/session.rs` and `proto/pico_connect/*.proto`.
public enum PicoEventType {
    // Channel & Permission lifecycle
    public static let allocateSwitchChannel = "AllocateSwitchChannelEvent"
    public static let resetConnectPermission = "ResetConnectPermissionEvent"
    public static let applyConnectPermissionRequest = "ApplyConnectPermissionRequest"
    public static let applyConnectPermissionResponse = "ApplyConnectPermissionResponse"
    public static let connectToExternalDeviceRequest = "ConnectToExternalDeviceRequest"
    public static let connectToExternalDeviceResponse = "ConnectToExternalDeviceResponse"
    public static let disconnectFromPeerDeviceRequest = "DisconnectFromPeerDeviceRequest"
    public static let disconnectFromPeerDeviceResponse = "DisconnectFromPeerDeviceResponse"

    // Desktop Display Management
    public static let startDisplayDetectRequest = "StartDisplayDetectRequest"
    public static let startDisplayDetectResponse = "StartDisplayDetectResponse"
    public static let stopDisplayDetectRequest = "StopDisplayDetectRequest"
    public static let stopDisplayDetectResponse = "StopDisplayDetectResponse"
    public static let updateDisplayLayoutEvent = "UpdateDisplayLayoutEvent"
    public static let changeDisplayWindowLayoutEvent = "ChangeDisplayWindowLayoutEvent"
    public static let launchDisplayRequest = "LaunchDisplayRequest"
    public static let launchDisplayResponse = "LaunchDisplayResponse"
    public static let addVirtualDisplayRequest = "AddVirtualDisplayRequest"
    public static let addVirtualDisplayResponse = "AddVirtualDisplayResponse"
    public static let closeDisplayRequest = "CloseDisplayRequest"
    public static let closeDisplayResponse = "CloseDisplayResponse"
    public static let setDisplayResolutionRequest = "SetDisplayResolutionRequest"
    public static let setDisplayResolutionResponse = "SetDisplayResolutionResponse"

    // Desktop Streaming & Session Parameters
    public static let startDisplayStreamingRequest = "StartDisplayStreamingRequest"
    public static let startDisplayStreamingResponse = "StartDisplayStreamingResponse"
    public static let changeDisplayStreamingParamRequest = "ChangeDisplayStreamingParamRequest"
    public static let changeDisplayStreamingParamResponse = "ChangeDisplayStreamingParamResponse"
    public static let stopDisplayStreamingRequest = "StopDisplayStreamingRequest"
    public static let stopDisplayStreamingResponse = "StopDisplayStreamingResponse"
    public static let setStreamingSessionParamRequest = "SetStreamingSessionParamRequest"
    public static let setStreamingSessionParamResponse = "SetStreamingSessionParamResponse"

    // Input, Clipboard & PCH
    public static let motionEvent = "MotionEvent"
    public static let multiMotionEvent = "MultiMotionEvent"
    public static let multipleTouchEvent = "MultipleTouchEvent"
    public static let inputDeviceEvent = "InputDeviceEvent"
    public static let controllerButtonEvent = "ControllerButtonEvent"
    public static let controllerStateEvent = "ControllerStateEvent"
    public static let xrShellInputButtonEvent = "XRShellInputButtonEvent"
    public static let clipboardUpdateEvent = "ClipboardUpdateEvent"
    public static let pchEnableEvent = "PCHEnableEvent"
    public static let pchActiveEvent = "PCHActiveEvent"
    public static let pchRequestEvent = "PCHRequestEvent"
    public static let pchWindowMapEvent = "PCHWindowMapEvent"
    public static let setPrivacyModeRequest = "SetPrivacyModeRequest"
    public static let setPrivacyModeResponse = "SetPrivacyModeResponse"

    // SteamVR probe (unsupported on macOS — answered cleanly)
    public static let getSteamVRStateRequest = "GetSteamVRStateRequest"
    public static let getSteamVRStateResponse = "GetSteamVRStateResponse"
    public static let operateGameEnvCheckEvent = "OperateGameEnvCheckEvent"
}
