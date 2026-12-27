#if os(macOS)
// Signal Desktop export helpers. See LICENSE.md for the separate licensing scope.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension AnimatedStickerEncoder {
    /// Writes an animated PNG (APNG). Signal Desktop sticker packs accept APNG, not GIF.
    public static func apngData(frames: [CGImage], delays: [Double], loopCount: Int) throws -> Data {
        guard !frames.isEmpty, frames.count == delays.count else { throw StickerEncodingError.invalidImage }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, frames.count, nil) else {
            throw StickerEncodingError.encodeFailed
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: loopCount],
        ] as CFDictionary)
        for (frame, delay) in zip(frames, delays) {
            CGImageDestinationAddImage(destination, frame, [
                kCGImagePropertyPNGDictionary: [
                    kCGImagePropertyAPNGDelayTime: delay,
                    kCGImagePropertyAPNGUnclampedDelayTime: delay,
                ],
            ] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw StickerEncodingError.encodeFailed }
        return data as Data
    }

    /// Draws each frame scaled to `contentWidth`×`contentHeight` and centred on a transparent canvas.
    public static func render(_ frames: [CGImage], contentWidth: Int, contentHeight: Int,
                              canvasWidth: Int, canvasHeight: Int) throws -> [CGImage] {
        try frames.map { frame in
            guard let context = ImageOps.makeRGBAContext(width: canvasWidth, height: canvasHeight) else {
                throw StickerEncodingError.encodeFailed
            }
            context.interpolationQuality = .high
            context.draw(frame, in: CGRect(x: (canvasWidth - contentWidth) / 2, y: (canvasHeight - contentHeight) / 2,
                                           width: contentWidth, height: contentHeight))
            guard let image = context.makeImage() else { throw StickerEncodingError.encodeFailed }
            return image
        }
    }
}
#endif
