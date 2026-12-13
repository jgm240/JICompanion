import XCTest
@testable import CompanionKit

private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
private func unhex(_ s: String) -> [UInt8] { stride(from: 0, to: s.count, by: 2).map { UInt8(s[s.index(s.startIndex, offsetBy: $0)..<s.index(s.startIndex, offsetBy: $0 + 2)], radix: 16)! } }

final class AuthTests: XCTestCase {
    func testXXTEAVectors() {
        let key = Array(0..<16).map(UInt8.init)
        XCTAssertEqual(hex(XXTEA.encrypt([UInt8](repeating: 0, count: 8), key: [UInt8](repeating: 0, count: 16))), "ab043705808c5d57") // published vector
        XCTAssertEqual(hex(XXTEA.encrypt(Array(100..<116).map(UInt8.init), key: key)), "a2f7526eb3d51c651423362856e4248a")
        XCTAssertEqual(hex(XXTEA.encrypt(Array(0..<8).map(UInt8.init), key: key)), "1f6acf9e18e5c6cf")
        XCTAssertEqual(hex(XXTEA.encrypt(Array(0..<32).map(UInt8.init), key: key)), "5ed842ca502cab85fe22e1c85e01a65138d6985b432a8ca5e7f77ab704fe6ca0")
        for n in [8, 16, 24, 32, 40] {
            let d = (0..<n).map { UInt8(truncatingIfNeeded: $0 * 7 + 3) }
            XCTAssertEqual(XXTEA.decrypt(XXTEA.encrypt(d, key: key), key: key), d)
        }
    }

    func testCompactFrameRoundTrip() {
        let m = GFDIMessage(type: 5104, payload: [1, 2, 3], txn: 7)
        let raw = m.encode()
        XCTAssertEqual(Array(raw[2...3]), [UInt8(104), UInt8(0x87)])
        XCTAssertEqual(GFDIMessage.decode(raw), m)
        XCTAssertEqual(GFDIMessage.decode(GFDIMessage(.response, [1, 2, 3], txn: 31).encode())?.txn, 31)
    }

    func testSecureSessionRoundTrip() {
        let key = (0..<16).map { UInt8($0 + 1) }
        let host = [1, 2, 3, 4].map(UInt8.init), dev = [9, 8, 7, 6].map(UInt8.init)
        let hostSide = SecureSession(key: key, hostIV: host, deviceIV: dev)
        let watchSide = SecureSession(key: key, hostIV: dev, deviceIV: host) // IV roles swapped
        for i in 0..<4 {
            let inner = GFDIMessage(.systemEvent, [UInt8(i), 0]).encode()
            let wire = hostSide.wrap(inner)
            XCTAssertEqual(watchSide.unwrap(wire), inner)
        }
        XCTAssertNil(watchSide.unwrap(hostSide.wrap([UInt8](repeating: 0, count: 3)))) // invalid inner length
    }

