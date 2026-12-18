import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

struct DesktopWallpaperRequest: Equatable, Sendable {
    enum Scaling: Equatable, Sendable {
        case fit
        case fitWithoutUpscaling
        case fill
        case stretch
        case center
    }

    struct FillColor: Equatable, Sendable {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
    }

    let url: URL?
    let screenPixels: CGSize
    let scaling: Scaling
    let fillColor: FillColor?

    private static let maximumPreviewPixels = 1200
    private static let maximumSourcePixels = 2400

    @MainActor
    static func current(for screen: NSScreen) -> Self? {
        let workspace = NSWorkspace.shared
        let url = workspace.desktopImageURL(for: screen)
        let options = workspace.desktopImageOptions(for: screen)
        let fillColor = (options?[.fillColor] as? NSColor)?.usingColorSpace(.sRGB).map {
            FillColor(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent)
        }
        guard url != nil || fillColor != nil else { return nil }

        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        let screenPixels = CGSize(width: size.width * scale, height: size.height * scale)
        let imageScaling = (options?[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) }
        let clips = (options?[.allowClipping] as? NSNumber)?.boolValue ?? (options == nil)
        let scaling: Scaling
        switch imageScaling {
        case .scaleAxesIndependently: scaling = .stretch
        case .scaleNone: scaling = .center
        case .scaleProportionallyDown: scaling = clips ? .fill : .fitWithoutUpscaling
        default: scaling = clips ? .fill : .fit
        }

        return Self(url: url, screenPixels: screenPixels, scaling: scaling, fillColor: fillColor)
    }

    func makePreview() async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached(priority: .userInitiated) {
            await renderPreview()
        }
        return await withTaskCancellationHandler {
            let preview = await worker.value
            return Task.isCancelled ? nil : preview
        } onCancel: {
            worker.cancel()
        }
    }

    private func renderPreview() async -> CGImage? {
        let width = screenPixels.width
        let height = screenPixels.height
        guard width > 0, height > 0, width.isFinite, height.isFinite, !Task.isCancelled else { return nil }

        let previewScale = min(1, CGFloat(Self.maximumPreviewPixels) / max(width, height))
        let previewWidth = max(1, Int((width * previewScale).rounded()))
        let previewHeight = max(1, Int((height * previewScale).rounded()))

        let wallpaper: WallpaperImage?
        if let url {
            guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost" else { return nil }
            if let thumbnail = Self.imageThumbnail(at: url) {
                wallpaper = thumbnail
            } else if !Task.isCancelled, let type = UTType(filenameExtension: url.pathExtension),
                      type.conforms(to: .movie) || type.conforms(to: .video) {
                wallpaper = await Self.videoThumbnail(at: url)
            } else {
                wallpaper = nil
            }
            guard wallpaper != nil else { return nil }
        } else {
            guard fillColor != nil else { return nil }
            wallpaper = nil
        }

        guard !Task.isCancelled,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: previewWidth, height: previewHeight, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let canvas = CGRect(x: 0, y: 0, width: previewWidth, height: previewHeight)
        let fill = fillColor ?? FillColor(red: 0, green: 0, blue: 0)
        context.setFillColor(red: fill.red, green: fill.green, blue: fill.blue, alpha: 1)
        context.fill(canvas)
        if let wallpaper {
            context.interpolationQuality = .high
            context.draw(wallpaper.image, in: imageFrame(for: wallpaper.originalSize, canvas: canvas, previewScale: previewScale))
        }
        return Task.isCancelled ? nil : context.makeImage()
    }

    private func imageFrame(for original: CGSize, canvas: CGRect, previewScale: CGFloat) -> CGRect {
        let widthRatio = canvas.width / original.width
        let heightRatio = canvas.height / original.height
        let scale: CGFloat
        switch scaling {
        case .stretch: return canvas
        case .center: scale = previewScale
        case .fill: scale = max(widthRatio, heightRatio)
        case .fit: scale = min(widthRatio, heightRatio)
        case .fitWithoutUpscaling: scale = min(widthRatio, heightRatio, previewScale)
        }
        let width = original.width * scale
        let height = original.height * scale
        return CGRect(x: canvas.midX - width / 2, y: canvas.midY - height / 2, width: width, height: height)
    }

    private struct WallpaperImage {
        let image: CGImage
        let originalSize: CGSize
    }

    private static func imageThumbnail(at url: URL) -> WallpaperImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0, !Task.isCancelled else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSourcePixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, sourceOptions) as? [CFString: Any]
        let originalWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue
        let originalHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue
        if let originalWidth, let originalHeight,
           originalWidth > 0, originalHeight > 0, originalWidth.isFinite, originalHeight.isFinite {
            let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let rotated = (5...8).contains(orientation)
            return WallpaperImage(
                image: image,
                originalSize: CGSize(width: rotated ? originalHeight : originalWidth, height: rotated ? originalWidth : originalHeight)
            )
        }
        return WallpaperImage(image: image, originalSize: CGSize(width: image.width, height: image.height))
    }

    private static func videoThumbnail(at url: URL) async -> WallpaperImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: maximumSourcePixels, height: maximumSourcePixels)
        generator.appliesPreferredTrackTransform = true
        guard let result = try? await generator.image(at: .zero), !Task.isCancelled else { return nil }

        let image = result.image
        let tracks = try? await asset.loadTracks(withMediaType: .video)
        if let track = tracks?.first,
           let geometry = try? await track.load(.naturalSize, .preferredTransform) {
            let size = CGRect(origin: .zero, size: geometry.0).applying(geometry.1).size
            if size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite {
                return WallpaperImage(image: image, originalSize: size)
            }
        }
        return WallpaperImage(image: image, originalSize: CGSize(width: image.width, height: image.height))
    }
}
