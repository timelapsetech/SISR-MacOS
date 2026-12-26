import CoreGraphics
import Foundation
import ImageIO

/// Writes a rendered image sequence into an output directory with maximum fidelity:
/// - Performs a bit-exact file copy when the source matches the target format at full quality
///   and no geometric, color, detail, deflicker, or burn-in changes apply.
/// - Otherwise renders through `FramePipeline`'s high-precision path (exact direct crop,
///   32-bit float working space, exact integer 90°/flip matrices, edge-clamped Lanczos scaling,
///   preserved RGB color space, and 16-bit depth for PNG/TIFF) and preserves EXIF/TIFF/GPS/IPTC metadata.
public final class ImageSequenceWriter {
    public let resolvedDirectoryURL: URL
    public let format: StillImageFormat
    public let quality: Double
    public let numbering: ImageSequenceNumbering
    public let padWidth: Int

    public private(set) var totalBytesWritten: Int64 = 0
    public private(set) var framesWritten: Int = 0

    private let baseName: String
    private let shotName: String?
    private let didCreateDirectory: Bool
    private var writtenURLs: [URL] = []

    public init(
        directoryURL: URL,
        baseName: String,
        shotName: String? = nil,
        format: StillImageFormat,
        quality: Double = 1.0,
        numbering: ImageSequenceNumbering = .sequential,
        padWidth: Int = 4
    ) throws {
        let prepared = try OutputFile.prepareWritableDirectory(directoryURL)
        self.resolvedDirectoryURL = prepared.url
        self.didCreateDirectory = prepared.created
        self.baseName = baseName
        self.shotName = shotName
        self.format = format
        self.quality = ImageSequenceEncodeSettings.clampQuality(quality)
        self.numbering = numbering
        self.padWidth = max(1, padWidth)
    }

    /// Write one frame into the sequence directory.
    /// Returns the written file URL and an optional downscaled thumbnail for render progress UI.
    @discardableResult
    public func writeFrame(
        sourceURL: URL,
        outputIndex: Int,
        sourceFrameNumber: Int,
        input: FramePipelineInput,
        pipeline: FramePipeline,
        makeThumbnail: Bool = false
    ) throws -> (url: URL, thumbnail: CGImage?) {
        let frameNumber: Int
        switch numbering {
        case .sequential:
            frameNumber = outputIndex + 1
        case .sourceNumbers:
            frameNumber = sourceFrameNumber
        }

        let filename = OutputNaming.sequenceFrameFilename(
            baseName: baseName,
            shotName: shotName,
            frameNumber: frameNumber,
            pad: padWidth,
            format: format
        )
        let destinationURL = resolvedDirectoryURL.appendingPathComponent(filename)

        if canCopyLosslessly(sourceURL: sourceURL, input: input) {
            let writable = try OutputFile.prepareWritableURL(destinationURL)
            try FileManager.default.copyItem(at: sourceURL, to: writable)
            recordWritten(writable)
            let thumb = makeThumbnail ? fastThumbnail(from: writable, maxLongEdge: 240) : nil
            return (writable, thumb)
        }

        guard let cg = pipeline.renderHighFidelityCGImage(
            from: input,
            preserveBitDepth: !format.isLossy
        ) else {
            throw RenderError.frameFailed(outputIndex)
        }

        let metadata = StillWriter.preservedMetadata(
            from: sourceURL,
            outputWidth: cg.width,
            outputHeight: cg.height
        )
        let writable = try StillWriter.write(
            cg,
            to: destinationURL,
            format: format,
            quality: quality,
            metadata: metadata
        )
        recordWritten(writable)
        let thumb = makeThumbnail ? pipeline.renderProgressThumbnail(from: cg, maxLongEdge: 240) : nil
        return (writable, thumb)
    }

    public func cancel() {
        let fm = FileManager.default
        for url in writtenURLs {
            try? fm.removeItem(at: url)
        }
        writtenURLs.removeAll()
        if didCreateDirectory {
            let remaining = (try? fm.contentsOfDirectory(atPath: resolvedDirectoryURL.path)) ?? []
            if remaining.isEmpty {
                try? fm.removeItem(at: resolvedDirectoryURL)
            }
        }
    }

    /// True when the source file bytes can be copied verbatim with zero generation loss.
    public func canCopyLosslessly(sourceURL: URL, input: FramePipelineInput) -> Bool {
        guard format.matchesExtension(sourceURL.pathExtension) else { return false }
        if format.isLossy && quality < 0.999 {
            return false
        }
        guard !input.showOriginal,
              !input.compositionPreview,
              input.adjustments.color.isIdentity,
              input.adjustments.detail.isIdentity,
              input.deflicker.isIdentity,
              input.overlay == .none,
              input.shotNameOverlayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !input.crop.flipHorizontal,
              !input.crop.flipVertical,
              (((input.crop.rotationQuarterTurns % 4) + 4) % 4) == 0,
              abs(input.crop.straightenDegrees) < 0.001
        else {
            return false
        }

        let info = FramePipeline.inspectSourceImage(at: sourceURL)
        guard info.orientation == 1,
              info.pixelWidth > 0,
              info.pixelHeight > 0,
              info.pixelWidth == input.outputSize.width,
              info.pixelHeight == input.outputSize.height
        else {
            return false
        }

        if input.crop.isFullFrameRect {
            return true
        }
        let rect = input.crop
            .pixelRect(sourceSize: CGSize(width: info.pixelWidth, height: info.pixelHeight))
            .integral
        return Int(rect.origin.x) == 0
            && Int(rect.origin.y) == 0
            && Int(rect.width) == info.pixelWidth
            && Int(rect.height) == info.pixelHeight
    }

    private func recordWritten(_ url: URL) {
        writtenURLs.append(url)
        framesWritten += 1
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber
        {
            totalBytesWritten += size.int64Value
        }
    }

    private func fastThumbnail(from url: URL, maxLongEdge: Int) -> CGImage? {
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxLongEdge,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }
}
