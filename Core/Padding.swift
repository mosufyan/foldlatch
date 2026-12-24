import Foundation

/// Hides real sizes from whoever stores the sealed files, such as a backup folder's host.
enum Padding {
    /// Fixed steps for small things, where even a rough size says a lot. Above that the Padmé scheme, which costs at most 12%.
    static func size(_ n: Int) -> Int {
        for step in [4096, 16_384, 65_536] where n <= step { return step }
        let e = Int.bitWidth - 1 - n.leadingZeroBitCount, s = Int.bitWidth - e.leadingZeroBitCount, mask = (1 << (e - s)) - 1
        return (n + mask) & ~mask
    }
    static func wrap(_ d: Data) -> Data { var o = Data(); o.appendInt(UInt64(d.count)); o += d; o += Data(count: size(o.count) - o.count); return o }
    static func unwrap(_ d: Data) throws -> Data {
        guard d.count >= 8, let n = Int(exactly: d.int(at: 0, as: UInt64.self)), n <= d.count - 8, d.dropFirst(8 + n).allSatisfy({ $0 == 0 }) else { throw VaultError.damaged }
        return Data(d.dropFirst(8).prefix(n))
    }
}
