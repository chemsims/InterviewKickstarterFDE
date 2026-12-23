import Foundation

/// Deterministic UUIDs from strings (two FNV-1a 64-bit hashes). Not cryptographic;
/// only needs to be stable across launches and unlikely to collide within one app.
enum StableID {
    static func uuid(for key: String) -> UUID {
        let a = fnv1a(key, seed: 0xcbf2_9ce4_8422_2325)
        let b = fnv1a(key, seed: 0x8422_2325_cbf2_9ce4)
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8(truncatingIfNeeded: a >> (56 - 8 * UInt64(i)))
            bytes[8 + i] = UInt8(truncatingIfNeeded: b >> (56 - 8 * UInt64(i)))
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x80 // version 8 (custom)
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private static func fnv1a(_ s: String, seed: UInt64) -> UInt64 {
        var h = seed
        for byte in s.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01B3
        }
        return h
    }
}
