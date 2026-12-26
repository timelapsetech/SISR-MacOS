import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum StillImageFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case png
    case jpeg
    case heic
    case tiff

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        }
    }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        }
    }

    /// JPEG and HEIC use a quality slider; PNG and TIFF stay lossless.
    public var isLossy: Bool {
        switch self {
        case .jpeg, .heic: return true
        case .png, .tiff: return false
        }
    }

    public static func inferred(from url: URL) -> StillImageFormat {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return .jpeg
        case "heic", "heif": return .heic
        case "tif", "tiff": return .tiff
        default: return .png
        }
    }

    public func matchesExtension(_ ext: String) -> Bool {
        let value = ext.lowercased()
        switch self {
        case .png: return value == "png"
        case .jpeg: return value == "jpg" || value == "jpeg"
        case .heic: return value == "heic" || value == "heif"
        case .tiff: return value == "tif" || value == "tiff"
        }
    }
}

public enum StillWriter {
    /// Extract source EXIF/TIFF/GPS/IPTC metadata sanitized for a newly rendered pixel buffer
    /// (normalizes orientation to 1 and updates EXIF pixel dimensions to match the output).
    public static func preservedMetadata(
        from sourceURL: URL,
        outputWidth: Int,
        outputHeight: Int
    ) -> [CFString: Any]? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, options as CFDictionary),
              let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return nil
        }

        var result: [CFString: Any] = [:]
        result[kCGImagePropertyOrientation] = 1

        if var exif = raw[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = outputWidth
            exif[kCGImagePropertyExifPixelYDimension] = outputHeight
            result[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = raw[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            tiff.removeValue(forKey: kCGImagePropertyTIFFCompression)
            result[kCGImagePropertyTIFFDictionary] = tiff
        }
        if let gps = raw[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
            result[kCGImagePropertyGPSDictionary] = gps
        }
        if let iptc = raw[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            result[kCGImagePropertyIPTCDictionary] = iptc
        }
        if let exifAux = raw[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] {
            result[kCGImagePropertyExifAuxDictionary] = exifAux
        }

        return result.count > 1 ? result : nil
    }

    /// Write a rendered still. Existing files are replaced when the sandbox allows it.
    @discardableResult
    public static func write(
        _ image: CGImage,
        to url: URL,
        format: StillImageFormat,
        quality: Double = 0.92,
        metadata: [CFString: Any]? = nil
    ) throws -> URL {
        let destinationURL: URL
        if format.matchesExtension(url.pathExtension) {
            destinationURL = url
        } else {
            destinationURL = url.deletingPathExtension().appendingPathExtension(format.fileExtension)
        }

        let writable = try OutputFile.prepareWritableURL(destinationURL)
        guard let dest = CGImageDestinationCreateWithURL(
            writable as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw RenderError.writerFailed("Could not create a still-image destination.")
        }

        var properties: [CFString: Any] = metadata ?? [:]
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.1, quality))
        }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw RenderError.writerFailed("Failed to write the still image.")
        }
        return writable
    }
}