    /// Plays the watch side of the whole 5101…5111 exchange against `GarminAuth`.
    func testFullHandshakeAgainstScriptedWatch() {
        let mac = "AA:BB:CC:01:02:03"
        var seq: UInt8 = 0
        let auth = GarminAuth(mac: mac, record: nil, random: { n in seq &+= 1; return (0..<n).map { UInt8(truncatingIfNeeded: Int(seq) * 31 + $0) } })
        var established: SecureSession?
        var saved: PairingRecord?
        var failure: String?
        var toWatch: [GFDIMessage] = []

        func run(_ outs: [GarminAuth.Output]) {
            for o in outs {
                switch o {
                case .send(let m): toWatch.append(m)
                case .established(let s): established = s
                case .saveRecord(let r): saved = r
                case .failed(let f): failure = f
                default: break
                }
            }
        }
        func pull(_ type: UInt16) -> GFDIMessage? {
            guard let i = toWatch.firstIndex(where: { $0.type == type }) else { return nil }
            return toWatch.remove(at: i)
        }

        // watch → 5101
        run(auth.receive(GFDIMessage(.authNegotiation, [1, 1, 0, 0, 0])))
        let neg = pull(5000)!; XCTAssertEqual(Array(neg.payload.prefix(3)), [0xED, 0x13, 0]); XCTAssertEqual(Array(neg.payload.dropFirst(3)), [0, 0, 1, 0, 0, 0]) // ok, no saved key, mask 1
        // watch → 5103 (just works)
        run(auth.receive(GFDIMessage(.stkBegin, [0, 30, 0, 0, 0, 1])))
        XCTAssertEqual(Array(pull(5000)!.payload.dropFirst(3)), [0, 0xFF])
        // host sent 5104 confirm
        let req5104 = pull(5104)!
        XCTAssertNil(req5104.txn)   // ordinary frames: older firmware rejects compact ones
        let zeroKey = [UInt8](repeating: 0, count: 16)
        // watch replies with its own confirm (computed from its random)
        let devRandom = (0..<16).map { UInt8(200 &+ $0) }
        let devConfirm = GarminAuth.confirm(mac: mac, passkey: zeroKey, random: devRandom)!
        // the host's confirm must verify against the host random it will reveal in 5105
        run(auth.receive(GFDIMessage.response(to: 5104, extra: [0] + devConfirm, txn: req5104.txn)))
        let req5105 = pull(5105)!
        XCTAssertEqual(GarminAuth.confirm(mac: mac, passkey: zeroKey, random: req5105.payload), req5104.payload) // host confirm is consistent
        run(auth.receive(GFDIMessage.response(to: 5105, extra: [0] + devRandom, txn: req5105.txn)))
        let req5106 = pull(5106)!; XCTAssertEqual(req5106.payload, [0])
        // watch derives the same STK and sends 5107 with an LTK
        let stk = GarminAuth.shortTermKey(passkey: zeroKey, hostRandom: req5105.payload, deviceRandom: devRandom)
        let ltk = (0..<16).map { UInt8(50 + $0) }, ediv: [UInt8] = [7, 8], rand = (0..<8).map { UInt8(90 + $0) }
        let block = XXTEA.encrypt(ltk + ediv + rand + [0, 0, 0, 0, 0, 0], key: stk)
        run(auth.receive(GFDIMessage(.ltkDistribution, [0] + block)))
        XCTAssertEqual(saved, PairingRecord(ltk: ltk, ediv: ediv, rand: rand))
        XCTAssertEqual(Array(pull(5000)!.payload.dropFirst(3)), [0])
        // 5108: SKD exchange
        let devSKD = (0..<8).map { UInt8(120 + $0) }
        run(auth.receive(GFDIMessage(.sessionSKD, devSKD)))
        let skdAck = pull(5000)!; XCTAssertEqual(skdAck.payload[3], 0)
        let hostSKD = Array(skdAck.payload[4..<12])
        let sessionKey = XXTEA.encrypt(devSKD + hostSKD, key: ltk)
        // 5109: verification (watch sends the key encrypted with itself, + 8 bytes)
        run(auth.receive(GFDIMessage(.sessionVerification, [0] + XXTEA.encrypt(sessionKey + [UInt8](repeating: 0, count: 8), key: sessionKey))))
        XCTAssertEqual(Array(pull(5000)!.payload.dropFirst(3)), [0])
        // 5111: secure session
        var req = [UInt8](repeating: 0, count: 16); req[0] = 3; req.replaceSubrange(8..<12, with: [0xA, 0xB, 0xC, 0xD])
        run(auth.receive(GFDIMessage(.secureSession, XXTEA.encrypt(req, key: sessionKey))))
        let ack = pull(5000)!
        let resp = XXTEA.decrypt(Array(ack.payload.dropFirst(3)), key: sessionKey)
        XCTAssertEqual(resp[0], 3)
        XCTAssertNil(failure)
        let s = try! XCTUnwrap(established)
        XCTAssertEqual(s.deviceIV, [0xA, 0xB, 0xC, 0xD])
        XCTAssertEqual(Array(resp[8..<12]), s.hostIV)
    }

    func testReconnectUsesSavedKey() {
        let rec = PairingRecord(ltk: [UInt8](repeating: 1, count: 16), ediv: [3, 4], rand: [UInt8](repeating: 5, count: 8))
        let auth = GarminAuth(mac: "AA:BB:CC:01:02:03", record: rec)
        let outs = auth.receive(GFDIMessage(.authNegotiation, [1, 1, 0, 0, 0]))
        var sent: [GFDIMessage] = []
        for o in outs { if case .send(let m) = o { sent.append(m) } }
        XCTAssertEqual(sent[0].payload[4], 1)                  // "I have a saved key"
        XCTAssertEqual(sent[1].type, 5102); XCTAssertEqual(sent[1].payload, [3, 4] + [UInt8](repeating: 5, count: 8))
    }
}
