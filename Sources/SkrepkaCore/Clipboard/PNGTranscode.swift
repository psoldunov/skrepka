#if canImport(ImageIO)
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Gives a synced JPEG a PNG beside it.
    ///
    /// Messages, Slack and most editors read `public.png` and `public.tiff`
    /// from a pasteboard and pass over `public.jpeg`, so a photo from a peer
    /// pastes into them only once it is also a PNG.
    public enum PNGTranscode {
        /// Most pixels a picture may declare and still be converted: 50 MP, a
        /// high-end camera's frame. The declared size is the sender's claim — a
        /// few hundred bytes of JPEG can declare 65535 × 65535 — and decoding
        /// that is gigabytes, so a larger claim pastes as JPEG and file alone.
        static let pixelBudget = 50_000_000

        /// Longest edge the PNG is drawn at. A bound on the decode whatever the
        /// header says; larger pictures are scaled down to it.
        private static let maximumEdge = 8192

        /// `payload` with a PNG of its JPEG, when it has one and no PNG.
        ///
        /// Decodes the whole picture: call it off the main actor.
        public static func completing(_ payload: ClipPayload) -> ClipPayload {
            guard payload.data(forType: PasteboardType.png) == nil,
                let jpeg = payload.data(forType: PasteboardType.jpeg),
                let png = png(from: jpeg)
            else { return payload }
            return ClipPayload(
                representations: payload.representations.merging([PasteboardType.png: png]) { held, _ in held
                })
        }

        /// `picture` re-encoded as PNG, upright, or nil when ImageIO cannot
        /// decode it or it declares more than `pixelBudget` pixels.
        static func png(from picture: Data, pixelBudget: Int = pixelBudget) -> Data? {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(picture as CFData, sourceOptions),
                let size = declaredSize(of: source),
                size.width > 0, size.height > 0,
                // Each edge first, so the product below cannot overflow.
                size.width <= pixelBudget, size.height <= pixelBudget,
                size.width * size.height <= pixelBudget
            else { return nil }
            // A thumbnail rather than the image itself: only the thumbnail call
            // applies the EXIF orientation, and a PNG has no orientation of its
            // own to carry it in.
            let options =
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: min(max(size.width, size.height), maximumEdge),
                ] as CFDictionary
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            let output = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    output as CFMutableData, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination) ? output as Data : nil
        }

        /// The pixel size the header declares, read without decoding anything.
        private static func declaredSize(of source: CGImageSource) -> (width: Int, height: Int)? {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int
            else { return nil }
            return (width, height)
        }
    }
#endif
