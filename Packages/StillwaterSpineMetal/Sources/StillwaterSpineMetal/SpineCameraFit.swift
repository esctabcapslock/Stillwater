import CoreGraphics
import simd

/// Places a camera rectangle, given in skeleton coordinates, inside a view.
///
/// Both spaces point y down: the camera's `minY` edge is the top of the view, and view points are measured from
/// the top-left corner. The rectangle is scaled uniformly to fit and centered.
public struct SpineCameraFit {
    public var camera: CGRect
    public var viewSize: CGSize

    public init(camera: CGRect, viewSize: CGSize) {
        self.camera = camera
        self.viewSize = viewSize
    }

    /// View points per skeleton unit.
    public var scale: CGFloat {
        guard camera.width > 0, camera.height > 0 else { return 1 }
        return min(viewSize.width / camera.width, viewSize.height / camera.height)
    }

    public func viewPoint(fromSkeleton point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x - camera.midX) * scale + viewSize.width / 2,
            y: (point.y - camera.midY) * scale + viewSize.height / 2
        )
    }

    public func skeletonPoint(fromView point: CGPoint) -> CGPoint {
        let scale = max(scale, .leastNonzeroMagnitude)
        return CGPoint(
            x: (point.x - viewSize.width / 2) / scale + camera.midX,
            y: (point.y - viewSize.height / 2) / scale + camera.midY
        )
    }

    /// Skeleton coordinates to Metal clip space, whose y axis points up.
    public var clipTransform: simd_float4x4 {
        guard viewSize.width > 0, viewSize.height > 0 else { return matrix_identity_float4x4 }
        let scaleX = Float(2 * scale / viewSize.width)
        let scaleY = Float(-2 * scale / viewSize.height)
        return simd_float4x4(columns: (
            SIMD4(scaleX, 0, 0, 0),
            SIMD4(0, scaleY, 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(-scaleX * Float(camera.midX), -scaleY * Float(camera.midY), 0, 1)
        ))
    }
}
