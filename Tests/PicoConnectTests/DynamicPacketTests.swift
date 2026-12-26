import XCTest
@testable import PicoConnectCore

final class DynamicPacketTests: XCTestCase {
    func testModern60ByteHeaderLayout() {
        let header = PicoDynamicHeader(
            frameIndex: 42,
            orientation: (0, 0, 0, 1),
            position: (1, 2, 3),
            gazeX: 0.5,
            gazeY: -0.25,
            timestampNs: 1_000_000_000,
            statEncodeStart: 10,
            statEncodeFinish: 20,
            statPresentCost: 30
        )
        let annexB = Data([0x00, 0x00, 0x00, 0x01, 0x65, 0x88])
        let packet = header.encodeModern(payload: annexB)
        XCTAssertEqual(packet.count, 60 + annexB.count)
        // First 4 bytes = big-endian frame index 42
        XCTAssertEqual(Array(packet.prefix(4)), [0x00, 0x00, 0x00, 0x2A])
        // Trailing bytes = Annex-B payload
        XCTAssertEqual(packet.suffix(annexB.count), annexB)
    }

    func testLegacy48ByteHeaderLayout() {
        let header = PicoDynamicHeader(frameIndex: 7, timestampNs: 500, statEncodeStart: 0, statEncodeFinish: 0)
        let payload = Data([0x00, 0x00, 0x00, 0x01, 0x41])
        let packet = header.encodeLegacy(payload: payload)
        XCTAssertEqual(packet.count, 48 + payload.count)
        // stat1 and stat2 are clamped to min 1
        XCTAssertEqual(Array(packet[40..<48]), [0, 0, 0, 1, 0, 0, 0, 1])
    }

    func testDynamicExtensionPacketLayout() {
        let payload = Data([0x00, 0x00, 0x00, 0x01, 0x67])
        let packet = PicoDynamicHeader.encodeDynamicExtension(
            frameIndex: 99,
            extensions: [(type: 1, data: Data([0xDE, 0xAD]))],
            payload: payload
        )
        // 4 (frame) + 1 (count) + 2 (type) + 4 (len) + 2 (data) + 5 (payload) = 18
        XCTAssertEqual(packet.count, 18)
        XCTAssertEqual(packet[4], 1)
        XCTAssertEqual(packet.suffix(payload.count), payload)
    }

    func testKeyframeRequestDetection() {
        XCTAssertTrue(PicoDynamicHeader.isKeyframeRequest(Data([0xBD, 0x01])))
        XCTAssertFalse(PicoDynamicHeader.isKeyframeRequest(Data([0xBD, 0x02])))
        XCTAssertFalse(PicoDynamicHeader.isKeyframeRequest(Data([0xBD])))
    }
}
