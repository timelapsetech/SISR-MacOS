import Foundation

public enum OutputNaming {
    /// Build `<base>_<options>.<ext>` matching Python `create_video_with_overlay`.
    /// When `shotName` is present, it is inserted immediately after the base name.
    public static func makeFilename(
        baseName: String,
        settings: RenderSettings,
        cropLabel: String?,
        outputSize: PixelSize?,
        shotName: String? = nil
    ) -> String {
        var options: [String] = []
        if let cropLabel, !cropLabel.isEmpty {
            options.append(cropLabel)
        } else if settings.preset != .original && settings.preset != .custom && settings.preset != .fitWithin {
            options.append(settings.preset.rawValue)
        }
        if settings.overlay != .none {
            options.append(settings.overlay.rawValue)
        }
        if let suffix = settings.codec.namingSuffix {
            options.append(suffix)
        }
        if settings.preset == .fitWithin, let outputSize {
            options.append("\(outputSize.width)x\(outputSize.height)")
        }

        let fallback: String? = settings.codec.isImageSequence ? "sequence" : nil
        let stem = filenameStem(baseName: baseName, shotName: shotName, emptyFallback: fallback)
        let ext = settings.codec.fileExtension
        let body = options.isEmpty ? stem : "\(stem)_\(options.joined(separator: "_"))"
        if ext.isEmpty {
            return body
        }
        return "\(body).\(ext)"
    }

    public static func outputURL(
        settings: RenderSettings,
        cropLabel: String?,
        outputSize: PixelSize?,
        shotName: String? = nil
    ) -> URL? {
        let name = makeFilename(
            baseName: settings.outputBaseName,
            settings: settings,
            cropLabel: cropLabel,
            outputSize: outputSize,
            shotName: shotName
        )
        guard let dir = settings.outputDirectoryPath else { return nil }
        return URL(fileURLWithPath: dir).appendingPathComponent(
            name,
            isDirectory: settings.codec.isImageSequence
        )
    }

    /// Zero-padding width for rendered image sequence frames.
    /// Guarantees uniform digit width so the output directory scans back as a valid sequence.
    public static func sequencePadWidth(
        numbering: ImageSequenceNumbering,
        frameCount: Int,
        sourceNumberWidth: Int = 4,
        maxSourceFrameNumber: Int? = nil
    ) -> Int {
        switch numbering {
        case .sequential:
            return max(4, String(max(1, frameCount)).count)
        case .sourceNumbers:
            let maxNum = max(1, maxSourceFrameNumber ?? frameCount)
            return max(1, sourceNumberWidth, String(maxNum).count)
        }
    }

    /// Frame filename inside a rendered image sequence folder: `<stem>_0001.<ext>`.
    public static func sequenceFrameFilename(
        baseName: String,
        shotName: String? = nil,
        frameNumber: Int,
        pad: Int,
        format: StillImageFormat
    ) -> String {
        var trimmedBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmedBase.hasSuffix("_") {
            trimmedBase.removeLast()
        }
        var stem = filenameStem(baseName: trimmedBase, shotName: shotName, emptyFallback: "frame")
        while stem.hasSuffix("_") {
            stem.removeLast()
        }
        if stem.isEmpty {
            stem = "frame"
        }
        let width = max(1, pad)
        return String(format: "%@_%0\(width)d.%@", stem, frameNumber, format.fileExtension)
    }

    /// Default still name: `<base>_<options>_frameNNNN.<ext>`.
    public static func stillFilename(
        baseName: String,
        settings: RenderSettings,
        cropLabel: String?,
        outputSize: PixelSize?,
        sequenceIndex: Int,
        pad: Int,
        format: StillImageFormat = .png,
        shotName: String? = nil
    ) -> String {
        var options: [String] = []
        if let cropLabel, !cropLabel.isEmpty {
            options.append(cropLabel)
        } else if settings.preset != .original && settings.preset != .custom && settings.preset != .fitWithin {
            options.append(settings.preset.rawValue)
        }
        if settings.overlay != .none {
            options.append(settings.overlay.rawValue)
        }
        if settings.preset == .fitWithin, let outputSize {
            options.append("\(outputSize.width)x\(outputSize.height)")
        }
        let width = max(1, pad)
        options.append(String(format: "frame%0\(width)d", sequenceIndex + 1))

        let stem = filenameStem(baseName: baseName, shotName: shotName, emptyFallback: "frame")
        return "\(stem)_\(options.joined(separator: "_")).\(format.fileExtension)"
    }

    /// Trim and replace path-unsafe characters so a shot name is a single filename component.
    public static func sanitizedComponent(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let unsafe = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.controlCharacters)
            .union(.newlines)
        let dash = UnicodeScalar(45)!
        let scalars = trimmed.unicodeScalars.map { unsafe.contains($0) ? dash : $0 }
        return String(String.UnicodeScalarView(scalars))
            .replacingOccurrences(of: "--", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static func filenameStem(baseName: String, shotName: String?, emptyFallback: String?) -> String {
        var safeBase = baseName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        if safeBase.isEmpty, let emptyFallback {
            safeBase = emptyFallback
        }
        guard let shotName else { return safeBase }
        let safeShot = sanitizedComponent(shotName)
        guard !safeShot.isEmpty else { return safeBase }
        if safeBase.isEmpty { return safeShot }
        return "\(safeBase)_\(safeShot)"
    }
}
