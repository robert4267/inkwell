import CoreContracts
import Metal

/// Slice 0 check that the GPU is reachable. The renderer arrives in Slice 1.
public enum MetalSupport {
    public static func deviceName() -> String? {
        MTLCreateSystemDefaultDevice()?.name
    }
}
