import XCTest
@testable import LoopCore

final class TunnelTests: XCTestCase {
    private func packet(source: [UInt8], destination: [UInt8], proto: UInt8 = 6) -> Data {
        var bytes = [UInt8](repeating: 0, count: 40)
        bytes[0] = 0x45
        bytes[9] = proto
        bytes.replaceSubrange(12..<16, with: source)
        bytes.replaceSubrange(16..<20, with: destination)
        return Data(bytes)
    }

    func testReflectsOnlyDeviceToPeerTCP() {
        let out = LoopbackPacket.reflected(packet(source: [10, 7, 0, 0], destination: [10, 7, 0, 1]))
        XCTAssertEqual(out.map { Array($0[12..<20]) }, [10, 7, 0, 1, 10, 7, 0, 0])
        XCTAssertNil(LoopbackPacket.reflected(packet(source: [10, 7, 0, 0], destination: [10, 7, 0, 1], proto: 17)))
        XCTAssertNil(LoopbackPacket.reflected(packet(source: [192, 168, 1, 5], destination: [10, 7, 0, 1])))
        XCTAssertNil(LoopbackPacket.reflected(packet(source: [10, 7, 0, 0], destination: [8, 8, 8, 8])))
        XCTAssertNil(LoopbackPacket.reflected(Data([0x45, 0])))
    }

    func testPairingFileCheck() throws {
        let valid = try PropertyListSerialization.data(
            fromPropertyList: ["private_key": Data([1]), "public_key": Data([2])], format: .xml, options: 0)
        XCTAssertEqual(PairingFileCheck.check(valid), .valid)
        let lockdown = try PropertyListSerialization.data(
            fromPropertyList: ["HostPrivateKey": Data([1])], format: .xml, options: 0)
        XCTAssertEqual(PairingFileCheck.check(lockdown), .lockdown)
        XCTAssertEqual(PairingFileCheck.check(Data("nope".utf8)), .invalid("Not a property list"))
    }

    func testPortCandidates() {
        let services = [
            PairingService(name: "other", port: 50001, addresses: [], isLocal: false),
            PairingService(name: "mine", port: 50002, addresses: [], isLocal: true),
        ]
        XCTAssertEqual(PairingPorts.candidates(services), [50002, 50001, 49152])
        XCTAssertEqual(PairingPorts.manual(" 49152 "), 49152)
        XCTAssertNil(PairingPorts.manual("0"))
    }

    func testDDIMethodByVersion() {
        XCTAssertEqual(DDIMethod.method(major: 27, minor: 2), .cryptex)
        XCTAssertEqual(DDIMethod.method(major: 26, minor: 3), .personalized)
        XCTAssertEqual(DDIMethod.method(major: 18, minor: 5), .personalized)
    }
}
