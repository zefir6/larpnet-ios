import UIKit

/// Turns a picked photo into the JPEG we upload: upright, at most `maxSide` px, 8-bit sRGB.
///
/// Why sRGB: Friendica re-encodes every upload with PHP GD, which drops the embedded colour
/// profile and treats the pixels as sRGB. iPhone photos are Display P3, often HDR with a gain
/// map, and `UIImage.jpegData` keeps whatever colour space the decoded image is in. Sent as-is,
/// the server mis-reads those pixels and the stored photo comes out with wrong colours (two
/// photos posted on 2026-11-24 came out flat brown). Drawing into a standard-range renderer
/// converts the colours to sRGB first, so what the server sees matches what the phone shows.
/// The renderer also draws the image upright, so the JPEG needs no EXIF orientation, and it
/// carries no EXIF at all (no location from the camera).
enum UploadImageEncoder {
    static let defaultMaxSide: CGFloat = 3072

    static func jpeg(from data: Data, maxSide: CGFloat = defaultMaxSide, quality: CGFloat = 0.85) -> (jpeg: Data, size: CGSize)? {
        guard let image = UIImage(data: data) else { return nil }
        return jpeg(from: image, maxSide: maxSide, quality: quality)
    }

    static func jpeg(from image: UIImage, maxSide: CGFloat = defaultMaxSide, quality: CGFloat = 0.85) -> (jpeg: Data, size: CGSize)? {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let factor = min(1, maxSide / max(pixelWidth, pixelHeight))
        let target = CGSize(width: (pixelWidth * factor).rounded(), height: (pixelHeight * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let jpeg = UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: quality) { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return (jpeg, target)
    }
}
