import UIKit
import ImageIO

enum PhotoImport {
    static var limit: CGFloat {
        let value = UserDefaults.standard.integer(forKey: "owlImageLongSide")
        return CGFloat((512...4096).contains(value) ? value : 2048)
    }

    private static func thumbnail(_ source: CGImageSource?) throws -> UIImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(limit),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw ImportError.unreadable }
        return UIImage(cgImage: image)
    }

    static func decoded(_ url: URL) throws -> UIImage {
        try thumbnail(CGImageSourceCreateWithURL(url as CFURL, nil))
    }

    static func decoded(_ data: Data) throws -> UIImage {
        try thumbnail(CGImageSourceCreateWithData(data as CFData, nil))
    }

    /// A picture for placing on a page: at most `longSide` px on the long side, PNG when it has transparency.
    static func picture(_ image: UIImage, longSide: CGFloat = PhotoImport.limit) throws -> (data: Data, size: CGSize, ext: String) {
        guard image.size.width > 0, image.size.height > 0 else { throw ImportError.unreadable }
        let scale = min(1, longSide / max(image.size.width * image.scale, image.size.height * image.scale))
        let target = CGSize(width: max(1, (image.size.width * image.scale * scale).rounded()), height: max(1, (image.size.height * image.scale * scale).rounded()))
        let alpha = image.cgImage?.alphaInfo ?? .none
        let transparent = ![.none, .noneSkipFirst, .noneSkipLast].contains(alpha)
        let format = UIGraphicsImageRendererFormat(scale: 1, opaque: !transparent)
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let encoded = transparent ? renderer.pngData { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
                                  : renderer.jpegData(withCompressionQuality: 0.88) { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        return (encoded, target, transparent ? "png" : "jpg")
    }

    static func normalize(_ data: Data) throws -> (Data, CGSize) {
        let image = try decoded(data)
        let target = image.size
        let format = UIGraphicsImageRendererFormat(scale: 1)
        let normalized = UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        guard let jpeg = normalized.jpegData(compressionQuality: 0.88) else { throw ImportError.unreadable }
        return (jpeg, target)
    }
}
