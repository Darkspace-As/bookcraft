import Foundation

/// Integer crop bounds in an orientation-normalized image. No UIKit dependency.
public struct CoverCropRectangle: Equatable, Sendable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
}

public enum CoverCropGeometry {
    public static func rectangle(width: Int, height: Int, ratio: Double?, zoom: Double,
                                 horizontal: Double, vertical: Double) throws -> CoverCropRectangle {
        guard (1...8192).contains(width), (1...8192).contains(height),
              zoom.isFinite, (1...3).contains(zoom),
              horizontal.isFinite, vertical.isFinite,
              (-1...1).contains(horizontal), (-1...1).contains(vertical),
              ratio.map({ $0.isFinite && (0.25...4).contains($0) }) ?? true else {
            throw BookError.invalid("cover crop geometry")
        }
        let w = Double(width), h = Double(height), r = ratio ?? w / h
        let baseWidth = ratio == nil ? w : min(w, h * r)
        let baseHeight = ratio == nil ? h : min(h, w / r)
        let croppedWidth = max(1, min(width, Int((baseWidth / zoom).rounded(.down))))
        let croppedHeight = max(1, min(height, Int((baseHeight / zoom).rounded(.down))))
        let freeX = width - croppedWidth, freeY = height - croppedHeight
        let x = max(0, min(freeX, Int((Double(freeX) * (horizontal + 1) / 2).rounded())))
        let y = max(0, min(freeY, Int((Double(freeY) * (vertical + 1) / 2).rounded())))
        return CoverCropRectangle(x: x, y: y, width: croppedWidth, height: croppedHeight)
    }
}
