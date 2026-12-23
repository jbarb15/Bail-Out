import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The screen, made smaller. All without the graphics chip, which iPadOS takes
/// away from an app that isn't in front.
enum Shot {
    /// Half the iPad's own pixels, which is one for each point on the screen.
    /// Claude reads that well, and gets it at that size, so its places fit.
    static func picture(_ png: Data) -> (jpeg: Data, width: Int, height: Int, thumb: Thumb)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let long = max(full.width, full.height)
        let scale = min(0.5, 1400 / Double(long))
        let width = Int((Double(full.width) * scale).rounded()), height = Int((Double(full.height) * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        page.interpolationQuality = .high
        page.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = page.makeImage(), let thumb = thumb(small), let file = jpeg(small, 0.55) else { return nil }
        return (file, width, height, thumb)
    }
    /// A part of the screen, 0…1, as large as Claude takes it.
    static func closer(_ png: Data, _ part: CGRect) -> Data? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: full.width, height: full.height)
        let wanted = CGRect(x: part.minX * whole.width, y: part.minY * whole.height, width: part.width * whole.width, height: part.height * whole.height).integral.intersection(whole)
        guard wanted.width >= 8, wanted.height >= 8, let cut = full.cropping(to: wanted), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let scale = min(2, 1400 / wanted.width, 1000 / wanted.height)
        let width = max(1, Int(wanted.width * scale)), height = max(1, Int(wanted.height * scale))
        guard let page = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        page.interpolationQuality = .high
        page.draw(cut, in: CGRect(x: 0, y: 0, width: width, height: height))
        return page.makeImage().flatMap { jpeg($0, 0.7) }
    }
    private static func jpeg(_ image: CGImage, _ quality: Double) -> Data? {
        let out = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? out as Data : nil
    }
    static func thumb(_ image: CGImage) -> Thumb? {
        var cells = [UInt8](repeating: 0, count: Thumb.across * Thumb.down)
        let drawn = cells.withUnsafeMutableBytes { bytes -> Bool in
            guard let page = CGContext(data: bytes.baseAddress, width: Thumb.across, height: Thumb.down, bitsPerComponent: 8, bytesPerRow: Thumb.across,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            page.interpolationQuality = .medium
            page.draw(image, in: CGRect(x: 0, y: 0, width: Thumb.across, height: Thumb.down))
            return true
        }
        return drawn ? Thumb(cells: cells) : nil
    }
}
