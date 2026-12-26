import XCTest
@testable import PicoConnectCore

final class FramingAndRpcTests: XCTestCase {
    func testPacketFramingIncrementalDecode() throws {
        let p1 = try PacketFraming.encode(channel: 0, payload: Data("hello".utf8))
        let p2 = try PacketFraming.encode(channel: 3, payload: Data([0xAA, 0xBB, 0xCC]))
        var combined = Data()
        combined.append(p1)
        combined.append(p2)

        let decoder = PacketDecoder()
        var decoded: [TransportPacket] = []
        // Feed 2 bytes at a time to test incremental buffering
        var idx = 0
        while idx < combined.count {
            let end = min(idx + 2, combined.count)
            decoder.push(combined.subdata(in: idx..<end))
            while let pkt = try decoder.decodeNext() {
                decoded.append(pkt)
            }
            idx = end
        }

        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0], TransportPacket(channel: 0, payload: Data("hello".utf8)))
        XCTAssertEqual(decoded[1], TransportPacket(channel: 3, payload: Data([0xAA, 0xBB, 0xCC])))
    }

    func testPRC1ReconnectHelloRoundtrip() throws {
        let token: UInt64 = 0x1122_3344_5566_7788
        let frame = PacketFraming.encodeReconnectHello(token: token)
        XCTAssertEqual(frame.count, 17)
        XCTAssertEqual(frame[0], 0xFE)
        let parsed = try PacketFraming.parseReconnectHelloFrame(frame)
        XCTAssertEqual(parsed, token)
    }

    func testRpcPacketAllKindsRoundtrip() throws {
        let raw = RpcPacket.raw(Data([1, 2, 3]))
        XCTAssertEqual(try RpcPacket.decode(raw.encode()), raw)

        let notify = RpcPacket.notify(cmdID: 202, body: Data("evt".utf8))
        XCTAssertEqual(try RpcPacket.decode(notify.encode()), notify)

        let req = RpcPacket.request(RpcRequest(cmdID: 101, requestID: 7, body: Data([9, 8])))
        XCTAssertEqual(try RpcPacket.decode(req.encode()), req)

        let resp = RpcPacket.response(RpcResponse(cmdID: 101, requestID: 7, result: 0, body: Data([4, 5])))
        XCTAssertEqual(try RpcPacket.decode(resp.encode()), resp)
    }

    func testBoundedVideoQueuePurge() {
        let q = BoundedVideoQueue()
        for i in 0..<4 {
            XCTAssertTrue(q.push(TransportPacket(channel: 2, payload: Data(repeating: UInt8(i), count: 1024))))
        }
        let (cnt, bytes) = q.purgeAll()
        XCTAssertEqual(cnt, 4)
        XCTAssertEqual(bytes, 4096)
        XCTAssertNil(q.pop())
    }
}
