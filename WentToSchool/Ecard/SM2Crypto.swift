import Foundation
import Security

/// 纯 Swift 国密 SM3（GM/T 0004-2012）与 SM2 公钥加密（GM/T 0003.2-2012，C1||C3||C2，带 04 前缀）。
/// 零第三方依赖，用于一卡通 SSO 登录凭据加密。
enum SM2Crypto {

    // MARK: - SM3 Hash (GM/T 0004-2012)

    static func sm3(_ data: Data) -> [UInt8] {
        var msg = [UInt8](data)
        let bitLen = UInt64(msg.count) * 8
        msg.append(0x80)
        while (msg.count % 64) != 56 {
            msg.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            msg.append(UInt8((bitLen >> shift) & 0xFF))
        }

        var v: [UInt32] = [
            0x7380166F, 0x4914B2B9, 0x172442D7, 0xDA8A0600,
            0xA96F30BC, 0x163138AA, 0xE38DEE4D, 0xB0FB0E4E
        ]

        @inline(__always) func rotl(_ x: UInt32, _ n: Int) -> UInt32 {
            let s = n & 31
            return s == 0 ? x : (x << s) | (x >> (32 - s))
        }
        @inline(__always) func p0(_ x: UInt32) -> UInt32 { x ^ rotl(x, 9) ^ rotl(x, 17) }
        @inline(__always) func p1(_ x: UInt32) -> UInt32 { x ^ rotl(x, 15) ^ rotl(x, 23) }

        var w = [UInt32](repeating: 0, count: 68)
        var w1 = [UInt32](repeating: 0, count: 64)

        for offset in stride(from: 0, to: msg.count, by: 64) {
            for i in 0..<16 {
                let idx = offset + i * 4
                w[i] = (UInt32(msg[idx]) << 24)
                    | (UInt32(msg[idx + 1]) << 16)
                    | (UInt32(msg[idx + 2]) << 8)
                    | UInt32(msg[idx + 3])
            }
            for j in 16..<68 {
                w[j] = p1(w[j - 16] ^ w[j - 9] ^ rotl(w[j - 3], 15))
                    ^ rotl(w[j - 13], 7)
                    ^ w[j - 6]
            }
            for j in 0..<64 {
                w1[j] = w[j] ^ w[j + 4]
            }

            var a = v[0], b = v[1], c = v[2], d = v[3]
            var e = v[4], f = v[5], g = v[6], h = v[7]

            for j in 0..<64 {
                let tj: UInt32 = j < 16 ? 0x79CC4519 : 0x7A879D8A
                let ss1 = rotl(rotl(a, 12) &+ e &+ rotl(tj, j % 32), 7)
                let ss2 = ss1 ^ rotl(a, 12)
                let ff: UInt32 = j < 16 ? (a ^ b ^ c) : ((a & b) | (a & c) | (b & c))
                let gg: UInt32 = j < 16 ? (e ^ f ^ g) : ((e & f) | (~e & g))
                let tt1 = ff &+ d &+ ss2 &+ w1[j]
                let tt2 = gg &+ h &+ ss1 &+ w[j]
                d = c
                c = rotl(b, 9)
                b = a
                a = tt1
                h = g
                g = rotl(f, 19)
                f = e
                e = p0(tt2)
            }

            v[0] ^= a; v[1] ^= b; v[2] ^= c; v[3] ^= d
            v[4] ^= e; v[5] ^= f; v[6] ^= g; v[7] ^= h
        }

        var out = [UInt8](repeating: 0, count: 32)
        for i in 0..<8 {
            out[i * 4] = UInt8((v[i] >> 24) & 0xFF)
            out[i * 4 + 1] = UInt8((v[i] >> 16) & 0xFF)
            out[i * 4 + 2] = UInt8((v[i] >> 8) & 0xFF)
            out[i * 4 + 3] = UInt8(v[i] & 0xFF)
        }
        return out
    }

    // MARK: - 256-bit Unsigned Integer (little-endian limbs)

    private struct U256: Equatable {
        var w0: UInt64
        var w1: UInt64
        var w2: UInt64
        var w3: UInt64

        static let zero = U256(w0: 0, w1: 0, w2: 0, w3: 0)
        static let one = U256(w0: 1, w1: 0, w2: 0, w3: 0)

        var isZero: Bool { (w0 | w1 | w2 | w3) == 0 }

        init(w0: UInt64, w1: UInt64, w2: UInt64, w3: UInt64) {
            self.w0 = w0; self.w1 = w1; self.w2 = w2; self.w3 = w3
        }

