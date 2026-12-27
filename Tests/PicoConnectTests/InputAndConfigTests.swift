import XCTest
@testable import PicoConnectCore

final class InputAndConfigTests: XCTestCase {
    func testHeadsetModelIdentification() {
        XCTAssertEqual(HeadsetModel.identify(productName: "A9210", deviceName: "PICO 4 Ultra"), .pico4Ultra)
        XCTAssertEqual(HeadsetModel.identify(productName: "A8110", deviceName: "PICO 4"), .pico4)
        XCTAssertEqual(HeadsetModel.identify(productName: "A8150", deviceName: "PICO 4 Pro"), .pico4Pro)
        XCTAssertEqual(HeadsetModel.identify(productName: "A7H10", deviceName: "PICO Neo 3"), .picoNeo3)
        XCTAssertEqual(HeadsetModel.identify(productName: "Phoenix", deviceName: "PICO Space Pro"), .picoSpacePro)
        XCTAssertEqual(HeadsetModel.identify(productName: "", deviceName: "swan"), .picoSpacePro)
        XCTAssertEqual(HeadsetModel.identify(productName: "", deviceName: "sparrow"), .pico4Ultra)
        XCTAssertEqual(HeadsetModel.identify(productName: "Other", deviceName: "Unknown"), .unknown)
    }

    func testKeycodeMappingsToMacCGKeyCode() {
        // Apple Carbon passthrough
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardApple, keycode: 0x00), 0x00) // A
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardApple, keycode: 0x24), 0x24) // Return
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardApple, keycode: 0x35), 0x35) // Esc

        // Windows VK -> Mac Carbon
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardWindows, keycode: 0x41), 0x00) // VK_A -> kVK_A
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardWindows, keycode: 0x0D), 0x24) // VK_RETURN -> kVK_Return
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardWindows, keycode: 0x5B), 0x37) // VK_LWIN -> kVK_Command

        // Android AKEYCODE -> Mac Carbon
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardAndroid, keycode: 29), 0x00) // A
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardAndroid, keycode: 66), 0x24) // Enter

        // Linux evdev -> Mac Carbon
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardUInput, keycode: 30), 0x00) // KEY_A
        XCTAssertEqual(InputInjector.mapToMacCGKeyCode(kind: .keyboardUInput, keycode: 28), 0x24) // KEY_ENTER
    }

    func testNormalizedPointMapping() {
        let injector = InputInjector()
        let desc = MacDisplayDescriptor(
            cgDisplayID: 100,
            displayIDString: "100",
            name: "Test Display",
            isPrimary: true,
            isVirtual: false,
            bounds: CGRect(x: 1920, y: 0, width: 2560, height: 1440),
            pixelWidth: 2560,
            pixelHeight: 1440,
            scale: 1.0,
            refreshRate: 60.0
        )
        injector.updateDisplayLayout([desc])
        let pt = injector.mapNormalizedPoint(displayID: "100", x: 0.5, y: 0.5)
        XCTAssertEqual(pt?.x ?? -1, 1920 + 1280, accuracy: 0.5)
        XCTAssertEqual(pt?.y ?? -1, 720, accuracy: 0.5)
    }

    func testServerConfigSaveAndLoadAndBitrateClamp() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pico-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        var cfg = ServerConfig(hostName: "TestMac", tcpPort: 56137, codec: .avc, fps: 72, bitrateKbps: 120_000, unlockHighBitrate: false)
        XCTAssertEqual(ServerConfig().pointerGestureMode, .direct)
        XCTAssertTrue(ServerConfig().enableHandTracking)
        XCTAssertEqual(cfg.clampedBitrateKbps, 60_000)
        cfg.unlockHighBitrate = true
        XCTAssertEqual(cfg.clampedBitrateKbps, 120_000)

        try cfg.save(to: tmp)
        let loaded = ServerConfig.load(from: tmp)
        XCTAssertEqual(loaded, cfg)
    }
}
