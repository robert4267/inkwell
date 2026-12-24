/// Constants for the per-page binary container. Everything is little-endian:
/// magic, version, then records of tag (UInt16), length (UInt32), payload, CRC32 (UInt32) of all three.
/// Existing values are frozen. Readers skip tags they do not know.
public enum PageFileFormat {
    /// "INKP"
    public static let magic: [UInt8] = [0x49, 0x4E, 0x4B, 0x50]
    public static let version: UInt16 = 1
    /// Stored coordinate units per page point.
    public static let unitsPerPoint: Float = 100

    public enum Tag: UInt16, Sendable, CaseIterable {
        case pageInfo = 0x0001
        case stroke = 0x0010
        case strokeStyle = 0x0011
        case strokePoints = 0x0012
        case textBox = 0x0020
        case image = 0x0021
        case shape = 0x0022
        case stickyNote = 0x0023
        case link = 0x0024
        /// One logged `PageEdit`, in the change log beside a page file.
        case edit = 0x0030
        /// Which page file a change log continues.
        case logInfo = 0x0031
        case end = 0xFFFF
    }
}