        init?(hex: String) {
            let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count == 64 else { return nil }
            let bytes = Self.hexToBytes(clean)
            guard bytes.count == 32 else { return nil }
            self.init(bigEndianBytes: bytes)
        }

        init(bigEndianBytes b: [UInt8]) {
            func load(_ start: Int) -> UInt64 {
                var r: UInt64 = 0
                for i in 0..<8 { r = (r << 8) | UInt64(b[start + i]) }
                return r
            }
            self.w3 = load(0)
            self.w2 = load(8)
            self.w1 = load(16)
            self.w0 = load(24)
        }

        func toBigEndianBytes() -> [UInt8] {
            var out = [UInt8](repeating: 0, count: 32)
            let limbs = [w3, w2, w1, w0]
            for (idx, v) in limbs.enumerated() {
                for i in 0..<8 {
                    out[idx * 8 + i] = UInt8((v >> ((7 - i) * 8)) & 0xFF)
                }
            }
            return out
        }

        func bit(_ index: Int) -> Bool {
            let limb = index >> 6
            let bitIdx = index & 63
            switch limb {
            case 0: return ((w0 >> bitIdx) & 1) != 0
            case 1: return ((w1 >> bitIdx) & 1) != 0
            case 2: return ((w2 >> bitIdx) & 1) != 0
            case 3: return ((w3 >> bitIdx) & 1) != 0
            default: return false
            }
        }

        static func < (lhs: U256, rhs: U256) -> Bool {
            if lhs.w3 != rhs.w3 { return lhs.w3 < rhs.w3 }
            if lhs.w2 != rhs.w2 { return lhs.w2 < rhs.w2 }
            if lhs.w1 != rhs.w1 { return lhs.w1 < rhs.w1 }
            return lhs.w0 < rhs.w0
        }

        static func >= (lhs: U256, rhs: U256) -> Bool { !(lhs < rhs) }

        static func addWithCarry(_ a: U256, _ b: U256) -> (U256, Bool) {
            let (s0, o0) = a.w0.addingReportingOverflow(b.w0)
            let (s1a, o1a) = a.w1.addingReportingOverflow(b.w1)
            let (s1, o1b) = s1a.addingReportingOverflow(o0 ? 1 : 0)
            let c1 = o1a || o1b
            let (s2a, o2a) = a.w2.addingReportingOverflow(b.w2)
            let (s2, o2b) = s2a.addingReportingOverflow(c1 ? 1 : 0)
            let c2 = o2a || o2b
            let (s3a, o3a) = a.w3.addingReportingOverflow(b.w3)
            let (s3, o3b) = s3a.addingReportingOverflow(c2 ? 1 : 0)
            return (U256(w0: s0, w1: s1, w2: s2, w3: s3), o3a || o3b)
        }

        static func subWithBorrow(_ a: U256, _ b: U256) -> (U256, Bool) {
            let (d0, o0) = a.w0.subtractingReportingOverflow(b.w0)
            let (d1a, o1a) = a.w1.subtractingReportingOverflow(b.w1)
            let (d1, o1b) = d1a.subtractingReportingOverflow(o0 ? 1 : 0)
            let b1 = o1a || o1b
            let (d2a, o2a) = a.w2.subtractingReportingOverflow(b.w2)
            let (d2, o2b) = d2a.subtractingReportingOverflow(b1 ? 1 : 0)
            let b2 = o2a || o2b
            let (d3a, o3a) = a.w3.subtractingReportingOverflow(b.w3)
            let (d3, o3b) = d3a.subtractingReportingOverflow(b2 ? 1 : 0)
            return (U256(w0: d0, w1: d1, w2: d2, w3: d3), o3a || o3b)
        }

