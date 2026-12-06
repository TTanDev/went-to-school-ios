import Foundation

// 青果教务的 DES 变体。
// 注意：这不是教科书 DES —— 密钥扩展用了列转置写法的 PC1，
// 与标准 DES 不同，所以不能用 CryptoKit 或任何现成 DES 实现。
// 本文件的常量表由 Dart 版本（已与教务系统原始 JS 对拍通过）脚本生成。
private let ipTable: [UInt8] = [
58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4,
62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8,
57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7,
]

private let fpTable: [UInt8] = [
40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31,
38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29,
36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25,
]

private let pTable: [UInt8] = [
15, 6, 19, 20, 28, 11, 27, 16, 0, 14, 22, 25, 4, 17, 30, 9,
1, 7, 23, 13, 31, 26, 2, 8, 18, 12, 29, 5, 21, 10, 3, 24,
]

private let pc2Table: [UInt8] = [
13, 16, 10, 23, 0, 4, 2, 27, 14, 5, 20, 9, 22, 18, 11, 3,
25, 7, 15, 6, 26, 19, 12, 1, 40, 51, 30, 36, 46, 54, 29, 39,
50, 44, 32, 47, 43, 48, 38, 55, 33, 52, 45, 41, 49, 35, 28, 31,
]

private let loopTable: [UInt8] = [
1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1,
]

private let sBoxTable: [[[UInt8]]] = [
[
    [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7],
    [0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8],
    [4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0],
    [15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13]
],
[
    [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10],
    [3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5],
    [0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15],
    [13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9]
],
[
    [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8],
    [13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1],
    [13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7],
    [1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12]
],
[
    [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15],
    [13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9],
    [10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4],
    [3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14]
],
[
    [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9],
    [14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6],
    [4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14],
    [11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3]
],
[
    [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11],
    [10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8],
    [9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6],
    [4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13]
],
[
    [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1],
    [13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6],
    [1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2],
    [6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12]
],
[
    [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7],
    [1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2],
    [7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8],
    [2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11]
]
]

enum KingoDES {
    /// 明文按 4 个 UTF-16 code unit 切块（8 字节大端），密钥同样每 4 字符一组，
    /// 每个明文块依次过一遍每个密钥块。
    static func encrypt(_ plain: String, key: String) -> String {
        let keyBlocks = keyBlocks(for: key)
        guard !keyBlocks.isEmpty else { return "" }
        let units = Array(plain.utf16)

        var out = ""
        var i = 0
        while i < units.count {
            let end = min(i + 4, units.count)
            var block = [UInt8](repeating: 0, count: 8)
            for j in 0..<(end - i) {
                let u = units[i + j]
                block[j * 2] = UInt8(u >> 8)
                block[j * 2 + 1] = UInt8(u & 0xFF)
            }
            var bits = Self.strToBt(block)
            for k in keyBlocks { bits = Self.enc(bits, k) }
            out += Self.btToHex(bits)
            i = end
        }
        return out
    }

    private static func keyBlocks(for key: String) -> [[UInt8]] {
        let units = Array(key.utf16)
        guard !units.isEmpty else { return [] }
        var blocks: [[UInt8]] = []
        var i = 0
        while i < units.count {
            let end = min(i + 4, units.count)
            var block = [UInt8](repeating: 0, count: 8)
            for j in 0..<(end - i) {
                let u = units[i + j]
                block[j * 2] = UInt8(u >> 8)
                block[j * 2 + 1] = UInt8(u & 0xFF)
            }
            blocks.append(Self.strToBt(block))
            i = end
        }
        return blocks
    }

    private static func strToBt(_ bytes: [UInt8]) -> [UInt8] {
        var bits = [UInt8](repeating: 0, count: 64)
        for i in 0..<8 {
            for j in 0..<8 {
                bits[i * 8 + j] = (bytes[i] >> (7 - UInt8(j))) & 1
            }
        }
        return bits
    }

    private static func btToHex(_ bits: [UInt8]) -> String {
        var out = ""
        for i in 0..<16 {
            var v: UInt8 = 0
            for j in 0..<4 { v = (v << 1) | bits[i * 4 + j] }
            // 必须大写：这串十六进制会直接参与 base64
            out += String(v, radix: 16, uppercase: true)
        }
        return out
    }

    private static func initPermute(_ d: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 64)
        for i in 0..<64 { out[i] = d[Int(ipTable[i]) - 1] }
        return out
    }

    private static func finallyPermute(_ d: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 64)
        for i in 0..<64 { out[i] = d[Int(fpTable[i]) - 1] }
        return out
    }

    private static func expand(_ right: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 48)
        for i in 0..<8 {
            out[i * 6 + 0] = (i == 0) ? right[31] : right[i * 4 - 1]
            out[i * 6 + 1] = right[i * 4 + 0]
            out[i * 6 + 2] = right[i * 4 + 1]
            out[i * 6 + 3] = right[i * 4 + 2]
            out[i * 6 + 4] = right[i * 4 + 3]
            out[i * 6 + 5] = (i == 7) ? right[0] : right[i * 4 + 4]
        }
        return out
    }

    private static func sBoxPermute(_ e: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        for m in 0..<8 {
            let row = Int(e[m * 6 + 0]) * 2 + Int(e[m * 6 + 5])
            let col = Int(e[m * 6 + 1]) * 8 + Int(e[m * 6 + 2]) * 4
                + Int(e[m * 6 + 3]) * 2 + Int(e[m * 6 + 4])
            let v = sBoxTable[m][row][col]
            for n in 0..<4 { out[m * 4 + n] = (v >> (3 - UInt8(n))) & 1 }
        }
        return out
    }

    private static func pPermute(_ s: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 { out[i] = s[Int(pTable[i])] }
        return out
    }

    private static func xor(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: a.count)
        for i in 0..<a.count { out[i] = a[i] ^ b[i] }
        return out
    }

    private static func generateKeys(_ keyByte: [UInt8]) -> [[UInt8]] {
        var key = [UInt8](repeating: 0, count: 56)
        for i in 0..<7 {
            var j = 0
            var k = 7
            while j < 8 {
                key[i * 8 + j] = keyByte[8 * k + i]
                j += 1
                k -= 1
            }
        }

        var keys: [[UInt8]] = []
        for i in 0..<16 {
            for _ in 0..<Int(loopTable[i]) {
                let tempLeft = key[0]
                let tempRight = key[28]
                for k in 0..<27 {
                    key[k] = key[k + 1]
                    key[28 + k] = key[29 + k]
                }
                key[27] = tempLeft
                key[55] = tempRight
            }
            var tempKey = [UInt8](repeating: 0, count: 48)
            for m in 0..<48 { tempKey[m] = key[Int(pc2Table[m])] }
            keys.append(tempKey)
        }
        return keys
    }

    private static func enc(_ dataByte: [UInt8], _ keyByte: [UInt8]) -> [UInt8] {
        let keys = generateKeys(keyByte)
        let ipByte = initPermute(dataByte)
        var left = Array(ipByte[0..<32])
        var right = Array(ipByte[32..<64])
        for i in 0..<16 {
            let tempLeft = left
            left = right
            right = xor(pPermute(sBoxPermute(xor(expand(right), keys[i]))), tempLeft)
        }
        return finallyPermute(right + left)
    }
}