        static func hexToBytes(_ hex: String) -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(hex.count / 2)
            var idx = hex.startIndex
            while idx < hex.endIndex {
                let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
                guard let v = UInt8(hex[idx..<next], radix: 16) else { return [] }
                out.append(v)
                idx = next
            }
            return out
        }
    }

    // MARK: - sm2p256v1 Curve Constants (GM/T 0003.2-2012)

    private static let p = U256(hex: "FFFFFFFEFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF00000000FFFFFFFFFFFFFFFF")!
    private static let pMinus2 = U256(hex: "FFFFFFFEFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF00000000FFFFFFFFFFFFFFFD")!
    private static let a = U256(hex: "FFFFFFFEFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF00000000FFFFFFFFFFFFFFFC")!
    private static let n = U256(hex: "FFFFFFFEFFFFFFFFFFFFFFFFFFFFFFFF7203DF6B21C6052B53BBF40939D54123")!
    private static let gx = U256(hex: "32C4AE2C1F1981195F9904466A39C9948FE30BBFF2660BE1715A4589334C74C7")!
    private static let gy = U256(hex: "BC3736A2F4F6779C59BDCEE36B692153D0A9877CC62A474002DF32E52139F0A0")!

    // MARK: - Field Arithmetic mod p

    private static func modAdd(_ x: U256, _ y: U256) -> U256 {
        let (s, carry) = U256.addWithCarry(x, y)
        if carry || s >= p {
            return U256.subWithBorrow(s, p).0
        }
        return s
    }

    private static func modSub(_ x: U256, _ y: U256) -> U256 {
        let (d, borrow) = U256.subWithBorrow(x, y)
        if borrow {
            return U256.addWithCarry(d, p).0
        }
        return d
    }

    /// 256×256 → 512 位乘法后再对 sm2p256v1 的素数 p 做精确约简
    private static func modMul(_ x: U256, _ y: U256) -> U256 {
        let aArr = [x.w0, x.w1, x.w2, x.w3]
        let bArr = [y.w0, y.w1, y.w2, y.w3]
        var prod = [UInt64](repeating: 0, count: 8)
        for i in 0..<4 {
            var carry: UInt64 = 0
            for j in 0..<4 {
                let (hi, lo) = aArr[i].multipliedFullWidth(by: bArr[j])
                let (s1, o1) = prod[i + j].addingReportingOverflow(lo)
                let (s2, o2) = s1.addingReportingOverflow(carry)
                prod[i + j] = s2
                carry = hi &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            prod[i + 4] = prod[i + 4] &+ carry
        }

        // 用 256-bit 位移-减法精确约简（仅 256 次循环，零溢出风险，单次 ~4μs）
        var rem = U256(w0: prod[4], w1: prod[5], w2: prod[6], w3: prod[7])
        if rem >= p { rem = U256.subWithBorrow(rem, p).0 }
        for limbIdx in stride(from: 3, through: 0, by: -1) {
            let word = prod[limbIdx]
            for bitIdx in stride(from: 63, through: 0, by: -1) {
                let (doubled, carry) = U256.addWithCarry(rem, rem)
                let nextBit: UInt64 = (word >> bitIdx) & 1
                var next = U256(w0: doubled.w0 | nextBit, w1: doubled.w1, w2: doubled.w2, w3: doubled.w3)
                if carry || next >= p {
                    next = U256.subWithBorrow(next, p).0
                }
                rem = next
            }
        }
        return rem
    }

    private static func modSqr(_ x: U256) -> U256 { modMul(x, x) }

    /// 费马小定理求逆：x^(p-2) mod p
    private static func modInv(_ x: U256) -> U256 {
        var result = U256.one
        var base = x
        for i in 0..<256 {
            if pMinus2.bit(i) {
                result = modMul(result, base)
            }
            base = modSqr(base)
        }
        return result
    }

    // MARK: - Jacobian Point Arithmetic

    private struct JPoint {
        var x: U256
        var y: U256
        var z: U256
        var isInfinity: Bool { z.isZero }
        static let infinity = JPoint(x: .one, y: .one, z: .zero)
    }

    private static func pointDouble(_ pt: JPoint) -> JPoint {
        if pt.isInfinity || pt.y.isZero { return .infinity }
        let z2 = modSqr(pt.z)
        // 因为 sm2p256v1 满足 a = p - 3，M = 3 * (X - Z^2) * (X + Z^2)
        let t1 = modSub(pt.x, z2)
        let t2 = modAdd(pt.x, z2)
        let m1 = modMul(t1, t2)
        let m = modAdd(modAdd(m1, m1), m1) // 3 * m1

        let y2 = modSqr(pt.y)
        let s1 = modMul(pt.x, y2)
        let s2 = modAdd(s1, s1)
        let s = modAdd(s2, s2) // 4 * X * Y^2

        let x3 = modSub(modSqr(m), modAdd(s, s))

        let y4 = modSqr(y2)
        let y4x2 = modAdd(y4, y4)
        let y4x4 = modAdd(y4x2, y4x2)
        let y4x8 = modAdd(y4x4, y4x4) // 8 * Y^4
        let y3 = modSub(modMul(m, modSub(s, x3)), y4x8)

        let yz = modMul(pt.y, pt.z)
        let z3 = modAdd(yz, yz)
        return JPoint(x: x3, y: y3, z: z3)
    }

    private static func pointAdd(_ p1: JPoint, _ p2: JPoint) -> JPoint {
        if p1.isInfinity { return p2 }
        if p2.isInfinity { return p1 }

        let z1z1 = modSqr(p1.z)
        let z2z2 = modSqr(p2.z)
        let u1 = modMul(p1.x, z2z2)
        let u2 = modMul(p2.x, z1z1)
        let s1 = modMul(p1.y, modMul(p2.z, z2z2))
        let s2 = modMul(p2.y, modMul(p1.z, z1z1))

        if u1 == u2 {
            if s1 == s2 { return pointDouble(p1) }
            return .infinity
        }

        let h = modSub(u2, u1)
        let r = modSub(s2, s1)
        let h2 = modSqr(h)
        let h3 = modMul(h, h2)
        let u1h2 = modMul(u1, h2)

        let x3 = modSub(modSub(modSqr(r), h3), modAdd(u1h2, u1h2))
        let y3 = modSub(modMul(r, modSub(u1h2, x3)), modMul(s1, h3))
        let z3 = modMul(h, modMul(p1.z, p2.z))
        return JPoint(x: x3, y: y3, z: z3)
    }

    private static func scalarMul(_ k: U256, _ base: (U256, U256)) -> (U256, U256)? {
        var acc = JPoint.infinity
        let addend = JPoint(x: base.0, y: base.1, z: .one)
        for i in stride(from: 255, through: 0, by: -1) {
            acc = pointDouble(acc)
            if k.bit(i) {
                acc = pointAdd(acc, addend)
            }
        }
        if acc.isInfinity { return nil }
        let zInv = modInv(acc.z)
        let zInv2 = modSqr(zInv)
        let zInv3 = modMul(zInv2, zInv)
        return (modMul(acc.x, zInv2), modMul(acc.y, zInv3))
    }

    // MARK: - KDF (GM/T 0003.2-2012)

    private static func kdf(_ z: [UInt8], length: Int) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(length + 32)
        var ct: UInt32 = 1
        var input = Data(capacity: z.count + 4)
        while out.count < length {
            input.removeAll(keepingCapacity: true)
            input.append(contentsOf: z)
            input.append(UInt8((ct >> 24) & 0xFF))
            input.append(UInt8((ct >> 16) & 0xFF))
            input.append(UInt8((ct >> 8) & 0xFF))
            input.append(UInt8(ct & 0xFF))
            out.append(contentsOf: sm3(input))
            ct &+= 1
        }
        return Array(out.prefix(length))
    }

    private static func randomScalar() -> U256 {
        var bytes = [UInt8](repeating: 0, count: 32)
        while true {
            _ = SecRandomCopyBytes(kSecRandomDefault, 32, &bytes)
            let k = U256(bigEndianBytes: bytes)
            if !k.isZero && k < n {
                return k
            }
        }
    }

    // MARK: - Public Encrypt API (C1||C3||C2 with 04 prefix)

    /// SM2 加密，返回小写十六进制字符串：`04 || C1(x||y) || C3 || C2`。
    static func encryptHex(plain: Data, publicKeyHex: String) -> String? {
        var pk = publicKeyHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if pk.hasPrefix("04") && pk.count == 130 {
            pk = String(pk.dropFirst(2))
        }
        guard pk.count == 128,
              let px = U256(hex: String(pk.prefix(64))),
              let py = U256(hex: String(pk.suffix(64))) else {
            return nil
        }

        let msg = [UInt8](plain)
        for _ in 0..<16 {
            let k = randomScalar()
            guard let c1 = scalarMul(k, (gx, gy)),
                  let s = scalarMul(k, (px, py)) else { continue }

            let x2Bytes = s.0.toBigEndianBytes()
            let y2Bytes = s.1.toBigEndianBytes()
            let t = kdf(x2Bytes + y2Bytes, length: msg.count)
            if t.allSatisfy({ $0 == 0 }) { continue }

            var c2 = [UInt8](repeating: 0, count: msg.count)
            for i in 0..<msg.count {
                c2[i] = msg[i] ^ t[i]
            }

            var c3In = Data(capacity: 64 + msg.count)
            c3In.append(contentsOf: x2Bytes)
            c3In.append(contentsOf: msg)
            c3In.append(contentsOf: y2Bytes)
            let c3 = sm3(c3In)

            let allBytes: [UInt8] = [0x04] + c1.0.toBigEndianBytes() + c1.1.toBigEndianBytes() + c3 + c2
            return allBytes.map { String(format: "%02x", $0) }.joined()
        }
        return nil
    }
}
